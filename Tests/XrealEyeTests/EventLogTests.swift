import Foundation
import Network
import Testing
@testable import XrealEye

/// 出来事を決まった形で出すことを、システムのログを読み直して確かめます。
struct EventLogTests {
    private enum Failure: Error { case refused(status: Int), disconnected(NWError) }

    private let component = "EventLogTests-\(UUID().uuidString)"

    @Test func 値とできなかった理由を決まった形で出す() async throws {
        let (reader, log) = (PackageLog(component), EventLog(component))
        log.notice("screen closed")
        log.connecting(over: .ncm, afterFailures: 2)
        log.changed(to: EyeStreamPhase.awaitingVideo, failing: "receive video")
        log.changed(to: EyeStreamPhase.interrupted(.startRejected(status: 77)), failing: "receive video")
        log.notice("received", ["event": GlassesEvent.button(.x, isPressed: true)])
        log.failed(to: "request \(EyeCommand.setDimming(.dark))", Failure.refused(status: 79))
        log.failed(to: "connect", Failure.disconnected(.posix(.ECONNRESET)))
        // 誤りの型が決まっていてもいなくても、ファイルの場所は出しません。
        let missing = FileManager.default.temporaryDirectory.appending(path: component)
        do { try FileManager.default.removeItem(at: missing) } catch { log.failed(to: "remove file", error) }
        log.failed(to: "write file", CocoaError(.fileWriteOutOfSpace, userInfo: [NSFilePathErrorKey: missing.path]))
        let expected = [
            LoggedEvent(.notice, "screen closed"),
            LoggedEvent(.notice, "connecting link=ncm failures=2"),
            LoggedEvent(.notice, "phase changed phase=awaitingVideo"),
            LoggedEvent(.error, "failed to receive video: startRejected(status: 77)"),
            LoggedEvent(.notice, "received event=\"button(GlassesButton.x, isPressed: true)\""),
            LoggedEvent(.error, "failed to request setDimming(GlassesDimming.dark): refused(status: 79)"),
            LoggedEvent(.error, "failed to connect: disconnected(POSIXErrorCode(rawValue: 54): Connection reset by peer)"),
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
