import Testing
@testable import XrealEye

/// 描き終えた画像を、画面に並べた結果を、画素ごとに確かめます。
@MainActor
struct SpaceCompositorTests {
    /// 目と位置によって、すべて違う色です。
    private static func pattern(eye: Int, x: Int, y: Int) -> PixelColor {
        PixelColor(red: UInt8(x), green: UInt8(y * 2), blue: eye == 0 ? 40 : 200)
    }

    @Test func 左目の画像を左半分に右目の画像を右半分に並べる() async throws {
        var viewpoints: [GlassesViewpoint] = []
        let bench = try SpaceBench(width: 320, height: 90, displayMode: .stereo, calibration: .uneven) { frame in
            viewpoints = frame.targets.map(\.viewpoint)
            for (eye, target) in frame.targets.enumerated() {
                try? await TestTexture.fill(target.texture) { Self.pattern(eye: eye, x: $0, y: $1) }
            }
        }
        #expect(await bench.refresh())
        #expect(viewpoints == [GlassesCalibration.uneven.leftEye, GlassesCalibration.uneven.rightEye])
        let expected = (0..<90).flatMap { y in (0..<320).map { x in Self.pattern(eye: x / 160, x: x % 160, y: y) } }
        let wrong = zip(bench.screen.colors, expected).enumerated().filter { $0.element.0 != $0.element.1 }.map(\.offset)
        #expect(wrong.isEmpty, "違う画素: \(wrong.count)、最初は\(String(describing: wrong.first))番目")
    }

    @Test func 両目に同じ画面を見せるときは真ん中の視点で1枚だけ描く() async throws {
        var viewpoints: [GlassesViewpoint] = []
        let bench = try SpaceBench(width: 160, height: 90, displayMode: .mono, calibration: .uneven) { frame in
            viewpoints = frame.targets.map(\.viewpoint)
            try? await TestTexture.fill(frame.targets[0].texture) { Self.pattern(eye: 1, x: $0, y: $1) }
        }
        #expect(await bench.refresh())
        #expect(viewpoints == [GlassesCalibration.uneven.centerEye])
        for (x, y) in [(0, 0), (159, 0), (0, 89), (159, 89), (80, 45)] {
            #expect(bench.screen.color(x: x, y: y) == Self.pattern(eye: 1, x: x, y: y))
        }
    }
}
