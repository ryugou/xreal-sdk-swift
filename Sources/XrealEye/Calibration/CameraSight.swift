import simd

/// 映像を撮ったときの、カメラの場所と向きです。
///
/// カメラから見た場所と、正面を基準にした場所を、互いに直します。カメラから見た場所は、右がX、下がY、奥がZです。正面を基準にした場所は、右がX、上がY、手前がZです。
struct CameraSight {
    /// 正面を基準にした、カメラの場所です。
    private let origin: SIMD3<Double>
    /// カメラから見た方向を、正面を基準にした方向に直す回転です。
    let rotation: simd_quatd

    /// - Parameters:
    ///   - camera: 映像を撮ったカメラです。
    ///   - head: 撮ったときの頭の姿勢です。
    init(of camera: GlassesViewpoint, for head: HeadPose) {
        origin = SIMD3(head.orientation.act(camera.position))
        rotation = simd_quatd(camera.facing(head)) * simd_quatd(angle: .pi, axis: [1, 0, 0])
    }

    /// カメラから見た場所の、正面を基準にした場所です。
    func place(at seen: SIMD3<Double>) -> SIMD3<Double> { origin + rotation.act(seen) }

    /// 正面を基準にした場所の、カメラから見た場所です。
    func seen(at place: SIMD3<Double>) -> SIMD3<Double> { rotation.inverse.act(place - origin) }
}
