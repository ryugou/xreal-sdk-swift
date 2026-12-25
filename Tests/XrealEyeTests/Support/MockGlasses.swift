import Foundation
import Network
import Testing
@testable import XrealEye

/// 試験用の模擬メガネです。この機器自身（127.0.0.1）でだけ待ち受け、Eyeと同じ形で映像の開始・停止に応え、試験用のHEVCを送ります。
/// まねるのは、公開資料で確かめられている振る舞い（開始・停止の応答、最初のパラメータの組、情報の読み取りと設定の変更、制御の接続への自発の通知）だけです。
/// 実機で動くことの代わりにはなりません。
final class MockGlasses: @unchecked Sendable {
    enum StartReply: Sendable, Equatable {
        case accept
        case reject(status: UInt8)
        /// 応答せず、映像も送りません。
        case silent
        /// 応答しませんが、映像は送ります。
        case silentButStream
        /// 自発の通知と古い取引番号の応答を、本当の応答と同じ書き込みに連ねてから受け付けます。
        case acceptAfterNoise
    }

    enum StopReply: Sendable, Equatable {
        case accept
        case reject(status: UInt8)
        /// 映像は止めますが、応答しません。
        case silent
        /// 映像も止めず、応答もしません。
        case ignore
    }

    /// 情報の読み取りと設定の変更への応え方です。
    enum SettingReply: Sendable, Equatable {
        case answer
        /// 読み取った値の代わりに、この数を返します。
        case number(UInt64)
        case reject(status: UInt8)
        /// 読めない本体を返します。
        case unreadable
        /// 応答しません。差した直後の1Sも、接続だけを受け付けて応答しません。
        case silent
    }

    enum Delivery: Sendable, Equatable {
        /// 1メッセージを1回で書きます。
        case whole
        /// 1メッセージをこのバイト数ずつに分けて書きます。
        case split(Int)
        /// このメッセージ数ずつ連ねて1回で書きます。
        case coalesced(Int)
    }

    struct Behavior: Sendable, Equatable {
        var startReply: StartReply = .accept
        var stopReply: StopReply = .accept
        var settingReply: SettingReply = .answer
        /// この種類の設定の要求にだけ、応答しません。
        var unansweredKinds: Set<UInt16> = []
        /// 設定の要求が届いてから応えるまでの間です。
        var settingDelay: TimeInterval = 0
        var delivery: Delivery = .whole
        var frameInterval: TimeInterval = 1.0 / 30
        /// 開始を受け付けてから最初のコマを送るまでの間です。
        var firstFrameDelay: TimeInterval = 0
        /// 一度だけ、開始からこのコマ数を送ったら映像を止めます。次の開始か `resumeVideo()` まで送りません。
        var pauseAfterFrames: Int?
        /// 一度だけ、開始からこのコマ数を送ったら映像の接続を閉じます。
        var closeVideoAfterFrames: Int?
        /// 一度だけ、開始からこのコマ数を送ったら、上限を超える長さの見出しを送ります。
        var corruptAfterFrames: Int?
    }

    /// 温度の知らせの種類です。
    private static let unsolicitedKind: UInt16 = 0x278A
    /// 上限を超える長さです。
    static let corruptLength: UInt32 = 0xFFFF_FFF0
    /// コマごとに進める、撮影した時刻です。単位はナノ秒です。
    static let captureInterval: UInt64 = 33_333_333
    /// 1回に読む量（バイト）です。
    private static let readChunk = 4096

    private let clip: HEVCTestClip
    private let queue = DispatchQueue(label: "mock.glasses")
    private let frameMessages: [Data]
    private lazy var video = LoopbackListener(queue: queue) { [weak self] in self?.acceptVideo($0) }
    private lazy var control = LoopbackListener(queue: queue) { [weak self] in self?.acceptControl($0) }

    // 以下は `queue` の中だけで使います。
    private var behavior = Behavior()
    private var currentVideo: NWConnection?
    private var connections: [NWConnection] = []
    private var controlConnections: [NWConnection] = []
    private var log: [SimulatedRequest] = []
    private var device = SimulatedSettings()
    /// 届いて、まだ応えていない設定の要求の数です。
    private var unanswered = 0
    private var mostUnanswered = 0
    private var videoAccepted = 0
    private var controlAccepted = 0
    private var streaming = false
    private var headerPending = false
    private var streamFrames = 0
    private var nextFrame = 0
    /// 映像を止めています。
    private var held = false
    private var timer: DispatchSourceTimer?

    init(clip: HEVCTestClip) {
        self.clip = clip
        frameMessages = clip.frameMessages
    }

    deinit {
        timer?.cancel()
        connections.forEach { $0.cancel() }
    }

    // MARK: - 試験から使う操作

    /// 待ち受けを始めます。`suspend()` の後に呼ぶと、同じポートで待ち受け直します。
    func start() async throws {
        // 受信側は映像、制御の順に接続します。映像だけが先につながらないよう、制御から待ち受けます。
        try await control.listen()
        try await video.listen()
    }

