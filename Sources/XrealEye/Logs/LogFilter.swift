import Foundation
import OSLog

/// 読んだログから、まだ書いていないものを選びます。
///
/// 1回の読み取りで、同じログが2回届くことがあります。出したばかりのログが、それより新しいものより遅れて読めるようになることもあります。そのため、少しさかのぼって読み直し、すでに読んだものを除きます。
struct LogFilter {
    /// 同じログかどうかを見分けるための値です。
    struct Entry: Hashable {
        let date: Date
        let thread: UInt64
        let subsystem: String
        let message: String
    }

    /// さかのぼる長さ（秒）です。書き足す間隔より長くして、読めなかったものを、次の回に読めるようにします。1秒に1,000件を超えるログを出しながら測ると、遅れは最長で0.25秒でした。
    static let overlap: TimeInterval = 15

    /// 次に読む範囲の始まりです。最初は、アプリの起動からのすべてを読みます。
    private(set) var start: Date?
    /// 読む範囲にあって、すでに読んだものです。
    private(set) var seen: Set<Entry> = []
    /// ログを読むために、システムとつないでいる接続の印です。
    private var readers: Set<Substring> = []

    /// 時刻の順に呼びます。
    mutating func accepts(_ entry: Entry) -> Bool {
        entry.date >= start ?? .distantPast && seen.insert(entry).inserted && !isAboutReading(entry)
    }

    /// 1回の読み取りを終えます。
    mutating func finish() {
        guard let newest = seen.map(\.date).max() else { return }
        let start = newest - Self.overlap
        seen = seen.filter { $0.date >= start }
        self.start = start
    }

    /// ログを読むたびに、システムが、接続の始まりと終わりに出すものかどうかです。
    private mutating func isAboutReading(_ entry: Entry) -> Bool {
        guard entry.subsystem == "com.apple.xpc" else { return false }
        let mark = entry.message.prefix { $0 != " " }
        if entry.message.contains("com.apple.OSLogService") {
            readers.insert(mark)
            return true
        }
        // 終わった接続の印は、別の接続でも使われます。
        return readers.remove(mark) != nil
    }
}

extension LogFilter.Entry {
    init(_ entry: OSLogEntryLog) {
        self.init(date: entry.date, thread: entry.threadIdentifier, subsystem: entry.subsystem, message: entry.composedMessage)
    }
}
