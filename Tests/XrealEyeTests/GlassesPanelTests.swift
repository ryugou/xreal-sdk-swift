import CoreVideo
import simd
import SwiftUI
import Testing
@testable import XrealEye

/// 板を、目の位置から見えるとおりの場所と形で、画面に出すことを確かめます。
struct GlassesPanelTests {
    /// 板の置き方と、見るときの頭の姿勢です。
    struct Arrangement: CustomTestStringConvertible {
        let testDescription: String
        let panel: PanelGeometry
        /// 板の向きと高さを決めず、利用者の方を向くことと、画像の縦横の比に合うことを確かめます。
        var isPlain = true
        var pose = HeadPose.front

        /// この置き方の板です。
        func makePanel(showing picture: CVPixelBuffer) throws -> GlassesPanel {
            let made = try GlassesPanel(position: panel.position, width: panel.size.x, picture: picture)
            made.isFixedToHead = panel.isFixedToHead
            if !isPlain {
                try made.turn(to: panel.orientation)
                try made.resize(width: panel.size.x, height: panel.size.y)
            }
            return made
        }
    }

    static let arrangements = [
        Arrangement(testDescription: "正面", panel: .facing(.front, distance: 1, size: [0.48, 0.27])),
        Arrangement(
            testDescription: "左上に置き、頭を傾けて見る",
            panel: .facing(.turned(left: 12, up: 8), distance: 1.5, size: [0.64, 0.36]),
            pose: .turned(left: 5, up: 3, tilted: 8)),
        Arrangement(
            testDescription: "右下の遠くに置く", panel: .facing(.turned(left: -14, up: -7), distance: 2.5, size: [1.28, 0.72]),
            pose: .turned(left: -10, up: -5, tilted: -12)),
        Arrangement(
            testDescription: "真上",
            panel: PanelGeometry(position: [0, 1, 0], orientation: HeadPose.turned(up: 90).orientation, size: [0.48, 0.27]),
            pose: .turned(up: 85)),
        Arrangement(
            testDescription: "真下",
            panel: PanelGeometry(position: [0, -1, 0], orientation: HeadPose.turned(up: -90).orientation, size: [0.48, 0.27]),
            pose: .turned(up: -86, tilted: 5)),
        Arrangement(
            testDescription: "向きと高さを決める",
            panel: PanelGeometry(
                position: [0.1, -0.05, -0.8], orientation: HeadPose.turned(left: 40, up: -20, tilted: 10).orientation,
                size: [0.4, 0.3]),
            isPlain: false),
        Arrangement(
            testDescription: "裏返す",
            panel: PanelGeometry(position: [0, 0, -1], orientation: HeadPose.turned(left: 180).orientation, size: [0.48, 0.27]),
            isPlain: false),
        Arrangement(
            testDescription: "後ろまで続く床",
            panel: PanelGeometry(position: [0, -0.3, -0.5], orientation: HeadPose.turned(up: -90).orientation, size: [1, 2]),
            isPlain: false, pose: .turned(up: -20)),
        Arrangement(
            testDescription: "頭に固定する",
            panel: .facing(.turned(left: -8, up: -5), distance: 1, size: [0.32, 0.18], isFixedToHead: true),
            pose: .turned(left: 60, up: 20, tilted: 30)),
    ]

    /// 場所ごとに色が違う模様です。青は、どちらの目の画像かを表します。
    private static func pattern(_ place: SIMD2<Float>, eye: Int = 0) -> PixelColor {
        PixelColor(
            red: UInt8((40 + place.x * 175).rounded()), green: UInt8((40 + place.y * 175).rounded()), blue: eye == 0 ? 80 : 200)
    }

    /// 片目が160×90画素の画像です。
    ///
    /// - Parameter layout: 渡すと、左右の目で違う画像を並べます。
    private static func picture(_ layout: GlassesPanel.StereoLayout? = nil) throws -> CVPixelBuffer {
        let columns = layout == .sideBySide ? 2 : 1
        let rows = layout == .topAndBottom ? 2 : 1
        return try TestPicture.painted(width: 160 * columns, height: 90 * rows) { x, y in
            let place = SIMD2((Float(x % 160) + 0.5) / 160, (Float(y % 90) + 0.5) / 90)
            return pattern(place, eye: x / 160 + y / 90)
        }
    }

