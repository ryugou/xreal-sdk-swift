import CoreVideo
import Foundation
import Testing
@testable import XrealEye

/// 画像の入れ物を作れないときに、理由が分かることを確かめます。
struct PictureBuffersTests {
    @Test(arguments: [(0, 8, kCVReturnInvalidPixelBufferAttributes), (100_000, 100_000, kCVReturnAllocationFailed)])
    func 作れなければ理由を投げ求めるたびに作り直す(width: Int, height: Int, status: CVReturn) throws {
        let buffers = PictureBuffers()
        for _ in 0..<2 { #expect(throws: NSError(status: status)) { try buffers.buffer(width: width, height: height) } }
        let picture = try buffers.buffer(width: 32, height: 18)
        #expect((CVPixelBufferGetWidth(picture), CVPixelBufferGetHeight(picture)) == (32, 18))
    }
}
