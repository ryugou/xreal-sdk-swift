import Foundation
import Network

/// 制御の接続から、使う側へ届く知らせです。
enum ControlEvent: Sendable {
    /// 要求を送れるようになりました。
    case ready
    case message(EyeMessage)
    /// 接続を失いました。この後は何も届かないため、使い続けるには参加し直します。
    case lost(GlassesInterruption)
}

/// メガネの制御の接続です。同じメガネへは1本だけつなぎ、映像の受信とメガネの操作で分け合います。
/// 1Sが制御の接続を同時に何本受け付けるかは記録がなく、1本での動作だけが確かめられているためです。
final class ControlConnection: @unchecked Sendable {
    private struct Peer: Hashable {
        let host: String
        let port: UInt16
    }

    private struct User {
        let queue: DispatchQueue
        let handler: @Sendable (Int, ControlEvent) -> Void
    }

    /// 1回に読む量（バイト）です。
    private static let readChunk = 16 * 1024

    /// 開いている接続と、それぞれの状態を守ります。
    private static let lock = NSLock()
    nonisolated(unsafe) private static var opened: [Peer: ControlConnection] = [:]
    nonisolated(unsafe) private static var lastID = 0

    private let peer: Peer
    private let route: EyeRoute
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "glasses.control", qos: .userInitiated)

    // 以下は `lock` で守ります。
    private var users: [Int: User] = [:]
    private var isReady = false
    private var isClosed = false
    private var transactions = EyeTransactionCounter(seed: UInt32.random(in: 1...0x7FFF_FFFF))

    /// 使い始めます。開いている接続があれば分け合い、なければ `route` でつなぎます。
    ///
    /// - Parameters:
    ///   - queue: 知らせを受け取る直列キューです。このキューの中から呼びます。
    ///   - handler: 知らせを届いた順に受け取ります。最初の値は、返した ``ControlUse`` の番号です。使い終えた後にも、それまでの知らせが届くことがあります。
    static func join(
        _ endpoint: EyeEndpoint, route: EyeRoute, connectTimeout: TimeInterval, queue: DispatchQueue,
        handler: @escaping @Sendable (Int, ControlEvent) -> Void
    ) -> ControlUse {
        let peer = Peer(host: endpoint.host, port: endpoint.controlPort)
        return lock.withLock {
            let shared = opened[peer] ?? open(peer, route: route, connectTimeout: connectTimeout)
            lastID += 1
            let id = lastID
            shared.users[id] = User(queue: queue, handler: handler)
            if shared.isReady { queue.async { handler(id, .ready) } }
            return ControlUse(id: id, connection: shared)
        }
    }

    /// `lock` の中で呼びます。
    private static func open(_ peer: Peer, route: EyeRoute, connectTimeout: TimeInterval) -> ControlConnection {
        let shared = ControlConnection(peer: peer, route: route)
        opened[peer] = shared
        shared.connection.stateUpdateHandler = { [weak shared] in shared?.stateChanged($0) }
        shared.connection.start(queue: shared.queue)
        shared.queue.asyncAfter(deadline: .now() + connectTimeout) { [weak shared] in shared?.connectTimedOut() }
        return shared
    }

    private init(peer: Peer, route: EyeRoute) {
        self.peer = peer
        self.route = route
        connection = route.connection(port: peer.port)
    }

    // MARK: - 使う側からの操作

    fileprivate func send(_ command: EyeCommand) -> EyeControlRequest {
        let request = Self.lock.withLock { EyeControlRequest(command: command, transaction: transactions.next()) }
        connection.send(content: request.encoded, completion: .contentProcessed { [weak self] error in
            if let error { self?.close(.sendFailed(error)) }
        })
        return request
    }

    fileprivate func leave(_ id: Int) {
        Self.lock.withLock {
            guard users.removeValue(forKey: id) != nil, users.isEmpty else { return }
            shut()
        }
    }

    /// 接続を閉じ、使っている全員に理由を知らせます。
    fileprivate func close(_ reason: GlassesInterruption) {
        Self.lock.withLock {
            guard !isClosed else { return }
            post(.lost(reason))
            shut()
        }
    }

    // MARK: - 接続の変化

    private func stateChanged(_ state: NWConnection.State) {
        switch state {
        case .ready:
            Self.lock.withLock {
                isReady = true
                post(.ready)
            }
            EyeMessageReader(connection, framer: .control(), chunk: Self.readChunk) { [weak self] in self?.received($0) }.start()
        case .failed:
            close(route.failure(of: connection))
        default:
            break
        }
    }

    private func connectTimedOut() {
        guard !Self.lock.withLock({ isReady }) else { return }
        close(route.failure(of: connection))
    }

    private func received(_ event: EyeMessageReader.Event) {
        switch event {
        case .messages(let messages): Self.lock.withLock { messages.forEach { post(.message($0)) } }
        case .ended(let reason): close(reason)
        }
    }

    /// `lock` の中で呼びます。
    private func post(_ event: ControlEvent) {
        for (id, user) in users { user.queue.async { user.handler(id, event) } }
    }

    /// `lock` の中で呼びます。
    private func shut() {
        isClosed = true
        users = [:]
        Self.opened[peer] = nil
        connection.cancel()
    }
}

/// 制御の接続を使う側の1つです。手放すと使い終えたことになり、使う側がいなくなると接続を閉じます。
final class ControlUse: Sendable {
    let id: Int
    private let connection: ControlConnection

    fileprivate init(id: Int, connection: ControlConnection) {
        self.id = id
        self.connection = connection
    }

    deinit {
        connection.leave(id)
    }

    /// 要求を送ります。送れなければ、接続を失ったことを知らせます。
    func send(_ command: EyeCommand) -> EyeControlRequest {
        connection.send(command)
    }

    /// 応答のない接続を閉じます。自分を含めて使っている全員に、接続を失ったことを知らせます。
    func discard(_ reason: GlassesInterruption) {
        connection.close(reason)
    }
}
