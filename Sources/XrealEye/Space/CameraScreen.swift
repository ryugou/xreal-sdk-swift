import simd

/// カメラの映像と同じ範囲が写る、ゆがみのない仮想の画面です。
///
/// 3Dの物体と板は、この画面に描いてから、カメラのレンズに合わせて曲げます。レンズのゆがみは、投影行列では表せないためです。
struct CameraScreen {
    /// 画面の視点です。縦と横の画素は、同じ大きさです。
    let viewpoint: GlassesViewpoint
    /// 画面の大きさ（画素）です。映像の中央と同じ細かさになります。
    let size: SIMD2<Double>
    /// 映像の升目（``LensMesh``）の角に写る、画面の中の位置です。左上を(0, 0)、右下を(1, 1)とします。
    let places: [SIMD2<Float>]

    /// - Parameters:
    ///   - camera: 映像を撮るカメラです。
    ///   - width: 映像の幅（画素）です。
    ///   - height: 映像の高さ（画素）です。
    init(camera: GlassesViewpoint, width: Int, height: Int) {
        let directions = LensMesh.directions(through: camera.lens)
        let low = directions.reduce(directions[0], simd_min)
        let high = directions.reduce(directions[0], simd_max)
        let density = (camera.lens.focalLength * [Double(width), Double(height)]).max()
        size = ((high - low) * density).rounded(.up)
        let lens = LensModel(focalLength: density / size, center: -low * density / size)
        viewpoint = GlassesViewpoint(position: camera.position, orientation: camera.orientation, lens: lens)
        places = directions.map { SIMD2<Float>(lens.projected($0)) }
    }
}
