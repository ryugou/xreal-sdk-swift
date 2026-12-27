import simd
import Testing
@testable import XrealEye

struct SpaceLayoutTests {
    @Test func 縦に長い画面では上下に広く見え物体の大きさは変わらない() throws {
        let place = SIMD3<Float>(0.3, 0.2, -2)
        func pixel(height: Int) throws -> SIMD2<Double> {
            let layout = SpaceLayout(displayMode: .mono, calibration: .uneven, width: 1920, height: height)
            #expect((layout.width, layout.height) == (1920, height))
            let point = try #require(layout.viewpoints[0].point(of: place))
            return [point.x * 1920, (point.y - 0.5) * Double(height)]
        }
        // 上下の真ん中から数えた画素の位置は、画面の高さによらず同じです。
        #expect(simd_distance(try pixel(height: 1080), try pixel(height: 1200)) < 1e-3)
        #expect(simd_distance(try pixel(height: 1080), try pixel(height: 2400)) < 1e-3)
    }

    @Test func 片目の画像はいつでも16対9にする() {
        for (width, height, expected) in [
            (3840, 1080, (1920, 1080)), (1920, 1080, (1920, 1080)), (1920, 540, (960, 540)), (3840, 720, (1920, 1080)),
        ] {
            let layout = SpaceLayout(displayMode: .stereo, calibration: .uneven, width: width, height: height)
            #expect((layout.width, layout.height) == expected)
            #expect(layout.viewpoints == [GlassesCalibration.uneven.leftEye, GlassesCalibration.uneven.rightEye])
        }
    }
}