    /// 接続先です。待ち受けを始めた後に使います。
    func endpoint() throws -> EyeEndpoint {
        let ports = queue.sync { (video.port, control.port) }
        return try EyeEndpoint(
            host: EyeProtocol.loopbackHost, videoPort: try #require(ports.0).rawValue, controlPort: try #require(ports.1).rawValue)
    }

    func setBehavior(_ change: @Sendable (inout Behavior) -> Void) {
        queue.sync { change(&behavior) }
    }

    /// ケーブルを抜いたときのように、待ち受けとすべての接続を閉じます。`start()` で同じポートに戻ります。
    func suspend() {
        queue.sync {
            video.close()
            control.close()
            dropConnections()
        }
    }

    /// 制御の待ち受けと接続だけを閉じます。
    func suspendControl() {
        queue.sync { control.close() }
        dropControlConnections()
    }

    /// `suspendControl()` で閉じた制御を、同じポートで待ち受け直します。
    func resumeControl() async throws {
        try await control.listen()
    }

    /// `pauseAfterFrames` で止めた映像を、同じ接続のまま送り直します。
    func resumeVideo() {
        queue.sync { held = false }
    }

    /// 制御の接続だけを閉じます。映像は送り続けます。
    func dropControlConnections() {
        queue.sync {
            controlConnections.forEach { $0.cancel() }
            controlConnections.removeAll()
        }
    }

    /// つながっている制御の接続へ、メガネが自分から送る知らせのように、取引番号のないメッセージを送ります。
    func notify(_ kind: UInt16, _ payload: [UInt8]) {
        queue.sync { sendToControl(EyeMessage(kind: kind, payload: Data(payload)).encoded) }
    }

    /// 上限を超える長さの見出しを、制御の接続へ送ります。
    func corruptControl() {
        queue.sync { sendToControl(Self.corruptHeader(kind: Self.unsolicitedKind)) }
    }

    private func sendToControl(_ data: Data) {
        controlConnections.forEach { $0.send(content: data, completion: .idempotent) }
    }

    var settings: SimulatedSettings {
        get { queue.sync { device } }
        set { queue.sync { device = newValue } }
    }

    /// 同時に応答を待たせた、設定の要求の最大の数です。
    var maxUnansweredSettings: Int { queue.sync { mostUnanswered } }
    /// いま開いている制御の接続の数です。
    var openControlConnectionCount: Int { queue.sync { controlConnections.count } }
    /// 受け取った制御の要求です。
    var commands: [SimulatedRequest] { queue.sync { log } }
    var commandKinds: [UInt16] { queue.sync { log.map(\.kind) } }
    var videoConnectionCount: Int { queue.sync { videoAccepted } }
    var controlConnectionCount: Int { queue.sync { controlAccepted } }
    var isStreaming: Bool { queue.sync { streaming } }

    private func dropConnections() {
        stopStreaming()
        connections.forEach { $0.cancel() }
        connections.removeAll()
        controlConnections.removeAll()
        currentVideo = nil
    }

    // MARK: - 映像の接続

    private func acceptVideo(_ connection: NWConnection) {
        videoAccepted += 1
        connections.append(connection)
        currentVideo = connection
        connection.start(queue: queue)
        // 相手が閉じたことに気づくためだけに読みます。
        EyeMessageReader(connection, framer: .control(), chunk: Self.readChunk) { [weak self, weak connection] event in
            guard let self, let connection, case .ended = event else { return }
            connection.cancel()
            if currentVideo === connection { currentVideo = nil }
        }.start()
    }

    // MARK: - 制御の接続

    private func acceptControl(_ connection: NWConnection) {
        controlAccepted += 1
        connections.append(connection)
        controlConnections.append(connection)
        connection.start(queue: queue)
        EyeMessageReader(connection, framer: .control(), chunk: Self.readChunk) { [weak self, weak connection] event in
            guard let self, let connection else { return }
            switch event {
            case .messages(let messages):
                for message in messages { handle(message, on: connection) }
            case .ended:
                connection.cancel()
                controlConnections.removeAll { $0 === connection }
            }
        }.start()
    }

    private func handle(_ message: EyeMessage, on connection: NWConnection) {
        guard let command = SimulatedRequest(message) else { return }
        log.append(command)
        switch command.kind {
        case EyeCommand.startStream.kind: answerStart(command, on: connection)
        case EyeCommand.stopStream.kind: answerStop(command, on: connection)
        default: answerSetting(command, on: connection)
        }
    }

    private func answerStart(_ command: SimulatedRequest, on connection: NWConnection) {
        switch behavior.startReply {
        case .accept:
            connection.send(content: command.reply(), completion: .idempotent)
            beginStreaming()
        case .reject(let status):
            connection.send(content: command.reply(Self.rejected(status)), completion: .idempotent)
        case .silent:
            break
        case .silentButStream:
            beginStreaming()
        case .acceptAfterNoise:
            connection.send(content: Self.noise(before: command), completion: .idempotent)
            beginStreaming()
        }
    }

    private func answerStop(_ command: SimulatedRequest, on connection: NWConnection) {
        switch behavior.stopReply {
        case .accept:
            stopStreaming()
            connection.send(content: command.reply(), completion: .idempotent)
        case .reject(let status):
            connection.send(content: command.reply(Self.rejected(status)), completion: .idempotent)
        case .silent:
            stopStreaming()
        case .ignore:
            break
        }
    }

    /// 情報の読み取りと設定の変更に応えます。動作が記録されていない要求には応えません。
    private func answerSetting(_ command: SimulatedRequest, on connection: NWConnection) {
        unanswered += 1
        mostUnanswered = max(mostUnanswered, unanswered)
        queue.asyncAfter(deadline: .now() + behavior.settingDelay) { [self] in
            unanswered -= 1
            let body: [UInt8]? = switch behavior.settingReply {
            case .answer: device.answer(to: command)
            case .number(let value): EyeControlReply.body(.number(value))
            case .reject(let status): Self.rejected(status)
            case .unreadable: [0x22, 0x05]
            case .silent: nil
            }
            guard let body, !behavior.unansweredKinds.contains(command.kind) else { return }
            connection.send(content: command.reply(body), completion: .idempotent)
        }
    }

    /// 要求を拒む応答の本体です。
    private static func rejected(_ status: UInt8) -> [UInt8] { [0x22, 0x02, 0x08, status] }

    /// 取引番号に足りない短い通知、別の取引番号の通知、古い取引番号で拒む応答、本当の応答を1回の書き込みに連ねます。
    private static func noise(before command: SimulatedRequest) -> Data {
        let other = SimulatedRequest(
            kind: command.kind, transaction: (command.transaction &- 1) | EyeProtocol.transactionFlag, body: command.body)
        var data = EyeMessage(kind: unsolicitedKind, payload: Data([0x01, 0x02])).encoded
        data += EyeMessage(kind: unsolicitedKind, payload: bigEndian(other.transaction) + Data([0x22, 0x00])).encoded
        data += other.reply(rejected(1))
        data += command.reply()
        return data
    }

    private static func corruptHeader(kind: UInt16) -> Data {
        var header = Data()
        header.appendBigEndian(kind)
        header.appendBigEndian(corruptLength)
        return header
    }

    private static func bigEndian(_ value: UInt32) -> Data {
        var data = Data()
        data.appendBigEndian(value)
        return data
    }

    // MARK: - 映像を送る

    private func beginStreaming() {
        streaming = true
        headerPending = true
        streamFrames = 0
        nextFrame = 0
        held = false
        timer?.cancel()
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now() + behavior.firstFrameDelay, repeating: behavior.frameInterval)
        source.setEventHandler { [weak self] in self?.sendNext() }
        source.resume()
        timer = source
    }