    private static func bench(
        _ panels: [GlassesPanel], displayMode: GlassesDisplayMode, pose: HeadPose = .front
    ) throws -> SpaceBench {
        try SpaceBench(
            width: displayMode == .stereo ? 192 : 96, height: 54, displayMode: displayMode, calibration: .uneven,
            pose: PoseScript(pose), panels: panels)
    }

    private static func eyes(_ displayMode: GlassesDisplayMode) -> [GlassesViewpoint] {
        let calibration = GlassesCalibration.uneven
        return displayMode == .stereo ? [calibration.leftEye, calibration.rightEye] : [calibration.centerEye]
    }

    @Test(arguments: arrangements, [GlassesDisplayMode.mono, .stereo])
    func すべての画素に目から見える板の色を出す(arrangement: Arrangement, displayMode: GlassesDisplayMode) async throws {
        let panel = try arrangement.makePanel(showing: Self.picture())
        let bench = try Self.bench([panel], displayMode: displayMode, pose: arrangement.pose)
        await bench.refresh()
        await bench.screen.compare(with: arrangement.panel, through: Self.eyes(displayMode), for: arrangement.pose) { place, _ in
            Self.pattern(place)
        }
    }

    @Test(arguments: [GlassesPanel.StereoLayout.sideBySide, .topAndBottom], [GlassesDisplayMode.mono, .stereo])
    func 並んだ左右の画像をそれぞれの目に見せる(layout: GlassesPanel.StereoLayout, displayMode: GlassesDisplayMode) async throws {
        let picture = try Self.picture(layout)
        let panel = try GlassesPanel(position: [0, 0, -1], width: 0.48, picture: picture)
        panel.stereoLayout = layout
        let bench = try Self.bench([panel], displayMode: displayMode)
        await bench.refresh()
        // 高さは、片目の画像の縦横の比に合わせます。両目に同じ画面を見せるときは、どちらにも左目の画像を出します。
        await bench.screen.compare(
            with: .facing(.front, distance: 1, size: [0.48, 0.27]), through: Self.eyes(displayMode)
        ) { place, eye in Self.pattern(place, eye: eye) }
    }

    @Test(arguments: [GlassesPanel.StereoLayout.sideBySide, .topAndBottom])
    func 並んだ左右の画像を境目でも混ぜない(layout: GlassesPanel.StereoLayout) async throws {
        let size = layout == .sideBySide ? SIMD2(320, 90) : [160, 180]
        let picture = try TestPicture.painted(width: size.x, height: size.y) { x, y in
            x / 160 + y / 90 == 0 ? PixelColor(red: 250, green: 0, blue: 0) : PixelColor(red: 0, green: 0, blue: 250)
        }
        let panel = try GlassesPanel(position: [0, 0, -1], width: 0.48, picture: picture)
        panel.stereoLayout = layout
        let bench = try Self.bench([panel], displayMode: .stereo)
        await bench.refresh()
        // 画面の左半分に右目の青、右半分に左目の赤は出ません。板の端は、まわりの黒と混ざって暗くなるだけです。
        let width = bench.screen.texture.width
        let mixed = bench.screen.colors.enumerated().filter { index, color in
            (index % width < width / 2 ? color.blue : color.red) > 0
        }
        #expect(mixed.isEmpty)
    }

    @Test func 頭の中心に置いた板は見えない() async throws {
        let picture = try Self.picture()
        for isFixedToHead in [false, true] {
            let panel = try GlassesPanel(position: .zero, width: 0.5, picture: picture)
            panel.isFixedToHead = isFixedToHead
            let bench = try Self.bench([panel], displayMode: .mono, pose: .turned(left: 20))
            await bench.refresh()
            #expect(bench.screen.colors.allSatisfy { $0 == .black })
            let device = try SpaceCompositor.shared.get().device
            let transform = try #require(panel.picture(at: 0, device: device)).transform
            #expect(transform.columns.0.x.isFinite && transform.columns.2.z.isFinite)
        }
    }

