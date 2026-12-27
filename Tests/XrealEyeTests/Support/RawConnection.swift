import Foundation
import Network
import Testing
@testable import XrealEye

/// 公開の型を通さずに、模擬のメガネの1つのポートとつながる接続です。
final class RawConnection: Sendable {
    /// 届いたメッセージの数です。
    let count = LockedBox(0)
    let hasEnded = LockedBox(false)
    private let connection: NWConnection

    init(port: UInt16) throws {
        connection = NWConnection(host: .ipv4(.loopback), port: try #require(.init(rawValue: port)), using: .tcp)
        connection.start(queue: DispatchQueue(label: "test.raw-connection"))
        EyeMessageReader(connection, framer: .control(), chunk: 4096) { [count, hasEnded] event in
            switch event {
            case .messages(let messages): count.mutate { $0 += messages.count }
            case .ended: hasEnded.mutate { $0 = true }
            }
        }.start()
    }

    deinit { close() }

    func send(_ message: EyeMessage) {
        connection.send(content: message.encoded, completion: .idempotent)
    }

    func close() { connection.cancel() }
}
