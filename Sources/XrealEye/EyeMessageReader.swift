import Foundation
import Network

/// 接続から届くバイト列を読み続け、メッセージに区切って渡します。
///
/// 接続のキューの中だけで使います。読んでいる間は接続が持ち続けるため、使う側は持たなくてもかまいません。使い終えたら、接続を `cancel()` で閉じます。
final class EyeMessageReader: @unchecked Sendable {
    enum Event: Equatable, Sendable {
        /// 届いた順のメッセージです。1つ以上あります。
        case messages([EyeMessage])
        /// 接続が切れたか、長すぎるメッセージが届きました。この後は何も渡しません。
        case ended(GlassesInterruption)
    }

    private let connection: NWConnection
    private let chunk: Int
    private let onEvent: @Sendable (Event) -> Void
    private var framer: EyeMessageFramer

    /// - Parameters:
    ///   - framer: メッセージの長さの上限を決めます。
    ///   - chunk: 1回に読む量（バイト）の上限です。
    init(_ connection: NWConnection, framer: EyeMessageFramer, chunk: Int, onEvent: @escaping @Sendable (Event) -> Void) {
        self.connection = connection
        self.framer = framer
        self.chunk = chunk
        self.onEvent = onEvent
    }

    func start() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: chunk) { [self] data, _, isComplete, error in
            received(data ?? Data(), hasEnded: isComplete || error != nil, error: error)
        }
    }

    private func received(_ data: Data, hasEnded: Bool, error: NWError?) {
        let messages: [EyeMessage]
        do {
            messages = try framer.append(data)
        } catch {
            onEvent(.ended(.messageTooLong(kind: error.kind, length: error.length, limit: error.limit)))
            return
        }
        if !messages.isEmpty { onEvent(.messages(messages)) }
        if hasEnded { onEvent(.ended(.disconnected(error))) } else { start() }
    }
}
