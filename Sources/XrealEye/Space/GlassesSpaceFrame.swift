import Foundation
import Metal

/// ``GlassesSpaceView`` の画面に出す、1回分の画像です。
public struct GlassesSpaceFrame {
    /// 1枚の画像の視点と、描く先です。
    public struct Target {
        /// 画像を描く視点です。仮想のカメラの位置と投影行列を、ここから求めます。描いた後に頭の向きが変わっても端が欠けにくいよう、画面やカメラの映像より上下左右に1.5度ずつ広い範囲が写ります。
        public let viewpoint: GlassesViewpoint
        /// 描く先です。画面より広い範囲を描くため、画面より大きくなります。形式は `bgra8Unorm_srgb` です。前の画像が残っていることがあるため、全体を透明な黒で塗りつぶしてから描きます。黒いところと透明なところは、メガネでは透けて見えます。物体の奥に置いた ``GlassesPanel`` は、透明なところから見えます。
        public let texture: any MTLTexture
    }

    /// 描く画像です。``GlassesDisplayMode/stereo`` では左目、右目の順の2枚、``GlassesDisplayMode/mono`` では両目の真ん中の1枚です。``GlassesSpaceView/captured(by:)`` を付けて録画している間は、カメラの視点の1枚が最後に加わる回があります。枚数を決めつけずに、すべてを描きます。
    public let targets: [Target]
    /// 画面に出る時刻の、頭の姿勢の見込みです。追跡していない間は、最後の姿勢です。
    public let pose: HeadPose
    /// 画面に出る見込みの時刻です。`CACurrentMediaTime()` と同じ時計の秒数で、動きの計算に使えます。
    public let displayTime: TimeInterval
}
