import CoreGraphics
import simd

/// 模擬のメガネを着けた人のまわりに置く画像です。``GlassesSimulator/pictures`` に入れると、Eyeの映像に写ります。
public struct SimulatedPicture: Sendable {
    /// 画像の中心の場所です。単位はmです。
    ///
    /// ``GlassesSimulator/headOrientation`` と同じ座標で表します。右がX、上がY、手前がZで、原点は両目の真ん中です。
    public let position: SIMD3<Float>
    /// 画像の向きです。長さは1です。画像の右がX、上がY、表側の手前がZです。`nil` なら、表を原点に向けます。裏からは見えません。
    public let orientation: simd_quatf?
    /// 画像の幅です。単位はmです。高さは、画像の縦横の比で決まります。
    public let width: Float
    /// 写す画像です。
    public let image: CGImage

    /// - Parameters:
    ///   - position: 画像の中心の場所です。
    ///   - orientation: 画像の向きです。長さは使わないため、1でなくてもかまいません。省くと、表を原点に向けます。
    ///   - width: 画像の幅です。
    ///   - image: 写す画像です。
    public init(
        position: SIMD3<Float>, orientation: simd_quatf? = nil, width: Float, image: CGImage
    ) throws(GlassesSimulatorError) {
        guard position.isFinite else { throw .invalidPosition(position) }
        guard width.isPositiveFinite else { throw .invalidWidth(width) }
        if let orientation, orientation.unit == nil { throw .invalidOrientation(orientation) }
        self.position = position
        self.orientation = orientation?.unit
        self.width = width
        self.image = image
    }
}
