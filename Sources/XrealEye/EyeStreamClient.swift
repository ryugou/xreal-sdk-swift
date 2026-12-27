import Foundation
import Network

/// XREAL 1Sに取り付けたXREAL Eyeから、カラー映像を受け取ります。
///
/// 1Sとだけ有線のローカルTCPで通信し、送るのは映像の開始と停止の要求だけです。終えるときは ``stop(completion:)`` か ``stopAndConfirm()`` を呼んでください。呼ばずに解放すると、接続は閉じますがメガネに停止を求めません。
public final class EyeStreamClient: @unchecked Sendable {
    typealias StopCompletion = @Sendable (EyeStopResult) -> Void

    private static let log = EventLog("EyeStreamClient")
    /// 1回に読む量（バイト）です。映像は毎秒数MB届きます。
    private static let videoReadChunk = 256 * 1024

    private let endpoint: EyeEndpoint
    private let timing: EyeStreamTiming
    /// 画面の部品と録画に、受信中のコマを渡します。
    let preview = EyePreviewFeed()
    let recorders = EyeRecorderList()
    private let onEvent: @Sendable (EyeStreamEvent) -> Void
    private let queue = DispatchQueue(label: "eye.stream", qos: .userInitiated)
    private let decodeLoop = EyeDecodeLoop()
    private let clock = ContinuousClock()
    private let ticker: EyeTicker
    private let retry: EyeRetry

    // 以下は `queue` の中だけで使います。古い接続からの通知と、古い世代の復号結果は捨てます。
    private var wanted = false
    private var stage: EyeStreamStage = .idle
    private var phase: EyeStreamPhase = .stopped
    private var route: EyeRoute?
    private var video: NWConnection?
    private var control: ControlUse?
    private var controlReady = false
    private var parser = HEVCStreamParser()
    private var generation = 0
    /// 開始を送ってから、メガネが停止を受け付けたと確かめるまで `true` です。
    private var deviceMayBeStreaming = false
    /// 前に動いていたアプリが止めずに終わり、メガネが撮影したままのことがあります（公開資料での観測）。最初の開始の前に一度停止を送ります。
    private var needsInitialReset = true
    private var pendingStop: EyeStopRequest?
    private var lastFrameAt: ContinuousClock.Instant?
    private var lastIssue: EyeVideoIssue?

    /// 受信中の最新のコマです。受信中でなければ `nil` です。どのスレッドからでも読めます。
    public var latestFrame: EyeFrame? { preview.latestFrame }

    /// 受信を準備します。``start()`` を呼ぶまで通信しません。
    ///
    /// - Parameter onEvent: 状態の変化と復号したコマを受け取ります。内部の直列キューから順に呼ぶため、時間のかかる処理は別のキューへ移してください。
    public convenience init(onEvent: @escaping @Sendable (EyeStreamEvent) -> Void) {
        self.init(endpoint: .glasses, timing: .standard, onEvent: onEvent)
    }

    init(endpoint: EyeEndpoint, timing: EyeStreamTiming, onEvent: @escaping @Sendable (EyeStreamEvent) -> Void) {
        self.endpoint = endpoint
        self.timing = timing
        self.onEvent = { [preview, recorders] event in
            preview.receive(event)
            recorders.receive(event)
            onEvent(event)
        }
        ticker = EyeTicker(queue: queue, interval: timing.tick)
        retry = EyeRetry(queue: queue, timing: timing)
        decodeLoop.setOutput { [weak self] event in
            guard let self else { return }
            self.queue.async { self.handleDecoded(event) }
        }
    }

    deinit {
        video?.cancel()
    }

    /// 受信を始めます。止めるまでは、途切れても自動で接続し直します。すでに始めているときは何もしません。
    public func start() {
        queue.async { [self] in
            guard !wanted else { return }
            wanted = true
            lastIssue = nil
            setPhase(.connecting)
            updateTimer()
            beginSessionWhenIdle()
        }
    }

