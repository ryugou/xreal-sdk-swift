import Dispatch
import Network

/// この機器自身（127.0.0.1）でだけ待ち受けます。ほかの機器からは届きません。渡されたキューの中だけで使います。
final class LoopbackListener: @unchecked Sendable {
    let queue: DispatchQueue
    private let accept: @Sendable (NWConnection) -> Void
    private var listener: NWListener?
    private var completion: (@Sendable ((any Error)?) -> Void)?
    /// 最初に待ち受けたときに決まります。待ち受け直しても変わりません。一度も待ち受けていなければ `nil` です。
    private(set) var port: NWEndpoint.Port?

    /// - Parameter accept: つながった相手を受け取ります。
    init(queue: DispatchQueue, accept: @escaping @Sendable (NWConnection) -> Void) {
        self.queue = queue
        self.accept = accept
    }

    deinit {
        listener?.cancel()
    }

    /// 待ち受けを始めます。``close()`` の後に呼ぶと、同じポートで待ち受け直します。
    ///
    /// - Parameter completion: 一度だけ呼びます。待ち受けが整えば `nil` を、始められなければ理由を渡します。どちらかになる前に閉じるか手放すと、呼びません。
    func open(_ completion: @escaping @Sendable ((any Error)?) -> Void) {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: port ?? .any)
        parameters.allowLocalEndpointReuse = true
        do {
            let listener = try NWListener(using: parameters)
            self.listener = listener
            self.completion = completion
            listener.newConnectionHandler = { [accept] in accept($0) }
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                guard let self, let listener, listener === self.listener else { return }
                self.stateChanged(state, listener)
            }
            listener.start(queue: queue)
        } catch {
            completion(error)
        }
    }

    /// 待ち受けをやめます。つながっている接続は残ります。
    func close() {
        listener?.cancel()
        listener = nil
    }

    private func stateChanged(_ state: NWListener.State, _ listener: NWListener) {
        switch state {
        case .ready:
            port = listener.port
            finishOpening(nil)
        case .waiting(let error), .failed(let error):
            finishOpening(error)
        default:
            break
        }
    }

    private func finishOpening(_ error: NWError?) {
        completion?(error)
        completion = nil
    }
}
