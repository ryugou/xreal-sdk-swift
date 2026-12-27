import Foundation

/// XREAL 1Sの情報を読み取り、明るさなどを変え、ボタンや温度の知らせを受け取ります。
///
/// 1Sとだけ有線のローカルTCPで通信します。XREAL Eyeを取り付けていない1Sでも使えます。``EyeStreamClient`` と同時に使うときは、メガネとの制御の接続を分け合います。
///
/// 読み取りと変更は、``GlassesControlPhase/connected`` の間に、どのスレッドからでも呼べます。メガネへは1つずつ求めるため、前の結果を待たずに呼んでもかまいません。順番どおりに変えるときは、前の結果を待ってから次を呼びます。
public final class GlassesControl: @unchecked Sendable {
    /// 明るさの段階です。
    public static let brightnessLevels = 0...9

    private typealias Answer = Result<EyeControlOutcome, GlassesControlError>

    private static let log = EventLog("GlassesControl")

    private struct Question {
        let command: EyeCommand
        /// 答えを一度だけ受け取ります。
        let completion: @Sendable (Answer) -> Void
    }

    /// 応答を待っている要求です。
    private struct Current {
        let request: EyeControlRequest
        let deadline: ContinuousClock.Instant
        /// `nil` は、メガネが応答するかどうかを確かめるための要求です。
        let question: Question?
    }

    private let endpoint: EyeEndpoint
    private let timing: EyeStreamTiming
    private let onEvent: @Sendable (GlassesEvent) -> Void
    private let queue = DispatchQueue(label: "glasses.operation", qos: .userInitiated)
    private let clock = ContinuousClock()
    private let ticker: EyeTicker
    private let retry: EyeRetry

    // 以下は `queue` の中だけで使います。古い接続からの知らせは捨てます。
    private var phase = GlassesControlPhase.stopped
    private var control: ControlUse?
    private var current: Current?
    private var waiting: [Question] = []
    /// メガネから最後に何かが届いた時刻です。
    private var heardAt = ContinuousClock.now

    /// 操作を準備します。``start()`` を呼ぶまで通信しません。
    ///
    /// - Parameter onEvent: メガネからの知らせを受け取ります。内部の直列キューから順に呼びます。
    public convenience init(onEvent: @escaping @Sendable (GlassesEvent) -> Void) {
        self.init(endpoint: .glasses, timing: .standard, onEvent: onEvent)
    }

    init(endpoint: EyeEndpoint, timing: EyeStreamTiming, onEvent: @escaping @Sendable (GlassesEvent) -> Void) {
        self.endpoint = endpoint
        self.timing = timing
        self.onEvent = onEvent
        ticker = EyeTicker(queue: queue, interval: timing.tick)
        retry = EyeRetry(queue: queue, timing: timing)
    }

    /// メガネとつなぎます。止めるまでは、途切れても自動で接続し直します。すでに始めているときは何もしません。
    public func start() {
        queue.async { [self] in
            guard phase == .stopped else { return }
            setPhase(.connecting)
            ticker.run(true) { [weak self] in self?.tick() }
            connect()
        }
    }

    /// メガネとの接続を終えます。変えた設定は、元に戻しません。
    public func stop() {
        queue.async { [self] in
            guard phase != .stopped else { return }
            retry.cancel()
            ticker.run(false) {}
            setPhase(.stopped)
            close()
        }
    }

    // MARK: - 読み取りと変更

    /// メガネのソフトウェアの版を読み取ります。
    public func softwareVersion() async throws(GlassesControlError) -> String {
        try await request(.softwareVersion, reading: \.text)
    }

    /// メガネのDSPの版を読み取ります。
    public func dspVersion() async throws(GlassesControlError) -> String {
        try await request(.dspVersion, reading: \.text)
    }

    /// 左右の目とEyeのカメラの、位置と向きと視野を読み取ります。
    ///
    /// メガネごとに工場で測った値で、使っている間は変わりません。約220 KBあるため、ほかの読み取りより時間がかかります。
    public func calibration() async throws(GlassesControlError) -> GlassesCalibration {
        try await request(.calibration) { (outcome) throws(GlassesControlError) in
            guard let record = outcome.text else { return nil }
            return try GlassesCalibration(factoryRecord: record)
        }
    }

    /// 画面の明るさを変えます。
    ///
    /// - Parameter level: ``brightnessLevels`` のどれかです。大きいほど明るくなります。
    public func setBrightness(_ level: Int) async throws(GlassesControlError) {
        guard Self.brightnessLevels.contains(level) else { throw .invalidBrightness(level) }
        try await change(.setBrightness(UInt8(level)))
    }

    /// レンズの調光の段階を変えます。
    public func setDimming(_ dimming: GlassesDimming) async throws(GlassesControlError) {
        try await change(.setDimming(dimming))
    }

    /// いまの画面の見せ方を読み取ります。
    public func displayMode() async throws(GlassesControlError) -> GlassesDisplayMode {
        try await request(.displayMode) { outcome in
            let value: UInt32
            switch outcome {
            case .accepted: value = 0
            case .number(let number): value = number
            default: return nil
            }
            return GlassesDisplayMode.allCases.first { $0.value == value }
        }
    }

