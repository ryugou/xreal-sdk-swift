import Foundation
import Network
import Testing
@testable import XrealEye

/// 接続から届くバイト列を、メッセージに区切って渡すことを確かめます。
struct EyeMessageReaderTests {
    private static let long = EyeMessage(kind: 0x2785, payload: Data([1, 2, 3]))
    private static let short = EyeMessage(kind: 0x2836, payload: Data())

    @Test func 分かれて届いたメッセージはそろってから渡す() async throws {
        let line = try await Line(chunk: 4)
        line.send(Self.long.encoded + Self.short.encoded)
        try #require(await waitUntil { line.events.value.count >= 2 })
        #expect(line.events.value == [.messages([Self.long]), .messages([Self.short])])
    }

    @Test func 連なって届いたメッセージは順にまとめて渡す() async throws {
        let line = try await Line()
        line.send(Self.long.encoded + Self.short.encoded)
        try #require(await waitUntil { !line.events.value.isEmpty })
        #expect(line.events.value == [.messages([Self.long, Self.short])])
    }

    @Test func 相手が閉じると残りを渡してから終わりを知らせる() async throws {
        let line = try await Line()
        line.send(Self.long.encoded, isLast: true)
        try #require(await waitUntil { line.events.value.count >= 2 })
        #expect(line.events.value == [.messages([Self.long]), .ended(.disconnected(nil))])
    }

    @Test func 最後のメッセージと終わりが一緒に届いてもメッセージを渡す() async throws {
        let line = try await Line(startsReading: false)
        line.send(Self.long.encoded, isLast: true)
        try await line.readAfterArrival()
        try #require(await waitUntil { line.events.value.count >= 2 })
        #expect(line.events.value == [.messages([Self.long]), .ended(.disconnected(nil))])
    }

    @Test func 長すぎるメッセージが届くと終わりその後は何も渡さない() async throws {
        let line = try await Line(limit: 8)
        line.send(EyeMessage(kind: 0x2785, payload: Data(count: 9)).encoded)
        try #require(await waitUntil { !line.events.value.isEmpty })
        line.send(Self.long.encoded)
        try await Task.sleep(for: .milliseconds(100))
        #expect(line.events.value == [.ended(.messageTooLong(kind: 0x2785, length: 9, limit: 8))])
    }

    @Test func 接続を閉じると手放される() async throws {
        let line = try await Line()
        try #require(await waitUntil { line.isReading })
        line.close()
        #expect(await waitUntil { !line.isReading })
    }
}

/// この機器の中でつないだ2つの接続です。片方から送り、もう片方で読んだ結果を記録します。
private final class Line: Sendable {
    /// 読む処理は、使う側が持たなくても続くことを確かめるため、弱く持ちます。
    private struct Reading: Sendable {
        let connection: NWConnection
        weak var reader: EyeMessageReader?
    }

    let events = LockedBox<[EyeMessageReader.Event]>([])
    private let reading = LockedBox<Reading?>(nil)
    /// 読み始めるのを待っている、読む処理です。
    private let waiting = LockedBox<EyeMessageReader?>(nil)
    private let queue = DispatchQueue(label: "test.line")
    private let listener: LoopbackListener
    private let sender: NWConnection

    /// - Parameter startsReading: `false` にすると、``readAfterArrival()`` を呼ぶまで読みません。
    init(limit: Int = 1024, chunk: Int = 4096, startsReading: Bool = true) async throws {
        listener = LoopbackListener(queue: queue) { [queue, events, reading, waiting] connection in
            connection.start(queue: queue)
            let reader = EyeMessageReader(connection, framer: EyeMessageFramer(maxPayload: limit), chunk: chunk) { event in
                events.mutate { $0.append(event) }
            }
            reading.mutate { $0 = Reading(connection: connection, reader: reader) }
            if startsReading { reader.start() } else { waiting.mutate { $0 = reader } }
        }
        try await listener.open()
        let port = queue.sync { [listener] in listener.port }
        sender = NWConnection(host: .ipv4(.loopback), port: try #require(.init(rawValue: port)), using: .tcp)
        sender.start(queue: queue)
    }

    deinit {
        close()
        sender.cancel()
    }

    var isReading: Bool { reading.value?.reader != nil }

    /// - Parameter isLast: 送った後に、接続の送る側を閉じるかどうかです。
    func send(_ data: Data, isLast: Bool = false) {
        sender.send(content: data, contentContext: isLast ? .finalMessage : .defaultMessage, completion: .idempotent)
    }

    /// 送ったものが届くのを待ってから、読み始めます。
    func readAfterArrival() async throws {
        let reader = try #require(await waitUntil { waiting.value != nil } ? waiting.value : nil)
        try await Task.sleep(for: .milliseconds(100))
        queue.async { reader.start() }
        waiting.mutate { $0 = nil }
    }

    /// 読む側の接続を閉じます。
    func close() { reading.value?.connection.cancel() }
}
