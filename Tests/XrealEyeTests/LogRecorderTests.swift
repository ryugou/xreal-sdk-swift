import Foundation
import OSLog
import Testing
#if os(iOS)
import UIKit
#endif
@testable import XrealEye

/// システムのログを読み直して、ファイルに残すことを確かめます。
///
/// ログはプロセスに1つで、並んで動くほかの試験のものも混ざります。自分で出したものは、印で見分けます。
@Suite(.serialized)
final class LogRecorderTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "LogRecorderTests-\(UUID().uuidString)")
    private let mark = UUID().uuidString
    private let log = Logger(subsystem: "dev.example", category: "save")
    private let notifications = NotificationCenter()

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    /// アプリで使う低い優先度では、ほかの処理が混み合うと、何分も待つことがあります。
    private func recorder(
        interval: TimeInterval = 600,
        makeFile: @escaping LogRecorder.MakeFile = { (folder) throws(CocoaError) in try LogFile(in: folder) }
    ) -> LogRecorder {
        LogRecorder(
            folder: folder, interval: interval, notifications: notifications, qos: .userInitiated, makeFile: makeFile)
    }

    /// 印の付いた行の、時刻と印を除いた部分です。
    private func written(to file: URL?) -> [String] {
        guard let file, let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return text.components(separatedBy: "\n").filter { $0.contains(mark) }.map { line in
            line.split(separator: " ", maxSplits: 1)[1].replacingOccurrences(of: " \(mark)", with: "")
        }
    }

    /// 印の付いた行が `count` 個になるまで書き足します。
    private func save(_ recorder: LogRecorder, until count: Int) async throws {
        for _ in 1...5 where written(to: try recorder.files.first).count < count { try await recorder.save() }
    }

    /// 出したばかりのログは、遅れて読めるようになることがあります。一度だけ書く前に待ちます。
    private func waitUntilReadable() async throws {
        try await Task.sleep(for: .milliseconds(500))
    }

    @Test func 始める前に出したものから順に一度ずつ書く() async throws {
        let start = Date()
        log.notice("\(self.mark, privacy: .public) 1")
        let end = Date()
        let recorder = recorder()
        try recorder.start()
        let file = try #require(recorder.files.first)
        #expect(written(to: file).isEmpty)
        log.info("\(self.mark, privacy: .public) 2")
        try await save(recorder, until: 2)
        #expect(written(to: file) == ["dev.example:save NOTICE: 1", "dev.example:save INFO: 2"])
        log.error("\(self.mark, privacy: .public) 3")
        try await save(recorder, until: 3)
        try await recorder.save()
        log.fault("\(self.mark, privacy: .public) 4")
        try await waitUntilReadable()
        try await recorder.stop()
        let all = [
            "dev.example:save NOTICE: 1", "dev.example:save INFO: 2", "dev.example:save ERROR: 3", "dev.example:save FAULT: 4",
        ]
        #expect(written(to: file) == all)
        log.notice("\(self.mark, privacy: .public) 5")
        try await recorder.save()
        #expect(written(to: file) == all)
        #expect(try recorder.files == [file])
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.hasPrefix("アプリ："))
        // ログを読むたびにシステムが出すものは、書きません。
        #expect(!text.contains("com.apple.OSLogService"))
        let line = try #require(text.components(separatedBy: "\n").first { $0.contains(mark) })
        let time = try Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(String(line.prefix(29)))
        // ログの時刻は、この機器の時計と、数ミリ秒ずれることがあります。
        #expect(time > start - 0.1 && time < end + 0.1)
        #expect(line.dropFirst(23).first == (TimeZone.current.secondsFromGMT() < 0 ? "-" : "+"))
    }

    @Test func 先頭にアプリの版と機器とOSの版を書く() async throws {
        let recorder = recorder()
        try recorder.start()
        try await recorder.stop()
        let lines = try String(contentsOf: try #require(recorder.files.first), encoding: .utf8).components(separatedBy: "\n")
        let app = ["CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion"].map {
            Bundle.main.infoDictionary?[$0] as? String ?? "-"
        }
        #expect(lines[0] == "アプリ：\(app[0]) \(app[1])（\(app[2])）")
        #if arch(arm64)
        let model = "arm64"
        #else
        let model = "x86_64"
        #endif
        #expect(lines[1] == "機器：\(model)、\(ProcessInfo.processInfo.operatingSystemVersionString)")
    }

    @Test func 同じ時刻に作ったファイルを上書きしない() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let made = (1...200).filter { _ in (try? LogFile(in: folder)) != nil }
        #expect(!made.isEmpty)
        #expect(try recorder().files.count == made.count)
    }

    @Test func 書いている間に出たものも漏れなく一度ずつ書く() async throws {
        let recorder = recorder()
        try recorder.start()
        let logging = Task.detached { [log, mark] in
            for number in 1...400 {
                log.notice("\(mark, privacy: .public) \(number)")
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        for _ in 1...3 { try await recorder.save() }
        try await logging.value
        try await save(recorder, until: 400)
        try await recorder.stop()
        // 書き足した境目では、前後が入れ替わることがあります。
        #expect(written(to: try recorder.files.first).sorted() == (1...400).map { "dev.example:save NOTICE: \($0)" }.sorted())
    }

    @Test func 分類のないものは出した所の名前で書き続きの行は字下げする() async throws {
        Logger(subsystem: "dev.example", category: "").notice("\(self.mark, privacy: .public) 1\n2\r\n\n3")
        NSLog("NSLogで出したもの")
        try await waitUntilReadable()
        let recorder = recorder()
        try recorder.start()
        try await recorder.stop()
        let text = try String(contentsOf: try #require(recorder.files.first), encoding: .utf8)
        #expect(text.contains(" dev.example NOTICE: \(mark) 1\n    2\n    3\n2"))
        #expect(text.contains(" Foundation NOTICE: "))
    }

    @Test func 手放しても間隔ごとに書き足し止めると解放する() async throws {
        weak var recorder: LogRecorder?
        do {
            let new = self.recorder(interval: 1)
            try new.start()
            recorder = new
        }
        let file = try #require(try recorder?.files.first)
        for count in 1...2 {
            log.notice("\(self.mark, privacy: .public)")
            #expect(await waitUntil { written(to: file).count == count })
        }
        try await recorder?.stop()
        #expect(await waitUntil { recorder == nil })
    }

    @Test func 続けて始めても同じファイルに書き終えて始めると新しいファイルに最初から書く() async throws {
        log.notice("\(self.mark, privacy: .public) 1")
        let recorder = recorder()
        #expect(try recorder.files.isEmpty)
        try recorder.start()
        try recorder.start()
        #expect(try recorder.files.count == 1)
        try await waitUntilReadable()
        try await recorder.stop()
        log.notice("\(self.mark, privacy: .public) 2")
        try await waitUntilReadable()
        try recorder.start()
        #expect(try recorder.files.count == 2)
        try await recorder.stop()
        try await recorder.stop()
        #expect(try recorder.files.map { written(to: $0) } == [
            ["dev.example:save NOTICE: 1", "dev.example:save NOTICE: 2"], ["dev.example:save NOTICE: 1"],
        ])
    }

    @Test func 書いている途中で止めて始め直しても一度ずつ書き間隔ごとの書き足しを続ける() async throws {
        log.notice("\(self.mark, privacy: .public) 1")
        try await waitUntilReadable()
        let recorder = recorder(interval: 1)
        try recorder.start()
        async let writing: Void = recorder.save()
        try await Task.sleep(for: .milliseconds(50))
        async let stopping: Void = recorder.stop()
        // 書き終わるのを待たずに始めます。止め始めるまでは、始めても何も起こりません。
        #expect(await waitUntil { (try? recorder.start()) != nil && (try? recorder.files.count) == 2 })
        try await writing
        try await stopping
        try await recorder.save()
        #expect(try recorder.files.map { written(to: $0) } == [["dev.example:save NOTICE: 1"], ["dev.example:save NOTICE: 1"]])
        log.notice("\(self.mark, privacy: .public) 2")
        let file = try recorder.files.first
        #expect(await waitUntil { written(to: file).count == 2 })
        try await recorder.stop()
    }

    @Test func いくつものスレッドから同時に始めても作るファイルは1つ() async throws {
        let recorder = recorder()
        let failures = LockedBox(0)
        await repeatConcurrently(8) { _ in
            do { try recorder.start() } catch { failures.mutate { $0 += 1 } }
        }
        try await recorder.stop()
        #expect(failures.value == 0)
        #expect(try recorder.files.count == 1)
    }

    /// 前に作った形のファイルを、新しい順に置きます。時差が違うため、名前の順と、始めた順が違います。
    private func makeOldFiles() throws -> [String] {
        let names = [
            "log 2020-01-01 200000.000-0800.log", "log 2020-01-02 000000.000Z.log",
            "log 2020-01-02 000000.000+0900.log", "log 2020-01-01 000000.000+0900.log",
        ]
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in names { try Data().write(to: folder.appending(path: name)) }
        return names
    }

    @Test(arguments: [3, 1]) func 決めた数だけ残して古いものから消しほかのファイルには触れない(limit: Int) async throws {
        let old = try makeOldFiles()
        let others = ["log.log", "log 2020-01-01 000000.000Z.log.txt", "old log 2020-01-01 000000.000Z.log", "log 2020-01-01 000000.000.log"]
        for name in others { try Data().write(to: folder.appending(path: name)) }
        let recorder = recorder()
        #expect(try recorder.files.map(\.lastPathComponent) == old)
        try recorder.start(fileLimit: limit)
        try await recorder.stop()
        let kept = Array(old.prefix(limit - 1))
        #expect(try recorder.files.dropFirst().map(\.lastPathComponent) == kept)
        let all = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(all.count == others.count + kept.count + 1)
        #expect(Set(all).isSuperset(of: others))
    }

    @Test func 場所を省くとアプリのキャッシュのフォルダに残す() {
        #expect(LogRecorder().folder == URL.cachesDirectory.appending(path: "XrealEyeLogs/"))
    }

    @Test(arguments: ["https://example.com/logs", "logs"]) func ファイルの場所でないURLは断る(address: String) throws {
        let url = try #require(URL(string: address))
        #expect(throws: LogRecorderError.invalidFolder(url)) { try LogRecorder(folder: url) }
    }

    @Test(arguments: [0, -1]) func 残す数が正しくなければ断りファイルに触れない(limit: Int) throws {
        let old = try makeOldFiles()
        let recorder = recorder()
        #expect(throws: LogRecorderError.invalidFileLimit(limit)) { try recorder.start(fileLimit: limit) }
        #expect(try recorder.files.map(\.lastPathComponent) == old)
    }

    /// 始められなかった理由です。
    private func startFailure(_ recorder: LogRecorder, fileLimit: Int = 10) -> CocoaError? {
        do {
            try recorder.start(fileLimit: fileLimit)
        } catch {
            if case .cannotStart(let reason) = error { return reason }
        }
        return nil
    }

    @Test func フォルダを作れなければ理由を投げ直した後に始められる() async throws {
        try Data().write(to: folder)
        let recorder = recorder()
        #expect(startFailure(recorder)?.code == .fileWriteFileExists)
        #expect(throws: CocoaError.self) { try recorder.files }
        try FileManager.default.removeItem(at: folder)
        try recorder.start()
        try await recorder.stop()
        #expect(try recorder.files.count == 1)
    }

    @Test func 新しいファイルを作れなければ古いファイルを消さずに理由を投げる() throws {
        let old = try makeOldFiles()
        let recorder = recorder(makeFile: { _ throws(CocoaError) in throw CocoaError(.fileWriteOutOfSpace) })
        #expect(startFailure(recorder, fileLimit: 1)?.code == .fileWriteOutOfSpace)
        #expect(try recorder.files.map(\.lastPathComponent) == old)
    }

    @Test func 古いファイルを消せなければ始めずに理由を投げる() async throws {
        let old = try makeOldFiles()
        let recorder = recorder()
        func lock(_ isLocked: Bool) throws {
            try FileManager.default.setAttributes([.immutable: isLocked], ofItemAtPath: folder.appending(path: old[1]).path)
        }
        try lock(true)
        defer { try? lock(false) }
        #expect(startFailure(recorder, fileLimit: 2)?.code == .fileWriteNoPermission)
        // 古いものから消すため、残るのは新しい方です。作りかけのファイルも残しません。
        #expect(try recorder.files.map(\.lastPathComponent) == Array(old.prefix(2)))
        try lock(false)
        try recorder.start(fileLimit: 2)
        try await recorder.stop()
        #expect(try recorder.files.dropFirst().map(\.lastPathComponent) == [old[0]])
    }

    @Test func 新しいファイルも消せなければその理由も合わせて投げる() throws {
        let old = try makeOldFiles()
        // 新しいファイルを作った後で、どのファイルも消せなくします。
        let recorder = recorder(makeFile: { (folder) throws(CocoaError) in
            let file = try LogFile(in: folder)
            #expect(chmod(folder.path, 0o555) == 0)
            return file
        })
        let reason = try #require(startFailure(recorder, fileLimit: 1))
        #expect(chmod(folder.path, 0o755) == 0)
        let reasons = [reason] + reason.underlyingErrors.compactMap { $0 as? CocoaError }
        #expect(reasons.map(\.code) == [.fileWriteNoPermission, .fileWriteNoPermission])
        let files = [old[3], try #require(recorder.files.first).lastPathComponent]
        #expect(reasons.map { $0.filePath.map { URL(filePath: $0).lastPathComponent } } == files)
    }

    /// 書けなかった理由です。
    private func failure(of writing: () async throws(CocoaError) -> Void) async -> CocoaError? {
        do {
            try await writing()
            return nil
        } catch {
            return error
        }
    }

    @Test func 書けなければ理由を投げ定期の書き足しではログに出す() async throws {
        let events = PackageLog("LogRecorder")
        let recorder = recorder(interval: 1)
        try recorder.start()
        // 一度書いておくと、次からは続きだけを読むので、すぐに終わります。
        try await recorder.save()
        // 読むだけの形で開き直したものに差し替え、書けなくします。
        let reading = try FileHandle(forReadingFrom: try #require(recorder.files.first))
        #expect(dup2(reading.fileDescriptor, try #require(recorder.file).handle.fileDescriptor) >= 0)
        var reason: CocoaError?
        for _ in 1...5 where reason == nil {
            // 書き足すものがなければ、書けないことに気づきません。
            log.notice("\(self.mark, privacy: .public)")
            reason = await failure(of: recorder.save)
        }
        #expect(reason?.code == .fileWriteUnknown)
        // 途中まで書いた分を消すこともできなければ、その理由も入ります。
        #expect(reason?.underlyingErrors.map { ($0 as NSError).domain } == [NSPOSIXErrorDomain, NSCocoaErrorDomain])
        try await events.expect([LoggedEvent(.error, "failed to write log: NSCocoaErrorDomain 512")])
        // 止めた後は、書き足す機会がありません。
        #expect(await failure(of: recorder.stop)?.code == .fileWriteUnknown)
        // 書けなくても、終わっています。
        #expect(await failure(of: recorder.save) == nil)
    }

    #if os(iOS)
    @Test func アプリが背面に移るときと終わるときに書き足す() async throws {
        let recorder = recorder()
        try recorder.start()
        let file = try recorder.files.first
        log.notice("\(self.mark, privacy: .public) 1")
        try await waitUntilReadable()
        notifications.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        #expect(await waitUntil { written(to: file).count == 1 })
        log.notice("\(self.mark, privacy: .public) 2")
        try await waitUntilReadable()
        // 知らせから戻ると、アプリは終わります。
        notifications.post(name: UIApplication.willTerminateNotification, object: nil)
        #expect(written(to: file).count == 2)
        try await recorder.stop()
    }
    #endif
}
