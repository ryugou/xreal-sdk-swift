import Foundation
import simd
import Testing
@testable import XrealEye

/// 描いた後に頭が動いた分を合わせて、画面に出すことを確かめます。
@MainActor
struct SpaceCompositorTests {
    @Test(arguments: [
        (GlassesDisplayMode.stereo, 320, 90), (.stereo, 160, 90), (.mono, 160, 90), (.mono, 90, 160), (.mono, 160, 60),
    ])
    func 画面のすべての画素にその方向の景色を出す(displayMode: GlassesDisplayMode, width: Int, height: Int) async throws {
        let bench = try Scenery.bench(width: width, height: height, displayMode: displayMode, pose: PoseScript(.front))
        await bench.refresh()
        await Scenery.check(bench.screen, displayMode: displayMode, for: .front)
    }

    @Test(arguments: [GlassesDisplayMode.stereo, .mono], [
        HeadPose.turned(left: 1.2), .turned(left: -1.2), .turned(up: 1.2), .turned(up: -1.2), .turned(tilted: 2),
        .turned(left: -0.7, up: 0.6, tilted: -1),
    ])
    func 描いた後に頭が回った分だけずらして出す(displayMode: GlassesDisplayMode, turn: HeadPose) async throws {
        let drawn = HeadPose.turned(left: 3, up: -2, tilted: 5)
        let shown = HeadPose(orientation: drawn.orientation * turn.orientation)
        let bench = try Scenery.bench(
            width: displayMode == .stereo ? 320 : 160, height: 90, displayMode: displayMode, pose: PoseScript(drawn, shown))
        await bench.refresh()
        await Scenery.check(bench.screen, displayMode: displayMode, for: shown)
    }

    @Test func 大きく回ったときは描いていない方向を黒にする() async throws {
        for shown in [HeadPose.turned(left: 6), .turned(left: -6), .turned(up: 5), .turned(up: -5), .turned(left: 180)] {
            let bench = try Scenery.bench(width: 640, height: 180, displayMode: .stereo, pose: PoseScript(.front, shown))
            await bench.refresh()
            await Scenery.check(bench.screen, displayMode: .stereo, for: shown, drawnFor: .front)
        }
    }

    @Test func 細かい模様をずらしてもぼかさない() async throws {
        // 左右と上下に8画素ごとの波で明るさを変えます。隣り合う2画素だけから補うと、明るさの差が最大で約8%小さくなります。
        @Sendable func color(_ pixel: SIMD2<Double>) -> PixelColor {
            func level(_ position: Double) -> UInt8 {
                let light = 0.5 + 0.4 * sin(position * .pi / 4)
                return UInt8((255 * (1.055 * pow(light, 1 / 2.4) - 0.055)).rounded())
            }
            return PixelColor(red: level(pixel.x), green: level(pixel.y), blue: 255)
        }
        // 傾けて、画素の間のいろいろな位置から読ませます。
        let shown = HeadPose.turned(left: 0.4, up: 0.3, tilted: 1)
        let bench = try Scenery.bench(
            width: 320, height: 180, displayMode: .mono, pose: PoseScript(.front, shown)
        ) { frame in
            try? await TestTexture(frame.targets[0].texture).fill { x, y in color([Double(x) + 0.5, Double(y) + 0.5]) }
        }
        await bench.refresh()
        let layout = SpaceLayout(displayMode: .mono, calibration: Scenery.calibration, width: 320, height: 180)
        await bench.screen.compare(tolerance: 3) { x, y in
            let place = SIMD2((Double(x) + 0.5) / 320, (Double(y) + 0.5) / 180)
            let pixel = Scenery.pixel(at: place, of: Scenery.calibration.centerEye, for: shown, in: layout, 0, drawnFor: .front)
            return color(pixel ?? .zero)
        }
        // 青は一様に描いたので、ずらしても変わりません。
        #expect(bench.screen.colors.allSatisfy { $0.blue == 255 })
    }
}
