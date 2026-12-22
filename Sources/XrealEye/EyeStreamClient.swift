import Foundation
import Network

/// XREAL 1Sに取り付けたXREAL Eyeから、カラー映像を受け取ります。
///
/// 1Sとだけ有線のローカルTCPで通信し、送るのは映像の開始と停止の要求だけです。終えるときは ``stop(completion:)`` か ``stopAndConfirm()`` を呼んでください。呼ばずに解放すると、接続は閉じますがメガネに停止を求めません。
public final class EyeStreamClient: @unchecked Sendable {
    typealias StopCompletion = @Sendable (EyeStopResult) -> Void

    /// 1回に読む量です。映像は毎秒数MB届きます。
    private static let videoReadChunk = 256 * 1024
    private static let controlReadChunk = 16 * 1024

    private let endpoint: EyeEndpoint
    private let timing: EyeStreamTiming
    private let onEvent: @Sendable (EyeStreamEvent) -> Void
    private let queue = DispatchQueue(label: "eye.stream", qos: .userInitiated)
    private let decodeLoop = EyeDecodeLoop()
    private let clock = ContinuousClock()

    // 以下は `queue` の中だけで使います。古い接続からの通知と、古い世代の復号結果は捨てます。
    private var wanted = false
    private var stage: EyeStreamStage = .idle
    private var phase: EyeStreamPhase = .stopped
    private var route: EyeRoute?
    private var video: NWConnection?
    private var control: NWConnection?
    private var controlReady = false
    private var videoFramer = EyeMessageFramer.video()
    private var controlFramer = EyeMessageFramer.control()
    private var parser = HEVCStreamParser()
    private var generation = 0
    private var transactions = EyeTransactionCounter(seed: UInt32.random(in: 1...0x7FFF_FFFF))
    /// 開始を送ってから、メガネが停止を受け付けたと確かめるまで `true` です。
    private var deviceMayBeStreaming = false
    /// 前に動いていたアプリが止めずに終わり、メガネが撮影したままのことがあります（公開資料での観測）。最初の開始の前に一度停止を送ります。
    private var needsInitialReset = true
    private var pendingStop: EyeStopRequest?
    private var failures = 0
    private var retryWork: DispatchWorkItem?
    private var timer: DispatchSourceTimer?
    private var lastFrameAt: ContinuousClock.Instant?
    private var lastIssue: EyeVideoIssue?

    /// 受信を準備します。``start()`` を呼ぶまで通信しません。
    ///
    /// - Parameter onEvent: 状態の変化と復号したコマを受け取ります。内部の直列キューから順に呼ぶため、時間のかかる処理は別のキューへ移してください。
    public convenience init(onEvent: @escaping @Sendable (EyeStreamEvent) -> Void) {
        self.init(endpoint: .glasses, timing: .standard, onEvent: onEvent)
    }

    init(endpoint: EyeEndpoint, timing: EyeStreamTiming, onEvent: @escaping @Sendable (EyeStreamEvent) -> Void) {
        self.endpoint = endpoint
        self.timing = timing
        self.onEvent = onEvent
        decodeLoop.setOutput { [weak self] event in
            guard let self else { return }
            self.queue.async { self.handleDecoded(event) }
        }
    }

    deinit {
        timer?.cancel()
        video?.cancel()
        control?.cancel()
    }

    /// 受信を始めます。止めるまでは、途切れても自動で接続し直します。すでに始めているときは何もしません。
    public func start() {
        queue.async { [self] in
            guard !wanted else { return }
            wanted = true
            failures = 0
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
            retryWork?.cancel()
            retryWork = nil
            setPhase(.stopped)
            endSession(connectForStop: true, completion: completion)
            updateTimer()
        }
    }

    /// 受信を止め、停止の結果が決まるまで待ちます。メガネが応答しないときは、結果が決まるまで数秒かかります。
    public func stopAndConfirm() async -> EyeStopResult {
        await withCheckedContinuation { continuation in
            stop { continuation.resume(returning: $0) }
        }
    }

    // MARK: - 接続

    private func beginSessionWhenIdle() {
        if pendingStop == nil { beginSession() } else { stage = .waitingForStop }
    }

