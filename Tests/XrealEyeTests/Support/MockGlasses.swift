import Foundation
import Network
@testable import XrealEye

/// 試験用の模擬メガネです。この機器自身（127.0.0.1）でだけ待ち受け、Eyeと同じ形で映像の開始・停止に応え、試験用のHEVCを送ります。
/// まねるのは、公開資料で確かめられている振る舞い（開始・停止の応答、最初のパラメータの組、制御の接続への自発の通知）だけです。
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

    enum Delivery: Sendable, Equatable {
        /// 1メッセージを1回で書きます。
        case whole
        /// 1メッセージをこのバイト数ずつに分けて書きます。
        case split(Int)
        /// このメッセージ数ずつ連ねて1回で書きます。
        case coalesced(Int)
    }

    struct Pause: Sendable, Equatable {
        var afterFrames: Int
        /// 送らない間です。`nil` なら次の開始まで送りません。
        var duration: TimeInterval?
    }

    struct Behavior: Sendable, Equatable {
        var startReply: StartReply = .accept
        var stopReply: StopReply = .accept
        var delivery: Delivery = .whole
        var frameInterval: TimeInterval = 1.0 / 30
        /// 開始を受け付けてから最初のコマを送るまでの間です。
        var firstFrameDelay: TimeInterval = 0
        /// 一度だけ、開始からこのコマ数を送ったら映像を止めます。
        var pause: Pause?
        /// 一度だけ、開始からこのコマ数を送ったら映像の接続を閉じます。
        var closeVideoAfterFrames: Int?
        /// 一度だけ、開始からこのコマ数を送ったら、上限を超える長さの見出しを送ります。
        var corruptAfterFrames: Int?
    }

    /// 受け取った制御の要求です。
    struct Command: Sendable, Equatable {
        let kind: UInt16
        let transaction: UInt32
        let body: [UInt8]
    }

    /// 自発の通知の種類です。公開資料で、制御の接続に届くと報告されています。
    private static let unsolicitedKind: UInt16 = 0x278A
    /// 上限を超える長さです。
    static let corruptLength: UInt32 = 0xFFFF_FFF0

    private let clip: HEVCTestEncoder.Clip
    private let queue = DispatchQueue(label: "mock.glasses")
    private let frameMessages: [Data]

    // 以下は `queue` の中だけで使います。
    private var behavior = Behavior()
    private var videoListener: NWListener?
    private var controlListener: NWListener?
    private var videoPort: UInt16 = 0
    private var controlPort: UInt16 = 0
    private var readyListeners = 0
    private var readyWaiter: CheckedContinuation<Void, Error>?
    private var currentVideo: NWConnection?
    private var connections: [NWConnection] = []
    private var controlConnections: [NWConnection] = []
    private var log: [Command] = []
    private var videoAccepted = 0
    private var controlAccepted = 0
    private var streaming = false
    private var headerPending = false
    private var streamFrames = 0
    private var nextFrame = 0
    private var heldUntil: Date?
    private var heldUntilRestart = false
    private var timer: DispatchSourceTimer?

    init(clip: HEVCTestEncoder.Clip) {
        self.clip = clip
        frameMessages = clip.frameMessages
    }

    deinit {
        timer?.cancel()
        videoListener?.cancel()
        controlListener?.cancel()
        connections.forEach { $0.cancel() }
    }

    // MARK: - 試験から使う操作

    /// 待ち受けを始めます。`suspend()` の後に呼ぶと、同じポートで待ち受け直します。
    func start() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { self.openListeners(continuation) }
        }
    }

    /// 接続先です。待ち受けを始めた後に使います。
    func endpoint() throws -> EyeEndpoint {
        let ports = queue.sync { (videoPort, controlPort) }
        return try EyeEndpoint(host: EyeProtocol.loopbackHost, videoPort: ports.0, controlPort: ports.1)
    }

    func setBehavior(_ change: @Sendable (inout Behavior) -> Void) {
        queue.sync { change(&behavior) }
    }

    /// ケーブルを抜いたときのように、待ち受けとすべての接続を閉じます。`start()` で同じポートに戻ります。
    func suspend() {
        queue.sync {
            videoListener?.cancel()
            controlListener?.cancel()
            videoListener = nil
            controlListener = nil
            dropConnections()
        }
    }

    /// 制御の接続だけを閉じます。映像は送り続けます。
    func dropControlConnections() {
        queue.sync {
            controlConnections.forEach { $0.cancel() }
            controlConnections.removeAll()
        }
    }

    var commands: [Command] { queue.sync { log } }
    var commandKinds: [UInt16] { queue.sync { log.map(\.kind) } }
    var videoConnectionCount: Int { queue.sync { videoAccepted } }
    var controlConnectionCount: Int { queue.sync { controlAccepted } }
    var isStreaming: Bool { queue.sync { streaming } }

    // MARK: - 待ち受け

    private func openListeners(_ continuation: CheckedContinuation<Void, Error>) {
        do {
            let video = try makeListener(port: videoPort)
            let control = try makeListener(port: controlPort)
            videoListener = video
            controlListener = control
            readyListeners = 0
            readyWaiter = continuation
            listen(video, isVideo: true)
            listen(control, isVideo: false)
        } catch {
            continuation.resume(throwing: error)
        }
    }

    /// この機器自身のアドレスにだけ結び付けます。ほかのネットワークからは届きません。
    private func makeListener(port: UInt16) throws -> NWListener {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port) ?? .any)
        parameters.allowLocalEndpointReuse = true
        return try NWListener(using: parameters)
    }

    private func listen(_ listener: NWListener, isVideo: Bool) {
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return connection.cancel() }
            if isVideo { self.acceptVideo(connection) } else { self.acceptControl(connection) }
        }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            guard let self, let listener else { return }
            self.listenerStateChanged(state, listener, isVideo: isVideo)
        }
        listener.start(queue: queue)
    }

    private func listenerStateChanged(_ state: NWListener.State, _ listener: NWListener, isVideo: Bool) {
        guard listener === (isVideo ? videoListener : controlListener) else { return }
        switch state {
        case .ready:
            let port = listener.port?.rawValue ?? 0
            if isVideo { videoPort = port } else { controlPort = port }
            readyListeners += 1
            if readyListeners == 2 {
                readyWaiter?.resume()
                readyWaiter = nil
            }
        case .failed(let error):
            readyWaiter?.resume(throwing: error)
            readyWaiter = nil
        default:
            break
        }
    }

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
        readVideo(connection)
    }

    /// 相手が閉じたことに気づくためだけに読みます。
    private func readVideo(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] _, _, isComplete, error in
            guard let self else { return }
            if isComplete || error != nil {
                if self.currentVideo === connection { self.currentVideo = nil }
                connection.cancel()
                return
            }
            self.readVideo(connection)
        }
    }

    // MARK: - 制御の接続

    private func acceptControl(_ connection: NWConnection) {
        controlAccepted += 1
        connections.append(connection)
        controlConnections.append(connection)
        connection.start(queue: queue)
        readControl(connection, framer: EyeMessageFramer(maxPayload: 1024))
    }

    private func readControl(_ connection: NWConnection, framer: EyeMessageFramer) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var framer = framer
            do {
                for message in try framer.append(data ?? Data()) { self.handle(message, on: connection) }
            } catch {
                connection.cancel()
                return
            }
            if isComplete || error != nil {
                connection.cancel()
                return
            }
            self.readControl(connection, framer: framer)
        }
    }

    private func handle(_ message: EyeMessage, on connection: NWConnection) {
        let bytes = [UInt8](message.payload)
        guard bytes.count >= EyeProtocol.transactionLength else { return }
        let transaction = EyeMessageFramer.bigEndianUInt32(bytes, at: 0)
        log.append(Command(kind: message.kind, transaction: transaction, body: Array(bytes[EyeProtocol.transactionLength...])))
        switch message.kind {
        case EyeCommand.startStream.rawValue: answerStart(transaction, on: connection)
        case EyeCommand.stopStream.rawValue: answerStop(transaction, on: connection)
        default: break  // 未知の番号には応えません。
        }
    }

    private func answerStart(_ transaction: UInt32, on connection: NWConnection) {
        let kind = EyeCommand.startStream.rawValue
        switch behavior.startReply {
        case .accept:
            connection.send(content: Self.reply(kind: kind, transaction: transaction, status: nil), completion: .idempotent)
            beginStreaming()
        case .reject(let status):
            connection.send(content: Self.reply(kind: kind, transaction: transaction, status: status), completion: .idempotent)
        case .silent:
            break
        case .silentButStream:
            beginStreaming()
        case .acceptAfterNoise:
            connection.send(content: Self.noise(before: transaction), completion: .idempotent)
            beginStreaming()
        }
    }

    private func answerStop(_ transaction: UInt32, on connection: NWConnection) {
        let kind = EyeCommand.stopStream.rawValue
        switch behavior.stopReply {
        case .accept:
            stopStreaming()
            connection.send(content: Self.reply(kind: kind, transaction: transaction, status: nil), completion: .idempotent)
        case .reject(let status):
            connection.send(content: Self.reply(kind: kind, transaction: transaction, status: status), completion: .idempotent)
        case .silent:
            stopStreaming()
        case .ignore:
            break
        }
    }

    /// 応答です。取引番号の後ろに `22 00`、拒むときは `22 02 08 <状態>` を付けます。取引番号は、1Sと同じく最上位ビットを落として返します。
    private static func reply(kind: UInt16, transaction: UInt32, status: UInt8?) -> Data {
        var payload = bigEndian(transaction & ~EyeProtocol.transactionFlag)
        payload.append(contentsOf: status.map { [0x22, 0x02, 0x08, $0] } ?? [0x22, 0x00])
        return EyeMessage(kind: kind, payload: payload).encoded
    }

    /// 取引番号に足りない短い通知、別の取引番号の通知、古い取引番号で拒む応答、本当の応答を1回の書き込みに連ねます。
    private static func noise(before transaction: UInt32) -> Data {
        let other = (transaction &- 1) | EyeProtocol.transactionFlag
        var data = EyeMessage(kind: unsolicitedKind, payload: Data([0x01, 0x02])).encoded
        data += EyeMessage(kind: unsolicitedKind, payload: bigEndian(other) + Data([0x22, 0x00])).encoded
        data += reply(kind: EyeCommand.startStream.rawValue, transaction: other, status: 1)
        data += reply(kind: EyeCommand.startStream.rawValue, transaction: transaction, status: nil)
        return data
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
        heldUntil = nil
        heldUntilRestart = false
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
        guard streaming, let video = currentVideo, !isHeld(), !triggerOneShot(on: video) else { return }
        var messages: [Data] = []
        if headerPending {
            headerPending = false
            messages.append(clip.headerMessage)
        }
        let count: Int
        if case .coalesced(let size) = behavior.delivery { count = max(size, 1) } else { count = 1 }
        for _ in 0..<count {
            messages.append(frameMessages[nextFrame])
            nextFrame = (nextFrame + 1) % frameMessages.count
        }
        streamFrames += count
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

    private func isHeld() -> Bool {
        if heldUntilRestart { return true }
        guard let until = heldUntil else { return false }
        if Date() < until { return true }
        heldUntil = nil
        return false
    }

    /// 一度だけの仕掛け（止める・閉じる・壊す）を、決めたコマ数に達したら動かします。動かしたら `true` を返します。
    private func triggerOneShot(on video: NWConnection) -> Bool {
        if let pause = behavior.pause, streamFrames >= pause.afterFrames {
            behavior.pause = nil
            if let duration = pause.duration { heldUntil = Date().addingTimeInterval(duration) } else { heldUntilRestart = true }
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
            var header = Data()
            header.appendBigEndian(EyeProtocol.videoKind)
            header.appendBigEndian(Self.corruptLength)
            video.send(content: header, completion: .idempotent)
            heldUntilRestart = true
            return true
        }
        return false
    }
}