    /// 画面の見せ方を変えます。メガネが受け付けた後、画面は約2秒途切れてから切り替わります。
    public func setDisplayMode(_ mode: GlassesDisplayMode) async throws(GlassesControlError) {
        try await change(.setDisplayMode(mode))
    }

    private func change(_ command: EyeCommand) async throws(GlassesControlError) {
        try await request(command) { $0 == .accepted ? () : nil }
    }

    /// メガネに求め、応答から値を読みます。
    ///
    /// - Parameter value: 読めなければ `nil` を返します。
    private func request<Value>(
        _ command: EyeCommand, reading value: (EyeControlOutcome) throws(GlassesControlError) -> Value?
    ) async throws(GlassesControlError) -> Value {
        let answer = await withCheckedContinuation { continuation in
            queue.async { [self] in
                ask(Question(command: command) { continuation.resume(returning: $0) })
            }
        }
        let result = answer.flatMap { outcome -> Result<Value, GlassesControlError> in
            if case .rejected(let status) = outcome { return .failure(.rejected(status: status)) }
            return Result { () throws(GlassesControlError) in
                guard let value = try value(outcome) else { throw .replyUnreadable }
                return value
            }
        }
        // 校正値は1台ごとに違い、どのメガネかが分かるため、読み取った値は出しません。
        switch result {
        case .success: Self.log.notice("answered", ["command": command])
        case .failure(let reason): Self.log.failed(to: "request \(command)", reason)
        }
        return try result.get()
    }

    // MARK: - 接続

    private func connect() {
        do {
            let route = try EyeRoute(endpoint: endpoint, afterFailures: retry.failures)
            Self.log.connecting(over: route.link, afterFailures: retry.failures)
            control = ControlConnection.join(route, connectTimeout: timing.connectTimeout, queue: queue) {
                [weak self] id, event in
                self?.controlChanged(id, event)
            }
        } catch {
            fail(error)
        }
    }

    private func controlChanged(_ id: Int, _ event: ControlEvent) {
        guard id == control?.id else { return }
        switch event {
        case .ready: probe()
        case .message(let message): received(message)
        case .lost(let reason): fail(reason)
        }
    }

    /// 途切れを知らせ、間を置いて接続し直します。
    private func fail(_ reason: GlassesInterruption) {
        setPhase(.interrupted(reason))
        close()
        retry.schedule { [weak self] in self?.connect() }
    }

    /// 接続を手放し、待っていた要求に理由を返します。理由を受け取った側が新しい状態を読めるように、状態を知らせた後に呼びます。
    private func close() {
        control = nil
        let unanswered = current?.question
        let unsent = waiting
        current = nil
        waiting = []
        unanswered?.completion(.failure(.disconnected))
        unsent.forEach { $0.completion(.failure(.notConnected)) }
    }

    private func setPhase(_ new: GlassesControlPhase) {
        guard new != phase else { return }
        phase = new
        Self.log.changed(to: new, failing: "reach glasses")
        onEvent(.phase(new))
    }

    // MARK: - 要求と応答

    private func ask(_ question: Question) {
        guard phase == .connected else {
            question.completion(.failure(.notConnected))
            return
        }
        waiting.append(question)
        sendNext()
    }

    private func sendNext() {
        guard current == nil, !waiting.isEmpty else { return }
        let question = waiting.removeFirst()
        send(question.command, for: question)
    }

    /// メガネが応答するかどうかを、版を読み取って確かめます。接続できても、差した直後の数十秒は応答しないことがあります。
    private func probe() {
        send(.softwareVersion, for: nil)
    }

    private func send(_ command: EyeCommand, for question: Question?) {
        guard let control else { return }
        let timeout = command == .calibration ? timing.calibrationTimeout : timing.replyTimeout
        current = Current(request: control.send(command), deadline: clock.now + .seconds(timeout), question: question)
    }

    private func received(_ message: EyeMessage) {
        heardAt = clock.now
        if let event = GlassesEvent(message) {
            Self.log.notice("received", ["event": event])
            onEvent(event)
            return
        }
        guard let current, let outcome = EyeControlReply(message)?.outcome(for: current.request) else { return }
        self.current = nil
        retry.succeeded()
        if phase != .connected, let version = outcome.text { Self.log.notice("connected", ["version": version]) }
        setPhase(.connected)
        current.question?.completion(.success(outcome))
        sendNext()
    }

    /// 応答の期限と、何も届かない長さを確かめます。
    private func tick() {
        let now = clock.now
        if let current {
            guard now >= current.deadline else { return }
            self.current = nil
            if let question = current.question {
                question.completion(.failure(.replyTimedOut))
                probe()
            } else {
                control?.discard(.noData)
            }
        } else if phase == .connected, now >= heardAt + .seconds(timing.idleTimeout) {
            probe()
        }
    }
}