    /// 受信を止めます。メガネに映像の開始を求めていれば、停止も求めます。
    ///
    /// 結果が決まるまでは解放されません。呼んだ直後に参照を手放してもかまいません。
    ///
    /// - Parameter completion: 停止の結果を一度だけ受け取ります。内部の直列キューから呼び、その後は次に始めるまでコマを知らせません。
    public func stop(completion: (@Sendable (EyeStopResult) -> Void)? = nil) {
        queue.async { [self] in
            wanted = false
            retry.cancel()
            setPhase(.stopped)
            endSession(connectForStop: true) { result in
                Self.report(result)
                completion?(result)
            }
            updateTimer()
        }
    }

    /// 受信を止め、停止の結果が決まるまで待ちます。メガネが応答しないときは、結果が決まるまで数秒かかります。
    public func stopAndConfirm() async -> EyeStopResult {
        await withCheckedContinuation { continuation in
            stop { continuation.resume(returning: $0) }
        }
    }

    /// 止めた結果をログに出します。メガネが撮影を続けているかもしれないときは、見つけやすいように、エラーとして出します。
    private static func report(_ result: EyeStopResult) {
        if case .receiveStoppedOnly(let reason) = result {
            log.failed(to: "stop glasses", reason)
        } else {
            log.notice("stopped", ["result": result])
        }
    }

    // MARK: - 接続

    private func beginSessionWhenIdle() {
        if pendingStop == nil { beginSession() } else { stage = .waitingForStop }
    }

