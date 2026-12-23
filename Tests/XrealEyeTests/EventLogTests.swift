import Foundation
import Network
import Testing
@testable import XrealEye

/// できなかったことを決まった形で出すことを、システムのログを読み直して確かめます。
struct EventLogTests {
    private enum Failure: Error { case refused(status: Int) }

    private let component = "EventLogTests-\(UUID().uuidString)"

    @Test func できなかった理由を決まった形で出す() async throws {
        let (reader, log) = (PackageLog(component), EventLog(component))
        log.failed(to: "start video", Failure.refused(status: 79))
        log.failed(to: "receive video", EyeInterruption.disconnected(.video, .posix(.ECONNRESET)))
        // 誤りの型が決まっていてもいなくても、ファイルの場所は出しません。
        let missing = FileManager.default.temporaryDirectory.appending(path: component)
        do { try FileManager.default.removeItem(at: missing) } catch { log.failed(to: "remove file", error) }
        log.failed(to: "write file", CocoaError(.fileWriteOutOfSpace, userInfo: [NSFilePathErrorKey: missing.path]))
        let expected = [
            LoggedEvent(.error, "failed to start video: refused(status: 79)"),
            LoggedEvent(.error, "failed to receive video: disconnected(EyeChannel.video, Optional(POSIXErrorCode(rawValue: 54): Connection reset by peer))"),
            LoggedEvent(.error, "failed to remove file: NSCocoaErrorDomain 4"),
            LoggedEvent(.error, "failed to write file: NSCocoaErrorDomain 640"),
        ]
        #expect(try await reader.events(including: expected) == expected)
    }

    @Test func 続けて失敗する間は最初の1回だけ出す() async throws {
        let reader = PackageLog(component)
        var failures = FailureLog(component, "draw")
        // 3回目だけ、うまくいきます。
        let results = (1...5).map { turn in
            failures.attempt { () throws -> Int in
                guard turn == 3 else { throw Failure.refused(status: turn) }
                return turn
            }
        }
        #expect(results == [nil, nil, 3, nil, nil])
        let expected = [1, 4].map { LoggedEvent(.error, "failed to draw: refused(status: \($0))") }
        #expect(try await reader.events(including: expected) == expected)
    }
}
