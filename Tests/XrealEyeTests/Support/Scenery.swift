import Foundation
import simd
import Testing
@testable import XrealEye

/// 方向ごとに色が違う、遠くの景色です。画素の色から、どの方向が、どちらの目の画面に出たかを確かめます。
enum Scenery {
    /// 景色を見る目の視点です。
    static let calibration = GlassesCalibration.uneven

    /// 画像の中の位置に写る、景色の色です。位置は、左上を(0, 0)、右下を(1, 1)とします。
    ///
    /// - Parameter eye: 左目と、両目に同じ画面を見せるときは0、右目は1です。
    static func color(at place: SIMD2<Double>, through viewpoint: GlassesViewpoint, for pose: HeadPose, eye: Int) -> PixelColor {
        let direction = viewpoint.direction(toward: (place - viewpoint.lens.center) / viewpoint.lens.focalLength, for: pose)
        func level(_ angle: Float) -> UInt8 { UInt8(min(max(128 + angle * 250, 40), 215)) }
        return PixelColor(
            red: level(atan2(direction.x, -direction.z)), green: level(asin(direction.y)), blue: eye == 0 ? 80 : 200)
    }

    /// 目ごとに、見える景色を描きます。
    @MainActor static func draw(_ frame: GlassesSpaceFrame) async {
        for (eye, target) in frame.targets.enumerated() {
            let size = SIMD2(Double(target.texture.width), Double(target.texture.height))
            let (viewpoint, pose) = (target.viewpoint, frame.pose)
            try? await TestTexture(target.texture).fill { x, y in
                color(at: (SIMD2(Double(x), Double(y)) + 0.5) / size, through: viewpoint, for: pose, eye: eye)
            }
        }
    }

    /// `calibration` の目で見る画面です。
    static func bench(
        width: Int, height: Int, displayMode: GlassesDisplayMode, pose: PoseScript,
        draw: @escaping @MainActor (GlassesSpaceFrame) async -> Void = draw
    ) throws -> SpaceBench {
        try SpaceBench(
            width: width, height: height, displayMode: displayMode, calibration: calibration, pose: pose, draw: draw)
    }

    /// 頭が `pose` を向いているときに見えるはずの景色と、画素ごとに比べます。
    ///
    /// - Parameter drawn: 描いたときの姿勢です。渡すと、描いた画像の外にあった方向は、黒とみなします。
    static func check(
        _ screen: TestTexture, displayMode: GlassesDisplayMode, for pose: HeadPose, drawnFor drawn: HeadPose? = nil,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        let eyes = displayMode == .stereo ? [calibration.leftEye, calibration.rightEye] : [calibration.centerEye]
        let (width, height) = (screen.texture.width / eyes.count, screen.texture.height)
        // 両目に同じ画面を見せるとき、視野は16:9の画面のものです。縦横の比が違うと、上下だけが広くなるか、狭くなります。
        let standard = displayMode == .stereo ? Double(height) : Double(width) * 9 / 16
        let layout = SpaceLayout(
            displayMode: displayMode, calibration: calibration, width: screen.texture.width, height: height)
        await screen.compare(tolerance: 2, sourceLocation: sourceLocation) { x, y in
            let (eye, column) = x.quotientAndRemainder(dividingBy: width)
            let place = SIMD2(
                (Double(column) + 0.5) / Double(width), 0.5 + (Double(y) + 0.5 - Double(height) / 2) / standard)
            if let drawn {
                let pixel = pixel(at: place, of: eyes[eye], for: pose, in: layout, eye, drawnFor: drawn)
                // 描いた画像の端から、何画素内側にあるかです。外側なら負です。
                let inside = pixel.map { min($0.min(), (layout.size - $0).min()) } ?? -.infinity
                // 端の画素は、どちらの色にもなりません。
                if inside < 2 { return inside < -2 ? .black : nil }
            }
            return color(at: place, through: eyes[eye], for: pose, eye: eye)
        }
    }

    /// 画面のこの位置に見える方向が、描いた画像のどこに写っているかです。単位は画素です。描いたときに後ろだった方向は `nil` です。
    static func pixel(
        at place: SIMD2<Double>, of eye: GlassesViewpoint, for pose: HeadPose,
        in layout: SpaceLayout, _ index: Int, drawnFor drawn: HeadPose
    ) -> SIMD2<Double>? {
        let drawing = layout.viewpoints[index]
        let seen = (place - eye.lens.center) / eye.lens.focalLength
        let turn = (drawn.orientation * drawing.orientation).inverse * pose.orientation * eye.orientation
        let direction = turn.act([Float(seen.x), Float(-seen.y), -1])
        guard direction.z < 0 else { return nil }
        let point = drawing.lens.center + drawing.lens.focalLength
            * SIMD2(Double(direction.x), Double(-direction.y)) / Double(-direction.z)
        return point * layout.size
    }
}

extension GlassesViewpoint {
    /// 前へ1進む間に、右と下へこれだけ進む方向です。正面を基準にした座標で表します。長さは1です。
    func direction(toward seen: SIMD2<Double>, for pose: HeadPose) -> SIMD3<Float> {
        (pose.orientation * orientation).act(simd_normalize([Float(seen.x), Float(-seen.y), -1]))
    }
}

extension SpaceLayout {
    /// 1枚の画像の大きさです。
    var size: SIMD2<Double> { [Double(width), Double(height)] }
}

/// 頭の姿勢を求められるたびに、決めた順に返します。最後の1つは、何度でも返します。
final class PoseScript: @unchecked Sendable {
    private let lock = NSLock()
    private var poses: [HeadPose?]
    private var log: [TimeInterval] = []

    init(_ poses: HeadPose?...) { self.poses = poses }

    /// 求められた、いまからの秒数です。
    var intervals: [TimeInterval] { lock.withLock { log } }

    func answer(_ interval: TimeInterval) -> HeadPose? {
        lock.withLock {
            log.append(interval)
            return poses.count > 1 ? poses.removeFirst() : poses[0]
        }
    }

    /// 求められた記録を消します。
    func clear() { lock.withLock { log = [] } }

    /// これから返す姿勢を決め直します。
    func follow(_ poses: HeadPose?...) { lock.withLock { self.poses = poses } }
}

extension HeadPose {
    /// 正面から、左、上、左肩へ、それぞれこの角度（度）だけ回した姿勢です。
    static func turned(left: Float = 0, up: Float = 0, tilted: Float = 0) -> HeadPose {
        func turn(_ angle: Float, _ axis: SIMD3<Float>) -> simd_quatf { simd_quatf(angle: angle * .pi / 180, axis: axis) }
        return HeadPose(orientation: turn(left, [0, 1, 0]) * turn(up, [1, 0, 0]) * turn(tilted, [0, 0, 1]))
    }
}