    private func beginSession() {
        generation = decodeLoop.reset()
        parser = HEVCStreamParser()
        videoFramer = .video()
        controlFramer = .control()
        lastFrameAt = nil
        lastIssue = nil
        let selected: EyeRoute
        do {
            selected = try EyeRoute(endpoint: endpoint, afterFailures: failures)
        } catch {
            route = nil
            fail(error)
            return
        }
        route = selected
        let connection = selected.connection(port: endpoint.videoPort)
        video = connection
        stage = .connectingVideo(deadline: deadline(timing.connectTimeout))
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection else { return }
            self.videoStateChanged(state, connection)
        }
        connection.start(queue: queue)
    }

    private func connectControl(_ route: EyeRoute) {
        let connection = route.connection(port: endpoint.controlPort)
        control = connection
        controlReady = false
        stage = .connectingControl(deadline: deadline(timing.connectTimeout))
        startControl(connection)
    }

    private func startControl(_ connection: NWConnection) {
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection else { return }
            self.controlStateChanged(state, connection)
        }
        connection.start(queue: queue)
    }

    private func videoStateChanged(_ state: NWConnection.State, _ connection: NWConnection) {
        guard connection === video, let route else { return }
        switch state {
        case .ready:
            receiveVideo(on: connection)
            connectControl(route)
        case .failed:
            fail(route.failure(of: connection, channel: .video))
        case .cancelled:
            fail(.disconnected(.video, nil))
        default:
            break
        }
    }

    private func controlStateChanged(_ state: NWConnection.State, _ connection: NWConnection) {
        if connection === pendingStop?.connection {
            stopConnectionStateChanged(state, connection)
            return
        }
        guard connection === control, let route else { return }
        switch state {
        case .ready:
            controlReady = true
            receiveControl(on: connection)
            if deviceMayBeStreaming || needsInitialReset { sendReset() } else { sendStart() }
        case .failed:
            controlLost(route.failure(of: connection, channel: .control))
        case .cancelled:
            controlLost(.disconnected(.control, nil))
        default:
            break
        }
    }

    /// 制御の接続が切れました。開始が受け付けられる前なら接続し直し、受け付けられた後なら映像の受信を続けます（止めるときに接続し直して停止を送ります）。
    private func controlLost(_ reason: EyeInterruption) {
        switch stage {
        case .awaitingVideo, .streaming:
            control?.cancel()
            control = nil
            controlReady = false
        default:
            fail(reason)
        }
    }

    // MARK: - 制御

    private func sendStart() {
        guard let control else { return }
        let request = EyeControlRequest(command: .startStream, transaction: transactions.next())
        deviceMayBeStreaming = true
        needsInitialReset = false
        stage = .starting(request, deadline: deadline(timing.replyTimeout))
        send(request, on: control)
    }

    private func sendReset() {
        guard let control else { return }
        let request = EyeControlRequest(command: .stopStream, transaction: transactions.next())
        stage = .resetting(request, deadline: deadline(timing.replyTimeout))
        send(request, on: control)
    }

    private func send(_ request: EyeControlRequest, on connection: NWConnection) {
        connection.send(content: request.encoded, completion: .contentProcessed { [weak self] error in
            guard let self, let error else { return }
            if connection === self.pendingStop?.connection {
                self.finishStop(connection, .receiveStoppedOnly(.sendFailed(error)))
            } else if connection === self.control {
                self.fail(.sendFailed(error))
            }
        })
    }

    private func receiveControl(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: Self.controlReadChunk) {
            [weak self] data, _, isComplete, error in
            guard let self else { return }
            let ended = isComplete || error != nil
            if connection === self.control {
                self.sessionControlReceived(data, ended: ended, error: error, connection: connection)
            } else if connection === self.pendingStop?.connection {
                self.stopControlReceived(data, ended: ended, connection: connection)
            }
        }
    }

    private func sessionControlReceived(_ data: Data?, ended: Bool, error: NWError?, connection: NWConnection) {
        defer {
            if !ended, connection === control || connection === pendingStop?.connection { receiveControl(on: connection) }
        }
        do {
            for message in try controlFramer.append(data ?? Data()) {
                handleControl(message)
                guard connection === control else { return }
            }
        } catch {
            controlLost(.messageTooLong(.control, kind: error.kind, length: error.length, limit: error.limit))
            return
        }
        if ended { controlLost(.disconnected(.control, error)) }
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
        case .malformed:
            fail(.startReplyUnreadable)
        }
    }

    // MARK: - 映像

    private func receiveVideo(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: Self.videoReadChunk) {
            [weak self] data, _, isComplete, error in
            guard let self, connection === self.video else { return }
            self.videoReceived(data, isComplete: isComplete, error: error, connection: connection)
        }
    }

    private func videoReceived(_ data: Data?, isComplete: Bool, error: NWError?, connection: NWConnection) {
        if let data, !data.isEmpty {
            let messages: [EyeMessage]
            do {
                messages = try videoFramer.append(data)
            } catch {
                fail(.messageTooLong(.video, kind: error.kind, length: error.length, limit: error.limit))
                return
            }
            let receivedAt = Date()
            for message in messages { handleVideo(message, receivedAt: receivedAt) }
        }
        if isComplete || error != nil {
            fail(.disconnected(.video, error))
        } else {
            receiveVideo(on: connection)
        }
    }

    /// 映像メッセージを復号に回します。開始を送る前（停止し直している間を含む）に届いたものは、パラメータの組だけ覚えて捨てます。
    private func handleVideo(_ message: EyeMessage, receivedAt: Date) {
        guard message.kind == EyeProtocol.videoKind else { return }
        let annexB: Data
        do {
            annexB = try EyeVideoPacket.annexB(from: message.payload)
        } catch {
            lastIssue = error
            return
        }
        let output = parser.consume(annexB: annexB)
        guard stage.acceptsVideo, !output.accessUnits.isEmpty else { return }
        guard let sets = parser.parameterSets else {
            lastIssue = .parameterSetsMissing
            return
        }
        for unit in output.accessUnits {
            decodeLoop.submit(unit, parameterSets: sets, generation: generation, receivedAt: receivedAt)
        }
    }

    /// 復号の結果を反映します。接続や開始の応答だけでは受信中（live）とせず、コマが届いて初めて受信中にします。
    private func handleDecoded(_ event: EyeDecodeLoop.Event) {
        switch event {
        case let .frame(frame, generation):
            guard wanted, generation == self.generation, stage.acceptsVideo else { return }
            stage = .streaming
            failures = 0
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
        let needed = wanted || pendingStop != nil
        if needed, timer == nil {
            let source = DispatchSource.makeTimerSource(queue: queue)
            source.schedule(deadline: .now() + timing.tick, repeating: timing.tick)
            source.setEventHandler { [weak self] in self?.tick() }
            source.resume()
            timer = source
        } else if !needed, let timer {
            timer.cancel()
            self.timer = nil
        }
    }

    private func tick() {
        let now = clock.now
        if let stop = pendingStop, now >= stop.deadline { finishStop(stop.connection, stop.expiredResult) }
        guard wanted else { return }
        switch stage {
        case .connectingVideo(let deadline):
            if now >= deadline, let video, let route { fail(route.failure(of: video, channel: .video)) }
        case .connectingControl(let deadline):
            if now >= deadline, let control, let route { fail(route.failure(of: control, channel: .control)) }
        case .resetting(_, let deadline):
            // 停止の応答が届かなくても映像は始められるため、待ち切ったら開始へ進みます。
            if now >= deadline { sendStart() }
        case .starting(_, let deadline):
            if now >= deadline { fail(.startReplyTimedOut) }
        case .awaitingVideo(let deadline):
            if now >= deadline { fail(.noVideo(lastIssue)) }
        case .streaming:
            checkStall(now)
        case .idle, .waitingToRetry, .waitingForStop:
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
        failures += 1
        setPhase(.interrupted(reason))
        stage = .waitingToRetry
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.wanted, case .waitingToRetry = self.stage else { return }
            self.retryWork = nil
            self.beginSessionWhenIdle()
        }
        retryWork = work
        queue.asyncAfter(deadline: .now() + timing.retryDelay(afterFailures: failures), execute: work)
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
        if readyControl == nil { control?.cancel() }
        control = nil
        controlReady = false
        let completions = completion.map { [$0] } ?? []
        if let pendingStop {
            readyControl?.cancel()
            pendingStop.add(completions)
        } else if !deviceMayBeStreaming {
            readyControl?.cancel()
            completions.forEach { $0(.notStartedOnDevice) }
        } else if let readyControl {
            let request = EyeControlRequest(command: .stopStream, transaction: transactions.next())
            pendingStop = EyeStopRequest(
                client: self, connection: readyControl, request: request, deadline: deadline(timing.replyTimeout),
                framer: controlFramer, completions: completions)
            send(request, on: readyControl)
        } else if connectForStop, let route {
            let connection = route.connection(port: endpoint.controlPort)
            pendingStop = EyeStopRequest(
                client: self, connection: connection, request: nil, deadline: deadline(timing.connectTimeout),
                framer: .control(), completions: completions)
            startControl(connection)
        } else {
            completions.forEach { $0(.receiveStoppedOnly(.glassesNotFound)) }
        }
    }

    private func stopConnectionStateChanged(_ state: NWConnection.State, _ connection: NWConnection) {
        guard let stop = pendingStop else { return }
        switch state {
        case .ready where stop.request == nil:
            let request = EyeControlRequest(command: .stopStream, transaction: transactions.next())
            stop.sent(request, deadline: deadline(timing.replyTimeout))
            receiveControl(on: connection)
            send(request, on: connection)
        case .failed, .cancelled:
            finishStop(connection, stop.lostResult)
        default:
            break
        }
    }

    private func stopControlReceived(_ data: Data?, ended: Bool, connection: NWConnection) {
        guard let stop = pendingStop else { return }
        if let result = stop.received(data, ended: ended) {
            finishStop(connection, result)
        } else {
            receiveControl(on: connection)
        }
    }

    private func finishStop(_ connection: NWConnection, _ result: EyeStopResult) {
        guard let stop = pendingStop, stop.connection === connection else { return }
        pendingStop = nil
        if result == .deviceStopConfirmed { deviceMayBeStreaming = false }
        stop.finish(result)
        if wanted, case .waitingForStop = stage { beginSession() }
        updateTimer()
    }

    private func setPhase(_ new: EyeStreamPhase) {
        guard new != phase else { return }
        phase = new
        onEvent(.phase(new))
    }

    private func deadline(_ interval: TimeInterval) -> ContinuousClock.Instant {
        clock.now + .seconds(interval)
    }
}