    private func beginSession() {
        generation = decodeLoop.reset()
        parser = HEVCStreamParser()
        lastFrameAt = nil
        lastIssue = nil
        let selected: EyeRoute
        do {
            selected = try EyeRoute(endpoint: endpoint, afterFailures: retry.failures)
        } catch {
            route = nil
            fail(EyeInterruption(error, channel: .video))
            return
        }
        route = selected
        Self.log.connecting(over: selected.link, afterFailures: retry.failures)
        let connection = selected.connection(port: selected.endpoint.videoPort)
        video = connection
        stage = .connectingVideo(deadline: deadline(timing.connectTimeout))
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection else { return }
            self.videoStateChanged(state, connection)
        }
        connection.start(queue: queue)
    }

    private func connectControl(_ route: EyeRoute) {
        stage = .connectingControl
        control = joinControl(route)
    }

    private func joinControl(_ route: EyeRoute) -> ControlUse {
        ControlConnection.join(route, connectTimeout: timing.connectTimeout, queue: queue) {
            [weak self] id, event in
            self?.controlChanged(id, event)
        }
    }

    private func videoStateChanged(_ state: NWConnection.State, _ connection: NWConnection) {
        guard connection === video, let route else { return }
        switch state {
        case .ready:
            receiveVideo(on: connection)
            connectControl(route)
        case .failed:
            fail(EyeInterruption(route.failure(of: connection), channel: .video))
        case .cancelled:
            fail(.disconnected(.video, nil))
        default:
            break
        }
    }

    private func controlChanged(_ id: Int, _ event: ControlEvent) {
        if id == pendingStop?.control.id {
            stopControlChanged(event)
            return
        }
        guard id == control?.id else { return }
        switch event {
        case .ready:
            controlReady = true
            if deviceMayBeStreaming || needsInitialReset { sendReset() } else { sendStart() }
        case .message(let message):
            handleControl(message)
        case .lost(let reason):
            controlLost(EyeInterruption(reason, channel: .control))
        }
    }

    /// 制御の接続が切れました。開始が受け付けられる前なら接続し直し、受け付けられた後なら映像の受信を続けます（止めるときに接続し直して停止を送ります）。
    private func controlLost(_ reason: EyeInterruption) {
        control = nil
        controlReady = false
        switch stage {
        case .awaitingVideo, .streaming: Self.log.failed(to: "keep control connection", reason)
        default: fail(reason)
        }
    }

    // MARK: - 制御

    private func sendStart() {
        guard let control else { return }
        deviceMayBeStreaming = true
        needsInitialReset = false
        stage = .starting(control.send(.startStream), deadline: deadline(timing.replyTimeout))
    }

    private func sendReset() {
        guard let control else { return }
        stage = .resetting(control.send(.stopStream), deadline: deadline(timing.replyTimeout))
    }

    /// 要求への応答だけを読みます。取引番号の合わないもの（自発の通知や古い要求の応答）は読み飛ばします。
    private func handleControl(_ message: EyeMessage) {
        guard let reply = EyeControlReply(message) else { return }
        switch stage {
        case .resetting(let request, _):
            guard let outcome = reply.outcome(for: request) else { return }
            if outcome == .accepted { deviceMayBeStreaming = false }
            sendStart()
        case .starting(let request, _):
            guard let outcome = reply.outcome(for: request) else { return }
            startAnswered(outcome)
        default:
            return
        }
    }

    private func startAnswered(_ outcome: EyeControlOutcome) {
        switch outcome {
        case .accepted:
            stage = .awaitingVideo(deadline: deadline(timing.firstFrameTimeout))
            setPhase(.awaitingVideo)
        case .rejected(let status):
            fail(.startRejected(status: status))
        case .unexpectedKind(let kind):
            fail(.startReplyUnexpected(kind: kind))
        case .number, .text, .malformed:
            fail(.startReplyUnreadable)
        }
    }

    // MARK: - 映像

    private func receiveVideo(on connection: NWConnection) {
        EyeMessageReader(connection, framer: .video(), chunk: Self.videoReadChunk) { [weak self, weak connection] event in
            guard let self, let connection, connection === video else { return }
            switch event {
            case .messages(let messages):
                let receivedAt = Date()
                for message in messages { handleVideo(message, receivedAt: receivedAt) }
            case .ended(let reason):
                fail(EyeInterruption(reason, channel: .video))
            }
        }.start()
    }

    /// 映像メッセージを復号に回します。開始を送る前（停止し直している間を含む）に届いたものは、パラメータの組だけ覚えて捨てます。
    private func handleVideo(_ message: EyeMessage, receivedAt: Date) {
        guard message.kind == EyeProtocol.videoKind else { return }
        let packet: EyeVideoPacket
        do {
            packet = try EyeVideoPacket(message.payload)
        } catch {
            lastIssue = error
            return
        }
        if packet.annexB.isEmpty, let frame = GlassesSimulator.shared.frame(capturedAt: packet.capturedAt) {
            // 模擬のメガネは、画像を符号化せずに、撮影した時刻だけを送ります。
            handleDecoded(.frame(frame, generation: generation))
            return
        }
        let output = parser.consume(annexB: packet.annexB)
        guard stage.acceptsVideo, !output.accessUnits.isEmpty else { return }
        guard let sets = parser.parameterSets else {
            lastIssue = .parameterSetsMissing
            return
        }
        let tag = EyeDecodeLoop.Tag(
            generation: generation, parameterSets: sets, receivedAt: receivedAt, capturedAt: packet.capturedAt)
        for unit in output.accessUnits { decodeLoop.submit(unit, tag: tag) }
    }

    /// 復号の結果を反映します。接続や開始の応答だけでは受信中（live）とせず、コマが届いて初めて受信中にします。
    private func handleDecoded(_ event: EyeDecodeLoop.Event) {
        switch event {
        case let .frame(frame, generation):
            guard wanted, generation == self.generation, stage.acceptsVideo else { return }
            stage = .streaming
            retry.succeeded()
            lastIssue = nil
            lastFrameAt = clock.now
            setPhase(.live)
            onEvent(.frame(frame))
        case let .failure(issue, generation):
            guard wanted, generation == self.generation else { return }
            lastIssue = issue
        }
    }

    // MARK: - 期限・途切れ・接続し直し

    private func updateTimer() {
        ticker.run(wanted || pendingStop != nil) { [weak self] in self?.tick() }
    }

    private func tick() {
        let now = clock.now
        if let deadline = pendingStop?.deadline, now >= deadline { finishStop(.receiveStoppedOnly(.replyTimedOut)) }
        guard wanted else { return }
        switch stage {
        case .connectingVideo(let deadline):
            if now >= deadline, let video, let route { fail(EyeInterruption(route.failure(of: video), channel: .video)) }
        case .resetting(_, let deadline):
            // 停止の応答が届かなくても映像は始められるため、待ち切ったら開始へ進みます。
            if now >= deadline { sendStart() }
        case .starting(_, let deadline):
            if now >= deadline { fail(.startReplyTimedOut) }
        case .awaitingVideo(let deadline):
            if now >= deadline { fail(.noVideo(lastIssue)) }
        case .streaming:
            checkStall(now)
        case .idle, .connectingControl, .waitingToRetry, .waitingForStop:
            break
        }
    }

    private func checkStall(_ now: ContinuousClock.Instant) {
        guard let lastFrameAt else { return }
        let silent = now - lastFrameAt
        if silent >= .seconds(timing.stallTimeout + timing.reconnectAfterStall) {
            fail(.stalledReconnecting(lastIssue))
        } else if silent >= .seconds(timing.stallTimeout), phase == .live {
            setPhase(.interrupted(.stalled(lastIssue)))
        }
    }

    /// いまの接続を終えて途切れを知らせ、間を置いて接続し直します。
    private func fail(_ reason: EyeInterruption) {
        guard wanted else { return }
        endSession(connectForStop: false, completion: nil)
        setPhase(.interrupted(reason))
        stage = .waitingToRetry
        retry.schedule { [weak self] in self?.beginSessionWhenIdle() }
    }

    // MARK: - 停止

    /// いまの接続を終えます。メガネが撮影しているかもしれず制御の接続が使えれば、その接続で停止を求めます。
    /// 利用側が止めたとき（connectForStop）は、制御の接続がなくても停止を送るためだけに接続します。
    private func endSession(connectForStop: Bool, completion: StopCompletion?) {
        generation = decodeLoop.reset()
        stage = .idle
        lastFrameAt = nil
        video?.cancel()
        video = nil
        let readyControl = controlReady ? control : nil
        control = nil
        controlReady = false
        let completions = completion.map { [$0] } ?? []
        if let pendingStop {
            pendingStop.add(completions)
        } else if !deviceMayBeStreaming {
            completions.forEach { $0(.notStartedOnDevice) }
        } else if let readyControl {
            let stop = EyeStopRequest(client: self, control: readyControl, completions: completions)
            pendingStop = stop
            stop.send(deadline: deadline(timing.replyTimeout))
        } else if connectForStop, let route {
            pendingStop = EyeStopRequest(client: self, control: joinControl(route), completions: completions)
        } else {
            completions.forEach { $0(.receiveStoppedOnly(.glassesNotFound)) }
        }
    }

    private func stopControlChanged(_ event: ControlEvent) {
        guard let stop = pendingStop else { return }
        switch event {
        case .ready:
            stop.send(deadline: deadline(timing.replyTimeout))
        case .message(let message):
            if let result = stop.result(for: message) { finishStop(result) }
        case .lost(let reason):
            finishStop(stop.result(losing: reason))
        }
    }

    private func finishStop(_ result: EyeStopResult) {
        guard let stop = pendingStop else { return }
        pendingStop = nil
        if result == .deviceStopConfirmed { deviceMayBeStreaming = false }
        stop.finish(result)
        if wanted, case .waitingForStop = stage { beginSession() }
        updateTimer()
    }

    private func setPhase(_ new: EyeStreamPhase) {
        guard new != phase else { return }
        phase = new
        Self.log.changed(to: new, failing: "receive video")
        onEvent(.phase(new))
    }

    private func deadline(_ interval: TimeInterval) -> ContinuousClock.Instant {
        clock.now + .seconds(interval)
    }
}
