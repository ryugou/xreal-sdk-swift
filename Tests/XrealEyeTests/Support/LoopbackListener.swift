import Network

/// この機器自身（127.0.0.1）でだけ待ち受けます。ほかのネットワークからは届きません。
final class LoopbackListener: @unchecked Sendable {
    private let queue: DispatchQueue
    private let accept: @Sendable (NWConnection) -> Void

    // 以下は `queue` の中だけで使います。
    private var listener: NWListener?
    /// 最初に待ち受けたときに決まります。待ち受け直しても変わりません。
    private(set) var port: UInt16 = 0
    private var waiter: CheckedContinuation<Void, Error>?

    /// - Parameter accept: つながった相手を `queue` から受け取ります。
    init(queue: DispatchQueue, accept: @escaping @Sendable (NWConnection) -> Void) {
        self.queue = queue
        self.accept = accept
    }

    deinit {
        listener?.cancel()
    }

    /// 待ち受けを始めます。`close()` の後に呼ぶと、同じポートで待ち受け直します。
    ///
    /// 待ち受けていない間に、ほかの接続が同じポートを使うことがあります。その接続を閉じた後も約30秒は使えないため、空くまで繰り返します。
    func open() async throws {
        let deadline = ContinuousClock.now + .seconds(60)
        while true {
            do {
                return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    queue.async { self.open(continuation) }
                }
            } catch NWError.posix(.EADDRINUSE) where ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    /// 待ち受けをやめます。`queue` の中で呼びます。
    func close() {
        listener?.cancel()
        listener = nil
    }

    private func open(_ continuation: CheckedContinuation<Void, Error>) {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port) ?? .any)
        parameters.allowLocalEndpointReuse = true
        do {
            let listener = try NWListener(using: parameters)
            self.listener = listener
            waiter = continuation
            listener.newConnectionHandler = { [accept] in accept($0) }
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                guard let self, let listener, listener === self.listener else { return }
                self.stateChanged(state, listener)
            }
            listener.start(queue: queue)
        } catch {
            continuation.resume(throwing: error)
        }
    }

    private func stateChanged(_ state: NWListener.State, _ listener: NWListener) {
        switch state {
        case .ready:
            port = listener.port?.rawValue ?? 0
            waiter?.resume()
            waiter = nil
        case .failed(let error):
            waiter?.resume(throwing: error)
            waiter = nil
        default:
            break
        }
    }
}
