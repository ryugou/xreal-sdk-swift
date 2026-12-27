import simd
import Testing
@testable import XrealEye

/// 映像のコマの中の位置と、見える方向の関係を確かめます。
struct CameraPictureTests {
    private static let image = GrayImage(width: 640, height: 360, pixels: .init(repeating: 0, count: 640 * 360))

    @Test func 映像に写らない方向は使わない() throws {
        let lens = try #require(GlassesCalibration.typical.camera).lens
        let picture = CameraPicture(Self.image, lens: lens)
        #expect(picture.place(toward: [0.9, 0], level: 0) != nil)
        // 離れすぎた方向は、ゆがみの式では映像の中に戻ってきます。
        #expect(lens.projected([1.7, 0]).x < 1)
        #expect(picture.place(toward: [1.7, 0], level: 0) == nil)
    }

    @Test(arguments: [[0, 0], [1, 0], [0, 1], [1, 1]] as [SIMD2<Double>])
    func レンズの中心がずれていても隅まで使う(corner: SIMD2<Double>) throws {
        let picture = CameraPicture(Self.image, lens: LensModel(focalLength: [0.475, 0.844], center: 0.5 + (0.5 - corner) * 0.1))
        // 隅から1画素だけ内側です。
        let place = 1 + corner * [637, 357]
        let found = try #require(picture.place(toward: picture.direction(at: place, level: 0), level: 0))
        #expect(simd_distance(found, place) < 1e-6)
    }
}
