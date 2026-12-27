import Foundation
import Testing
@testable import XrealEye

/// 受信したコマを、録画に渡すことを確かめます。
///
/// 録画を同時に行いすぎないよう、``EyeRecorderTests`` の試験と、1つずつ順に動かします。
extension EyeRecorderTests {
    @Test func 受信している間に録画をいくつ始めてもすべてに渡す() async throws {
        let files = (0..<8).map { _ in TemporaryFile() }
        let recorders = try files.map { try EyeRecorder(to: $0.url, resolution: .low) }
        let event = EyeStreamEvent.frame(EyeFrame(pixelBuffer: try TestPicture.split(), receivedAt: Date(), sequence: 1))
        for _ in 0..<200 {
            let list = EyeRecorderList()
            await repeatConcurrently(9) { index in
                if index < recorders.count { list.add(recorders[index]) } else { list.receive(event) }
            }
            list.receive(event)
        }
        for recorder in recorders { try await recorder.finish() }
    }
}