    @Test func 形をほかのスレッドから変えている間も途中の値を読まない() async throws {
        let panel = try GlassesPanel.centered(.red)
        try panel.turn(to: simd_quatf(angle: 1, axis: [0, 1, 0]))
        let turned = panel.orientation
        let mixed = LockedBox(0)
        await repeatConcurrently(4) { thread in
            for index in 0..<200_000 {
                if thread == 0 {
                    try? panel.turn(to: index % 2 == 0 ? turned : nil)
                } else if ![turned, nil].contains(panel.orientation) {
                    mixed.mutate { $0 += 1 }
                }
            }
        }
        #expect(mixed.value == 0)
    }

    // MARK: - 使えない値

    @MainActor
    @Test(arguments: UnusableValues.positions)
    func 有限の数でない場所には作れず動かせない(position: SIMD3<Float>) throws {
        let panel = try GlassesPanel.centered(.red)
        let error = GlassesPanelError.invalidPosition(position)
        expectError(error) { try GlassesPanel(position: position, width: 0.4) { _ in nil } }
        expectError(error) { try GlassesPanel(position: position, width: 0.4) { EmptyView() } }
        expectError(error) { try panel.move(to: position) }
        #expect(panel.position == [0, 0, -1])
    }

    @MainActor
    @Test(arguments: UnusableValues.lengths)
    func 使えない長さの幅と高さにはできない(length: Float) throws {
        let panel = try GlassesPanel.centered(.red)
        try panel.resize(width: 0.5, height: 0.3)
        let error = GlassesPanelError.invalidWidth(length)
        expectError(error) { try GlassesPanel(position: [0, 0, -1], width: length) { _ in nil } }
        expectError(error) { try GlassesPanel(position: [0, 0, -1], width: length, points: 100) { EmptyView() } }
        expectError(error) { try panel.resize(width: length) }
        expectError(GlassesPanelError.invalidHeight(length)) { try panel.resize(width: 1, height: length) }
        #expect(panel.width == 0.5)
        #expect(panel.height == 0.3)
    }

    @MainActor
    @Test(arguments: UnusableValues.lengths.map(CGFloat.init))
    func 使えないポイント数では作れない(points: CGFloat) {
        expectError(GlassesPanelError.invalidPoints(points)) {
            try GlassesPanel(position: [0, 0, -1], width: 1, points: points) { EmptyView() }
        }
    }

    @Test(arguments: UnusableValues.orientations) func 向きにならない値では回せない(orientation: simd_quatf) throws {
        let panel = try GlassesPanel.centered(.red)
        let turned = HeadPose.turned(left: 30).orientation
        try panel.turn(to: turned)
        expectError(GlassesPanelError.invalidOrientation(orientation)) { try panel.turn(to: orientation) }
        #expect(simd_distance(try #require(panel.orientation).vector, turned.vector) < 1e-6)
    }

    @Test(arguments: [1e-30, 0.5, 1e30] as [Float]) func 向きの長さは1に直す(length: Float) throws {
        let panel = try GlassesPanel.centered(.red)
        let turned = HeadPose.turned(left: 30, up: 20).orientation
        try panel.turn(to: simd_quatf(vector: turned.vector * length))
        #expect(simd_distance(try #require(panel.orientation).vector, turned.vector) < 1e-6)
    }

    @Test func 向きと高さは決めないことに戻せる() throws {
        let panel = try GlassesPanel.centered(.red)
        try panel.turn(to: HeadPose.turned(left: 30).orientation)
        try panel.turn(to: nil)
        #expect(panel.orientation == nil)
        try panel.resize(width: 0.5, height: 0.3)
        try panel.resize(width: 0.5)
        #expect(panel.height == nil)
    }
}
