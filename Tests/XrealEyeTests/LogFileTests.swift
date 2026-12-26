import Foundation
import Testing
@testable import XrealEye

/// ログのファイルを、ほかのファイルに触れずに作ることを確かめます。
final class LogFileTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "LogFileTests-\(UUID().uuidString)")

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    /// 作れなかった理由です。
    private func failure(creating url: URL, with create: (URL) throws -> FileHandle = LogFile.create) -> CocoaError.Code? {
        do {
            _ = try LogFile(creating: url, with: create)
            return nil
        } catch {
            return error.code
        }
    }

    @Test func 新しいファイルだけに書く() throws {
        let url = folder.appending(path: "log 1.log")
        #expect(failure(creating: url) == nil)
        #expect(try String(contentsOf: url, encoding: .utf8).hasPrefix("アプリ："))
        let existing = folder.appending(path: "log 2.log")
        try Data("既存".utf8).write(to: existing)
        #expect(failure(creating: existing) == .fileWriteFileExists)
        #expect(try Data(contentsOf: existing) == Data("既存".utf8))
    }

    /// 同じ名前のリンクを先に置かれても、リンクの先に書きません。
    @Test(arguments: [true, false]) func リンクの先には書かない(targetExists: Bool) throws {
        let (target, link) = (folder.appending(path: "target"), folder.appending(path: "log.log"))
        if targetExists { try Data("既存".utf8).write(to: target) }
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        #expect(failure(creating: link) == .fileWriteFileExists)
        #expect(FileManager.default.fileExists(atPath: target.path) == targetExists)
        if targetExists { #expect(try Data(contentsOf: target) == Data("既存".utf8)) }
    }

    @Test func 作れない理由を返す() throws {
        #expect(failure(creating: folder.appending(path: "none/log.log")) == .fileWriteUnknown)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        #expect(failure(creating: folder.appending(path: "log.log")) == .fileWriteNoPermission)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
    }

    @Test func 先頭を書けなければ作りかけのファイルを消して理由を投げる() {
        let url = folder.appending(path: "log.log")
        // 読み取りのために開いたファイルには、書けません。
        let reason = failure(creating: url) { url in
            try Data().write(to: url)
            return try FileHandle(forReadingFrom: url)
        }
        #expect(reason == .fileWriteUnknown)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test(arguments: [
        ("log 2026-12-25 102109.214+0900.log", 1_798_161_669.214), ("log 2026-12-25 012109.214Z.log", 1_798_161_669.214),
        ("log.log", nil), ("log 2026-12-25 102109.214.log", nil), ("log 2026-13-25 102109.214Z.log", nil),
    ])
    func 作った名前からだけ始めた時刻を読む(name: String, expected: TimeInterval?) throws {
        let date = LogFile.startDate(of: folder.appending(path: name))
        if let expected {
            #expect(abs(try #require(date).timeIntervalSince1970 - expected) < 0.001)
        } else {
            #expect(date == nil)
        }
    }
}
