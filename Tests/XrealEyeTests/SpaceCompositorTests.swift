import Foundation
import simd
import Testing
@testable import XrealEye

/// 描いた後に頭が動いた分を合わせた画像と、板を、正しい順に重ねて画面に出すことを確かめます。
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

    // MARK: - 板

    @Test func 後に並べた板ほど手前に出す() async throws {
        let panels = [try GlassesPanel.centered(.red), try GlassesPanel.centered(.blue)]
        for order in [panels, panels.reversed()] {
            let bench = try SpaceBench(order)
            await bench.refresh()
            #expect(bench.screen.color(x: 32, y: 18) == (order[0] === panels[0] ? .blue : .red))
            #expect(bench.screen.color(x: 2, y: 2) == .black)
        }
    }

    @Test func 物体の手前と奥を選べる() async throws {
        let green = PixelColor(red: 0, green: 200, blue: 0)
        let (front, back) = (try GlassesPanel.centered(.red), try GlassesPanel.centered(.blue))
        back.isBehindObjects = true
        // 左半分に物体を描き、右半分は透明にします。
        let bench = try SpaceBench([front, back]) { frame in
            let texture = frame.targets[0].texture
            let half = texture.width / 2
            try? await TestTexture(texture).fill(alpha: { x, _ in x < half ? 255 : 0 }) { x, _ in x < half ? green : .black }
        }
        await bench.refresh()
        #expect(bench.screen.color(x: 26, y: 18) == .red)
        #expect(bench.screen.color(x: 38, y: 18) == .red)
        // 手前の板をどけると、物体と、その奥の板が見えます。
        try front.move(to: [0, 5, -1])
        await bench.refresh()
        #expect(bench.screen.color(x: 26, y: 18).isClose(to: green, tolerance: 1))
        #expect(bench.screen.color(x: 38, y: 18) == .blue)
        #expect(bench.screen.color(x: 2, y: 18).isClose(to: green, tolerance: 1))
        #expect(bench.screen.color(x: 62, y: 18) == .black)
    }

    @Test func 奥に板がなければ描いた画像のアルファを使わない() async throws {
        let bench = try SpaceBench([try GlassesPanel.centered(.red)]) { frame in
            try? await TestTexture(frame.targets[0].texture).fill(alpha: { _, _ in 0 }) { _, _ in .blue }
        }
        await bench.refresh()
        #expect(bench.screen.color(x: 2, y: 2).isClose(to: .blue, tolerance: 1))
        #expect(bench.screen.color(x: 32, y: 18) == .red)
    }

    @Test func 半透明の板と物体を画面の値のまま重ねる() async throws {
        let white = PixelColor(red: 250, green: 250, blue: 250)
        // 濃さ0.4の黒と、濃さ0.6の灰色です。色には、濃さを掛けてあります。
        for (color, alpha, expected) in [(PixelColor.black, UInt8(102), 150), (PixelColor(red: 60, green: 60, blue: 60), 153, 160)] {
            let bench = try SpaceBench([try GlassesPanel.centered(white), try GlassesPanel.centered(color, alpha: alpha)])
            await bench.refresh()
            let level = UInt8(expected)
            #expect(bench.screen.color(x: 32, y: 18).isClose(to: PixelColor(red: level, green: level, blue: level), tolerance: 1))
            #expect(bench.screen.isOpaque)
        }
        // 半透明の物体も同じです。光の強さが0.2（画面の値では124）の灰色を、濃さ0.5で描いた画素です。
        let back = try GlassesPanel.centered(white)
        back.isBehindObjects = true
        let bench = try SpaceBench([back]) { frame in
            try? await TestTexture(frame.targets[0].texture).fill(alpha: { _, _ in 128 }) { _, _ in
                PixelColor(red: 89, green: 89, blue: 89)
            }
        }
        await bench.refresh()
        #expect(bench.screen.color(x: 32, y: 18).isClose(to: PixelColor(red: 187, green: 187, blue: 187), tolerance: 2))
        #expect(bench.screen.isOpaque)
    }
}
