import Dispatch
import Foundation
import Network

/// 模擬のメガネの、1つのポートです。つながった相手と、1Sと同じ形のメッセージをやり取りします。渡されたキューの中だけで使います。
final class LoopbackService: @unchecked Sendable {
    /// 待ち受けを始める処理です。``LoopbackListener/open(_:)`` と同じように、整えば `nil` を、始められなければ理由を知らせます。
    typealias Listen = @Sendable (LoopbackListener, @escaping @Sendable ((any Error)?) -> Void) -> Void

    /// 受け取るメッセージの長さの上限（バイト）です。要求は、どれも十数バイトです。
    private static let longestRequest = 1024
    /// 1回に読む量（バイト）です。
    private static let readChunk = 4096

    private let queue: DispatchQueue
    private let listen: Listen
    private let onMessage: @Sendable (EyeMessage, NWConnection) -> Void
    private var listener: LoopbackListener?
    /// 整うのを待っている、新しい待ち受けです。
    private var opening: LoopbackListener?
    /// `opening` の結果を待っている相手です。
    private var waiting: [@Sendable ((any Error)?) -> Void] = []
    /// つながっている相手です。
    private(set) var connections: [NWConnection] = []
    /// `false` にすると、つながっている相手をすべて切り、新しい相手とはつながりません。
    var isReachable = true {
        didSet { if !isReachable { disconnect() } }
    }

    /// - Parameter onMessage: 届いたメッセージを、送った相手と一緒に受け取ります。
    init(
        queue: DispatchQueue, listen: @escaping Listen = { $0.open($1) },
        onMessage: @escaping @Sendable (EyeMessage, NWConnection) -> Void = { _, _ in }
    ) {
        self.queue = queue
        self.listen = listen
        self.onMessage = onMessage
    }

    /// 待ち受けるたびに変わります。待ち受けていなければ `nil` です。
    var port: UInt16? { listener?.port?.rawValue }

    /// 待ち受けを始めます。すでに待ち受けていれば、新しい待ち受けが整ってから入れ替えます。つながっている相手は、そのままです。
    ///
    /// - Parameter completion: 一度だけ呼びます。待ち受けが整えば `nil` を、始められなければ理由を渡します。整う前にもう一度呼ぶと、先に渡した分にも、新しい待ち受けの結果を渡します。整う前に閉じると、`ECANCELED` を渡します。
    func open(_ completion: @escaping @Sendable ((any Error)?) -> Void) {
        let next = LoopbackListener(queue: queue) { [weak self] in self?.accept($0) }
        opening = next
        waiting.append(completion)
        listen(next) { [weak self, weak next] error in
            // もう一度呼ばれたか、閉じた後なら、この待ち受けは使いません。
            guard let self, let next, next === opening else { return }
            if error == nil { listener = next }
            finishOpening(error)
        }
    }

    /// 待ち受けをやめ、つながっている相手をすべて切ります。
    func close() {
        listener = nil
        disconnect()
        finishOpening(NWError.posix(.ECANCELED))
    }

    private func finishOpening(_ error: (any Error)?) {
        let completions = waiting
        (opening, waiting) = (nil, [])
        for completion in completions { completion(error) }
    }

    /// つながっている相手の全員に送ります。
    func send(_ messages: [EyeMessage]) {
        guard !connections.isEmpty else { return }
        let data = messages.reduce(into: Data()) { $0 += $1.encoded }
        for connection in connections { connection.send(content: data, completion: .idempotent) }
    }

    private func accept(_ connection: NWConnection) {
        guard isReachable else {
            connection.cancel()
            return
        }
        connections.append(connection)
        connection.start(queue: queue)
        EyeMessageReader(connection, framer: EyeMessageFramer(maxPayload: Self.longestRequest), chunk: Self.readChunk) {
            [weak self, weak connection] event in
            guard let connection else { return }
            switch event {
            case .messages(let messages):
                for message in messages { self?.onMessage(message, connection) }
            case .ended:
                connection.cancel()
                self?.connections.removeAll { $0 === connection }
            }
        }.start()
    }

    private func disconnect() {
        for connection in connections { connection.cancel() }
        connections = []
    }
}
