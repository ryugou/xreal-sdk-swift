import Foundation
import OSLog
import System

/// 起動ごとに作る、ログのファイルの1つです。作った後は、1つのキューの中だけで使います。
final class LogFile: @unchecked Sendable {
    /// 名前に使う時刻です。時差も入れて、別の時間帯の場所で作ったものとも、始めた順に並べられるようにします。
    private static let nameStyle = Date.ISO8601FormatStyle(timeZone: .current)
        .year().month().day().dateTimeSeparator(.space).time(includingFractionalSeconds: true).timeSeparator(.omitted)
        .timeZone(separator: .omitted)
    private static let timeStyle = Date.ISO8601FormatStyle(
        timeZoneSeparator: .colon, includingFractionalSeconds: true, timeZone: .current)

    let url: URL
    let handle: FileHandle
    private var filter = LogFilter()

    /// 新しいファイルを作り、先頭に、アプリの版と、機器の型番と、OSの版を書きます。
    convenience init(in folder: URL) throws(CocoaError) {
        try self.init(creating: folder.appending(path: "log \(Date().formatted(Self.nameStyle)).log"))
    }

    /// - Parameters:
    ///   - url: 作るファイルの場所です。同じ名前のものがあれば、リンクも含めて、触れずに投げます。
    ///   - create: `url` に新しいファイルを作り、書き込めるように開く処理です。
    init(creating url: URL, with create: (URL) throws -> FileHandle = LogFile.create) throws(CocoaError) {
        self.url = url
        do {
            let header = try Self.header
            let handle = try create(url)
            self.handle = handle
            try CocoaError.perform { try handle.write(contentsOf: Data(header.utf8)) } undo: {
                try FileManager.default.removeFileIfPresent(at: url)
            }
        } catch {
            throw CocoaError(wrapping: error)
        }
    }

    /// 新しいファイルを、作ると同時に開きます。作ってから開き直すと、その間に差し替えられた、別のファイルに書くことがあります。
    static func create(_ url: URL) throws -> FileHandle {
        do {
            let file = try FileDescriptor.open(
                FilePath(url.path(percentEncoded: false)), .writeOnly, options: [.create, .exclusiveCreate, .closeOnExec],
                permissions: [.ownerReadWrite, .groupRead, .otherRead])
            return FileHandle(fileDescriptor: file.rawValue, closeOnDealloc: true)
        } catch Errno.fileExists {
            throw CocoaError(.fileWriteFileExists)
        } catch Errno.noSpace {
            throw CocoaError(.fileWriteOutOfSpace)
        } catch Errno.permissionDenied {
            throw CocoaError(.fileWriteNoPermission)
        }
    }

    /// 名前から読んだ、始めた時刻です。`init(in:)` で作るファイルの形でなければ `nil` です。
    static func startDate(of url: URL) -> Date? {
        let form = /log (\d{4}-\d{2}-\d{2} \d{6}\.\d{3}(?:Z|[+-]\d{4}))\.log/
        return url.lastPathComponent.wholeMatch(of: form).flatMap { try? nameStyle.parse(String($0.1)) }
    }

    /// まだ書いていないログを書き足します。読めないか書けなければ投げ、次に呼ばれたときに、同じところから書きます。
    func append() throws(CocoaError) {
        do {
            var filter = filter
            let recent = filter.start.map { NSPredicate(format: "date >= %@", $0 as NSDate) }
            let text = try OSLogStore(scope: .currentProcessIdentifier).getEntries(matching: recent)
                .compactMap { $0 as? OSLogEntryLog }
                .filter { filter.accepts(LogFilter.Entry($0)) }
                .map(Self.line).joined()
            let end = try handle.offset()
            // 空き容量が足りないときは、途中まで書けていることがあります。
            try CocoaError.perform { try handle.write(contentsOf: Data(text.utf8)) } undo: { try handle.truncate(atOffset: end) }
            filter.finish()
            self.filter = filter
        } catch {
            throw CocoaError(wrapping: error)
        }
    }

    /// `<時刻> <出した所> <段階>: <本文>` の形にします。続きの行は、字下げして、次のログと見分けられるようにします。
    private static func line(_ entry: OSLogEntryLog) -> String {
        let source = entry.subsystem.isEmpty ? entry.sender : [entry.subsystem, entry.category].filter { !$0.isEmpty }.joined(separator: ":")
        let message = entry.composedMessage.split(whereSeparator: \.isNewline).joined(separator: "\n    ")
        return "\(entry.date.formatted(timeStyle)) \(source) \(name(of: entry.level)): \(message)\n"
    }

    private static func name(of level: OSLogEntryLog.Level) -> String {
        switch level {
        case .debug: "DEBUG"
        case .info: "INFO"
        case .notice: "NOTICE"
        case .error: "ERROR"
        case .fault: "FAULT"
        default: "-"
        }
    }

    private static var header: String {
        get throws(Errno) {
            var system = utsname()
            guard uname(&system) == 0 else { throw Errno(rawValue: errno) }
            let model = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let app = ["CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion"].map {
                Bundle.main.object(forInfoDictionaryKey: $0) as? String ?? "-"
            }
            return """
                アプリ：\(app[0]) \(app[1])（\(app[2])）
                機器：\(model)、\(ProcessInfo.processInfo.operatingSystemVersionString)

                """
        }
    }
}
