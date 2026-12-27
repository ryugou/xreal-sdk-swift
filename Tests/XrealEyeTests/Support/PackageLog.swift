import Foundation
import OSLog
import Testing
@testable import XrealEye

/// このパッケージが、システムのログに出した出来事です。
struct LoggedEvent: Equatable, Sendable {
    let level: OSLogEntryLog.Level
    let message: String

    init(_ level: OSLogEntryLog.Level, _ message: String) {
        self.level = level
        self.message = message
    }
}

/// 1つの分類の出来事を、作った後の分だけ読みます。並んで動く、ほかの試験のものも混ざります。
struct PackageLog: Sendable {
    private let category: String
    /// ログの時刻は、この機器の時計と数ミリ秒ずれるため、時刻ではなく、先に出した印で区切ります。
    private let mark: String

    init(_ category: String) {
        self.category = category
        mark = Self.leaveMark(in: category)
    }

    private static func leaveMark(in category: String) -> String {
        let mark = UUID().uuidString
        Logger(subsystem: "XrealEye", category: category).notice("\(mark, privacy: .public)")
        return mark
    }

    /// 出したばかりのログは、遅れて読めるようになることがあるため、`expected` がそろうまで、30秒の間は読み直します。
    func events(including expected: [LoggedEvent]) async throws -> [LoggedEvent] {
        let deadline = ContinuousClock.now + .seconds(30)
        var events = try await read()
        while !expected.allSatisfy(events.contains), ContinuousClock.now < deadline { events = try await read() }
        return events
    }

    /// `expected` がすべて出ることを確かめます。
    ///
    /// - Returns: 出たものを、順にすべて返します。
    @discardableResult
    func expect(_ expected: [LoggedEvent], sourceLocation: SourceLocation = #_sourceLocation) async throws -> [LoggedEvent] {
        let events = try await events(including: expected)
        for event in expected { #expect(events.contains(event), "\(event.message)", sourceLocation: sourceLocation) }
        return events
    }

    /// これまでに出た `event` の数です。いま出した印が読めるまで待つので、出したばかりのものも数えます。
    func count(of event: LoggedEvent) async throws -> Int {
        let last = LoggedEvent(.notice, Self.leaveMark(in: category))
        return try await events(including: [last]).filter { $0 == event }.count
    }

    private func read() async throws -> [LoggedEvent] {
        try await readLog("subsystem == 'XrealEye' AND category == %@", category) { [mark] entries in
            // 1回の読み取りで、同じログが2回届くことがあります。
            var seen: Set<String> = []
            let events = entries.filter {
                seen.insert("\($0.date.timeIntervalSinceReferenceDate) \($0.threadIdentifier) \($0.composedMessage)").inserted
            }
            return events.drop { $0.composedMessage != mark }.dropFirst().map { LoggedEvent($0.level, $0.composedMessage) }
        }
    }
}

/// システムのログのうち、条件に合うものを読みます。1秒ほどかかるため、試験が動くスレッドの外で読みます。
func readLog<Value: Sendable>(
    _ format: String, _ argument: String, convert: @escaping @Sendable ([OSLogEntryLog]) -> Value
) async throws -> Value {
    try await withCheckedThrowingContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
            continuation.resume(with: Result {
                let entries = try OSLogStore(scope: .currentProcessIdentifier).getEntries(matching: NSPredicate(format: format, argument))
                return convert(entries.compactMap { $0 as? OSLogEntryLog })
            })
        }
    }
}
