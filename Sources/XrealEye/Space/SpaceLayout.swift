/// 画面の大きさと見せ方から決まる、1回分の画像の枚数、視点、大きさです。
struct SpaceLayout: Equatable {
    let viewpoints: [GlassesViewpoint]
    /// 1枚の画像の大きさです。
    let width: Int
    let height: Int

    /// - Parameters:
    ///   - width: 画面全体の幅（画素）です。
    ///   - height: 画面の高さ（画素）です。
    init(displayMode: GlassesDisplayMode, calibration: GlassesCalibration, width: Int, height: Int) {
        switch displayMode {
        case .mono:
            viewpoints = [calibration.centerEye.fitting(aspectRatio: Double(width) / Double(height))]
            (self.width, self.height) = (width, height)
        case .stereo:
            // 片目の画面は、いつでも16:9です。画面の半分が16:9でなければ、16:9の画像を縮めて出します。
            viewpoints = [calibration.leftEye, calibration.rightEye]
            self.width = max(width / 2, (height * 16 + 8) / 9)
            self.height = max(height, (width / 2 * 9 + 15) / 16)
        }
    }
}

extension GlassesViewpoint {
    /// 縦横の比が違う画面での視点です。画面の幅いっぱいに映り、上下に見える範囲だけが変わるものとします。
    fileprivate func fitting(aspectRatio: Double) -> GlassesViewpoint {
        let scale = aspectRatio * 9 / 16
        let lens = LensModel(
            focalLength: lens.focalLength * [1, scale], center: [lens.center.x, 0.5 + (lens.center.y - 0.5) * scale])
        return GlassesViewpoint(position: position, orientation: orientation, lens: lens)
    }
}
