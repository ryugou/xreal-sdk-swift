import Foundation
import simd
import Testing
@testable import XrealEye

struct SpaceLayoutTests {
    @Test(arguments: [
        (GlassesDisplayMode.mono, 1920, 1080), (.mono, 1920, 1200), (.mono, 1280, 720), (.mono, 1206, 2622), (.stereo, 3840, 1080),
    ])
    func 画面より粗くせず上下左右に同じだけ広く描かせる(displayMode: GlassesDisplayMode, width: Int, height: Int) {
        let layout = SpaceLayout(displayMode: displayMode, calibration: Scenery.calibration, width: width, height: height)
        let whole = SIMD2(Double(displayMode == .stereo ? width / 2 : width), Double(height))
        var spare = SIMD2(repeating: Double.infinity)
        for (screen, drawing) in zip(layout.screens, layout.viewpoints) {
            #expect((drawing.position, drawing.orientation) == (screen.position, screen.orientation))
            // 縦と横で、画素の大きさは同じです。どちらも、画面の画素より大きくしません。
            let density = drawing.lens.focalLength * layout.size
            #expect(abs(density.x - density.y) < 1e-6)
            #expect((screen.lens.focalLength * whole).max() <= density.x + 1e-6)
            /// 画面の端から1.5度外側の方向が写る位置です。
            func edge(at corner: SIMD2<Double>, _ margin: Double) -> SIMD2<Double> {
                let seen = screen.lens.direction(at: corner)
                let widened = SIMD2(tan(atan(seen.x) + margin * .pi / 180), tan(atan(seen.y) + margin * .pi / 180))
                return (drawing.lens.center + widened * drawing.lens.focalLength) * layout.size
            }
            // 余る画素は、上下と左右に半分ずつ分けます。
            let (before, after) = (edge(at: .zero, -1.5), layout.size - edge(at: .one, 1.5))
            #expect(simd_distance(before, after) < 1e-6)
            #expect(before.min() > -1e-6)
            spare = simd_min(spare, before)
        }
        // 広いほうの目に合わせ、1画素より小さい端数だけを切り上げます。
        #expect(spare.max() < 0.5)
    }

    @Test func 片目の画像は画面の半分が16対9でなくても16対9の画面に合わせる() {
        func layout(_ width: Int, _ height: Int) -> SpaceLayout {
            SpaceLayout(displayMode: .stereo, calibration: Scenery.calibration, width: width, height: height)
        }
        #expect(layout(3840, 1080).screens == [Scenery.calibration.leftEye, Scenery.calibration.rightEye])
        #expect((2000..<2200).contains(layout(3840, 1080).width))
        #expect(layout(1920, 1080) == layout(3840, 1080))
        #expect(layout(3840, 720) == layout(3840, 1080))
        #expect((1000..<1100).contains(layout(1920, 540).width))
    }

    @Test(arguments: [(1, 2556), (26, 2556), (30, 2556), (100, 2556), (2556, 1)])
    func 極端に細長い画面でもテクスチャにできる大きさにする(width: Int, height: Int) {
        let layout = SpaceLayout(displayMode: .mono, calibration: .typical, width: width, height: height)
        #expect((1...16_384).contains(layout.width))
        #expect((1...16_384).contains(layout.height))
    }
}
