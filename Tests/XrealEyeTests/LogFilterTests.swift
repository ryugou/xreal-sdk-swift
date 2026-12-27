import Foundation
import OSLog
import Testing
@testable import XrealEye

struct LogFilterTests {
    private let base = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func entry(_ seconds: TimeInterval, _ message: String, thread: UInt64 = 1, subsystem: String = "dev.example") -> LogFilter.Entry {
        LogFilter.Entry(date: base + seconds, thread: thread, subsystem: subsystem, message: message)
    }

    @Test func 二回届いたものと読み直したものは除き遅れて届いたものは選ぶ() {
        var filter = LogFilter()
        #expect(filter.start == nil)
        let first = [entry(0, "a"), entry(0, "a"), entry(0, "b"), entry(0, "a", thread: 2), entry(30, "a"), entry(31, "a")]
        #expect(first.map { filter.accepts($0) } == [true, false, true, true, true, true])
        filter.finish()
        #expect(filter.start == base + 16)
        // 読む範囲より前のものは、覚えておきません。
        #expect(filter.seen == [entry(30, "a"), entry(31, "a")])
        let second = [entry(0, "a"), entry(15.9, "c"), entry(16, "c"), entry(30, "a"), entry(30.9, "b"), entry(31, "a"), entry(40, "a")]
        #expect(second.map { filter.accepts($0) } == [false, false, true, false, true, false, true])
        filter.finish()
        #expect(filter.start == base + 25)
        // 新しいものがなければ、範囲は変わりません。
        #expect([entry(40, "a")].filter { filter.accepts($0) }.isEmpty)
        filter.finish()
        #expect(filter.start == base + 25)
    }

    @Test func 何も読めなければ次も最初から読む() {
        var filter = LogFilter()
        filter.finish()
        #expect(filter.start == nil)
    }

    @Test func ログを読むための接続の始まりと終わりを除く() {
        var filter = LogFilter()
        let messages = [
            ("[0x1] activating connection: name=com.apple.OSLogService", false),
            ("[0x2] activating connection: name=com.apple.OSLogService", false),
            ("[0x3] activating connection: name=com.example", true),
            ("[0x3] invalidated", true),
            ("[0x1] invalidated", false),
            ("[0x2] invalidated", false),
            // 終わった後に、同じ印が使われた、別の接続です。
            ("[0x1] activating connection: name=com.example", true),
            ("[0x1] invalidated by the peer", true),
        ]
        for (index, (message, isNeeded)) in messages.enumerated() {
            let isAccepted = filter.accepts(entry(Double(index), message, subsystem: "com.apple.xpc"))
            #expect(isAccepted == isNeeded, "\(message)")
        }
        #expect([entry(100, "[0x1] com.apple.OSLogService")].filter { filter.accepts($0) }.count == 1)
    }

    @Test func ログから見分けるための値を取り出す() async throws {
        let category = UUID().uuidString
        var thread: UInt64 = 0
        // 途中でスレッドが変わらないように、続けて呼びます。
        Logger(subsystem: "dev.example", category: category).notice("本文")
        pthread_threadid_np(nil, &thread)
        var entries: [LogFilter.Entry] = []
        for _ in 1...5 where entries.isEmpty {
            entries = try await readLog("category == %@", category) { $0.map(LogFilter.Entry.init) }
        }
        let entry = try #require(entries.first)
        #expect(entry == LogFilter.Entry(date: entry.date, thread: thread, subsystem: "dev.example", message: "本文"))
    }
}
