import simd

/// 頭の動きへの追い方です。
public enum HeadTrackingMode: Sendable {
    /// 頭の向きを追います（3DoF）。描いたものは、現実の方角に留まって見えます。
    case threeDoF
    /// 頭の揺れだけを打ち消します（揺れを抑えた0DoF）。描いたものは、ゆっくり頭に付いて動きます。
    case stabilizedZeroDoF
    /// 頭の動きを追いません（0DoF）。描いたものは、画面の同じ位置に留まります。
    case zeroDoF
}

/// 頭の向きの追跡の状態です。
public enum HeadTrackingPhase: Equatable, Sendable {
    /// 追跡していません。
    case stopped
    /// メガネと接続しています。``HeadTracker/start()`` の直後の状態です。
    case connecting
    /// メガネから値が届き続けています。
    case tracking
    /// 値が途切れています。追跡を止めるまで自動で接続し直し、値が届くと ``tracking`` に変わります。
    case interrupted(GlassesInterruption)
}

/// 頭の姿勢です。
public struct HeadPose: Equatable, Sendable {
    /// 正面を向いた姿勢です。
    public static let front = HeadPose(orientation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1))

    /// 正面を基準にした、頭の向きです。
    ///
    /// 座標は、右がX、上がY、手前がZです。SceneKitとRealityKitのカメラと同じ向きなので、カメラの向きにそのまま使えます。
    public let orientation: simd_quatf

    /// 頭の正面の方向です。長さは1で、座標は ``orientation`` と同じです。正面にあるものを調べるときに使います。
    public var direction: SIMD3<Float> { orientation.act([0, 0, -1]) }
}
