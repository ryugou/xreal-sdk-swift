import CoreVideo
import Testing
@testable import XrealEye

/// 明るさだけの画像を作り、大きさを変えられることを確かめます。
struct GrayImageTests {
    @Test func 縮めた画像は面積の平均になる() throws {
        let image = try Poster(seed: 1).image(width: 1280)
        let small = try GrayImage(image, width: 320, height: 224)
        let average = try GrayImage(image, width: 1280, height: 896).halved().halved()
        let gaps = zip(small.pixels, average.pixels).map { abs($0 - $1) }
        #expect(gaps.reduce(0, +) / Float(gaps.count) < 0.002)
    }

    @Test func BGRAでない映像では理由を投げる() throws {
        let picture = try TestPicture.unreadable(width: 4, height: 4)
        expectError(NSError(status: kCVReturnInvalidPixelFormat)) { try GrayImage(picture) }
    }
}