    private func stopStreaming() {
        streaming = false
        headerPending = false
        timer?.cancel()
        timer = nil
    }

    private func sendNext() {
        guard streaming, !held, let video = currentVideo, !triggerOneShot(on: video) else { return }
        var messages: [Data] = []
        if headerPending {
            headerPending = false
            messages.append(clip.headerMessage)
        }
        let count: Int
        if case .coalesced(let size) = behavior.delivery { count = max(size, 1) } else { count = 1 }
        for _ in 0..<count {
            streamFrames += 1
            messages.append(HEVCTestClip.stamped(
                frameMessages[nextFrame], capturedAt: UInt64(streamFrames) * Self.captureInterval))
            nextFrame = (nextFrame + 1) % frameMessages.count
        }
        write(messages, to: video)
    }

    private func write(_ messages: [Data], to video: NWConnection) {
        switch behavior.delivery {
        case .whole:
            messages.forEach { video.send(content: $0, completion: .idempotent) }
        case .split(let size):
            for message in messages {
                var offset = 0
                while offset < message.count {
                    let end = min(offset + max(size, 1), message.count)
                    video.send(content: message.subdata(in: offset..<end), completion: .idempotent)
                    offset = end
                }
            }
        case .coalesced:
            video.send(content: messages.reduce(Data(), +), completion: .idempotent)
        }
    }

    /// 一度だけの仕掛け（止める・閉じる・壊す）を、決めたコマ数に達したら動かします。動かしたら `true` を返します。
    private func triggerOneShot(on video: NWConnection) -> Bool {
        if let limit = behavior.pauseAfterFrames, streamFrames >= limit {
            behavior.pauseAfterFrames = nil
            held = true
            return true
        }
        if let limit = behavior.closeVideoAfterFrames, streamFrames >= limit {
            behavior.closeVideoAfterFrames = nil
            video.cancel()
            currentVideo = nil
            return true
        }
        if let limit = behavior.corruptAfterFrames, streamFrames >= limit {
            behavior.corruptAfterFrames = nil
            video.send(content: Self.corruptHeader(kind: EyeProtocol.videoKind), completion: .idempotent)
            held = true
            return true
        }
        return false
    }
}
