import CoreVideo
import Foundation
import Testing
@testable import XrealEye

struct CVPixelBufferDrawingTests {
    @Test func 透明にしてから左下を原点にして描く() throws {
        let picture = try TestPicture.painted(width: 8, height: 4) { _, _ in .red }
        try picture.draw { context in
            context.setFillColor(PixelColor.blue.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 2, height: 1))
        }
        for y in 0..<4 {
            for x in 0..<8 {
                let isDrawn = x < 2 && y == 3
                #expect(PixelProbe.color(in: picture, x: x, y: y) == (isDrawn ? .blue : .black), "(\(x), \(y))")
                let alpha = try picture.withPixels(.readOnly) {
                    $0.load(fromByteOffset: y * CVPixelBufferGetBytesPerRow(picture) + x * 4 + 3, as: UInt8.self)
                }
                #expect(alpha == (isDrawn ? 255 : 0), "(\(x), \(y))")
            }
        }
    }

    @Test func BGRAでない画像なら触れずに理由を投げる() throws {
        let picture = try TestPicture.unreadable(width: 16, height: 9)
        #expect(throws: NSError(status: kCVReturnInvalidPixelFormat)) {
            try picture.draw { _ in Issue.record("描く処理が呼ばれました。") }
        }
    }
}
