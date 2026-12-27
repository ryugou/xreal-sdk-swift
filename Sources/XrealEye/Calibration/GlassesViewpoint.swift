import CoreGraphics
import simd

/// 左右の目か、Eyeのカメラの視点です。画像の中の位置と、現実の場所を対応させます。
///
/// 場所は、正面を基準にした座標で表します。右がX、上がY、手前がZで、単位はm、原点は両目の真ん中です。向きは ``HeadPose`` と同じです。
///
/// 画像の中の位置は、左下を(0, 0)、右上を(1, 1)として表します。VisionとCore Imageと同じ向きです。画像は、カメラでは受け取った映像、目では16:9の画面、``GlassesSpaceFrame`` の視点では描く先のテクスチャです。
public struct GlassesViewpoint: Equatable, Sendable {
    /// 頭の座標での位置です。
    let position: SIMD3<Float>
    /// 頭の座標での向きです。
    let orientation: simd_quatf
    let lens: LensModel

    /// 場所が写る、画像の中の位置です。画像の外や、後ろにある場所には `nil` を返します。
    ///
    /// カメラでは、レンズのゆがみも計算に入れます。
    ///
    /// - Parameters:
    ///   - place: 調べる場所です。
    ///   - pose: 頭の姿勢です。省くと、正面を向いているものとします。
    public func point(of place: SIMD3<Float>, for pose: HeadPose = .front) -> CGPoint? {
        let seen = facing(pose).inverse.act(place - pose.orientation.act(position))
        guard seen.z < 0,
              let point = lens.point(toward: SIMD2(Double(seen.x), Double(-seen.y)) / Double(-seen.z)) else { return nil }
        return CGPoint(x: point.x, y: 1 - point.y)
    }

    /// 画像の中の位置に写っているものの場所です。画像の外の位置と、0より大きい数でない距離には `nil` を返します。
    ///
    /// - Parameters:
    ///   - point: 画像の中の位置です。
    ///   - distance: 視点から写っているものまでの距離です。単位はmです。
    ///   - pose: 画像に写したときの頭の姿勢です。省くと、正面を向いていたものとします。
    public func place(at point: CGPoint, distance: Float, for pose: HeadPose = .front) -> SIMD3<Float>? {
        guard (0...1).contains(point.x), (0...1).contains(point.y), distance.isPositiveFinite else { return nil }
        let direction = lens.direction(at: SIMD2(point.x, 1 - point.y))
        let ray = simd_normalize(SIMD3(Float(direction.x), Float(-direction.y), -1))
        return pose.orientation.act(position + orientation.act(ray * distance))
    }

    /// 3Dの描画に使う、仮想のカメラの位置と向きです。SceneKitとRealityKitの座標に、そのまま使えます。
    ///
    /// - Parameter pose: 頭の姿勢です。省くと、正面を向いているものとします。
    public func transform(for pose: HeadPose = .front) -> simd_float4x4 {
        simd_float4x4(orientation: facing(pose), position: pose.orientation.act(position))
    }

    /// 3Dの描画に使う投影行列です。奥行きは、`near` の距離が0、`far` の距離が1になります。距離が0より大きい数でないときと、2つが同じときは `nil` を返します。
    ///
    /// SceneKitの `SCNCamera` には、そのまま使えます。奥行きの向きが逆の、RealityKitの `ProjectiveTransformCameraComponent` には、`near` と `far` を入れ替えて求めたものを使います。
    ///
    /// レンズのゆがみは入りません。カメラでは、映像の端に近いほど、``point(of:for:)`` の位置からずれます。
    ///
    /// - Parameters:
    ///   - near: 描くもののうち、いちばん近い距離です。単位はmです。
    ///   - far: 描くもののうち、いちばん遠い距離です。単位はmです。
    public func projection(near: Float, far: Float) -> simd_float4x4? {
        guard near.isPositiveFinite, far.isPositiveFinite, near != far else { return nil }
        return projection(from: near, to: far)
    }

    /// ``projection(near:far:)`` と同じ行列です。距離は、確かめたものを渡します。
    func projection(from near: Float, to far: Float) -> simd_float4x4 {
        let focalLength = SIMD2<Float>(lens.focalLength)
        let center = SIMD2<Float>(lens.center)
        let depth = far / (near - far)
        return simd_float4x4(columns: (
            [2 * focalLength.x, 0, 0, 0],
            [0, 2 * focalLength.y, 0, 0],
            [1 - 2 * center.x, 2 * center.y - 1, depth, -1],
            [0, 0, near * depth, 0]))
    }

    /// 正面を基準にした、視点の向きです。
    func facing(_ pose: HeadPose) -> simd_quatf { pose.orientation * orientation }
}

extension simd_float4x4 {
    /// この向きに回してから、この場所へ動かす行列です。
    init(orientation: simd_quatf, position: SIMD3<Float>) {
        self.init(orientation)
        columns.3 = SIMD4(position, 1)
    }
}
