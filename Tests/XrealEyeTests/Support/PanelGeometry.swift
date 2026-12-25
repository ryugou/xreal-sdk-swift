import Foundation
import simd
import Testing
@testable import XrealEye

/// 板の場所と形です。画面の画素から視線を伸ばして、板のどこが見えるかを求めます。描く処理が使う投影行列とは、別の求め方です。
struct PanelGeometry: Sendable {
    var position: SIMD3<Float>
    var orientation: simd_quatf
    /// 幅と高さです。
    var size: SIMD2<Float>
    var isFixedToHead = false

    /// 頭を `turn` だけ回したときの真正面に、利用者の方を向けて置いた板です。
    static func facing(_ turn: HeadPose, distance: Float, size: SIMD2<Float>, isFixedToHead: Bool = false) -> PanelGeometry {
        PanelGeometry(
            position: turn.orientation.act([0, 0, -distance]), orientation: turn.orientation, size: size,
            isFixedToHead: isFixedToHead)
    }

    /// 画面の画素に見えるものです。
    enum Sight {
        /// 板の中の位置です。左上を(0, 0)、右下を(1, 1)とします。
        case panel(SIMD2<Float>)
        case nothing
        /// 板の端に近い画素です。板の色と、まわりの色が混ざります。
        case edge
    }

    /// - Parameters:
    ///   - pixel: 片目の画面の中の位置です。左上を(0, 0)とし、単位は画素です。
    ///   - screen: 片目の画面の大きさです。
    func sight(at pixel: SIMD2<Double>, of screen: SIMD2<Double>, through eye: GlassesViewpoint, for pose: HeadPose) -> Sight {
        let around: [SIMD2<Double>] = [[-1.5, -1.5], [1.5, -1.5], [-1.5, 1.5], [1.5, 1.5]]
        let places = around.map { place(at: (pixel + $0) / screen, through: eye, for: pose) }
        let seen = places.compactMap { $0 }
        if seen.isEmpty { return .nothing }
        guard seen.count == places.count else { return .edge }
        let isInside = seen.allSatisfy { $0.min() >= 0 && $0.max() <= 1 }
        if isInside, let middle = place(at: pixel / screen, through: eye, for: pose) { return .panel(middle) }
        let isOutside = [\SIMD2<Float>.x, \.y].contains { side in
            seen.allSatisfy { $0[keyPath: side] < 0 } || seen.allSatisfy { $0[keyPath: side] > 1 }
        }
        return isOutside ? .nothing : .edge
    }

    private func place(at point: SIMD2<Double>, through eye: GlassesViewpoint, for pose: HeadPose) -> SIMD2<Float>? {
        let head = (isFixedToHead ? HeadPose.front : pose).orientation
        let seen = (point - eye.lens.center) / eye.lens.focalLength
        return place(along: (head * eye.orientation).act([Float(seen.x), Float(-seen.y), -1]), from: head.act(eye.position))
    }

    /// 視線が板の面に当たる位置です。板の外なら範囲の外の値、面が後ろにあれば `nil` です。
    func place(along ray: SIMD3<Float>, from origin: SIMD3<Float>) -> SIMD2<Float>? {
        let front = orientation.act([0, 0, 1])
        let distance = simd_dot(position - origin, front) / simd_dot(ray, front)
        guard distance > 0 else { return nil }
        let hit = orientation.inverse.act(origin + ray * distance - position)
        return [hit.x / size.x + 0.5, 0.5 - hit.y / size.y]
    }
}

extension TestTexture {
    /// 画素ごとに、視線の先に見えるはずの色と比べます。板の外は黒とみなします。
    ///
    /// - Parameters:
    ///   - eyes: 画面に並べた順の、目の視点です。
    ///   - color: 板の中の位置と、何番目の目かを渡すと、あるはずの色を返します。`nil` を返した画素は比べません。
    func compare(
        with panel: PanelGeometry, through eyes: [GlassesViewpoint], for pose: HeadPose = .front, tolerance: Int = 2,
        sourceLocation: SourceLocation = #_sourceLocation,
        _ color: @escaping @Sendable (_ place: SIMD2<Float>, _ eye: Int) -> PixelColor?
    ) async {
        let width = texture.width / eyes.count
        let seen = LockedBox(0)
        await compare(tolerance: tolerance, sourceLocation: sourceLocation) { x, y in
            let (eye, column) = x.quotientAndRemainder(dividingBy: width)
            let pixel = SIMD2(Double(column) + 0.5, Double(y) + 0.5)
            switch panel.sight(at: pixel, of: [Double(width), Double(texture.height)], through: eyes[eye], for: pose) {
            case .panel(let place):
                seen.mutate { $0 += 1 }
                return color(place, eye)
            case .nothing: return .black
            case .edge: return nil
            }
        }
        // 板が画面の外にある並べ方では、確かめたことになりません。
        #expect(seen.value > width * texture.height / 100, sourceLocation: sourceLocation)
    }
}
