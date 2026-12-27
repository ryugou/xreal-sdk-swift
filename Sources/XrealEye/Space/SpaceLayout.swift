import Foundation
import simd

/// 画面の視点と大きさから決まる、1回分の画像の枚数、視点、大きさです。
struct SpaceLayout: Equatable {
    /// 画面の上下左右に、余分に描く角度（rad）です。描いた後に頭が動いた分だけずらして出しても、画面の端が欠けにくくなります。
    private static let margin = 1.5 * Double.pi / 180
    /// 描く範囲の、正面からの角度（rad）の上限です。90度に近いほど、画像は限りなく大きくなります。極端に縦長の画面でこれより外側になるところは、黒いままです。
    private static let widestAngle = 85 * Double.pi / 180

    /// 画面に並べる順の、画面の視点です。
    let screens: [GlassesViewpoint]
    /// 画像を描く視点です。画面より広い範囲が写ります。縦と横の画素は、同じ大きさです。
    let viewpoints: [GlassesViewpoint]
    /// 1枚の画像の大きさです。
    let width: Int
    let height: Int

    /// メガネの画面に出す画像です。
    ///
    /// - Parameters:
    ///   - width: 画面全体の幅（画素）です。
    ///   - height: 画面の高さ（画素）です。
    init(displayMode: GlassesDisplayMode, calibration: GlassesCalibration, width: Int, height: Int) {
        let whole = SIMD2(Double(width), Double(height))
        let screens: [GlassesViewpoint]
        let screen: SIMD2<Double>
        switch displayMode {
        case .mono:
            screens = [calibration.centerEye.fitting(aspectRatio: whole.x / whole.y)]
            screen = whole
        case .stereo:
            // 片目の画面は、いつでも16:9です。画面の半分が16:9でなければ、16:9の画像を縮めて出します。
            screens = [calibration.leftEye, calibration.rightEye]
            screen = simd_max([whole.x / 2, whole.y], [whole.y * 16 / 9, whole.x / 2 * 9 / 16])
        }
        self.init(screens: screens, size: screen)
    }

    /// - Parameter size: 1つの画面の大きさ（画素）です。
    init(screens: [GlassesViewpoint], size: SIMD2<Double>) {
        // 前へ1進む間に見える幅を、何画素で描くかです。画面より粗くならないようにします。
        let densities = screens.map { ($0.lens.focalLength * size).max() }
        let corners = screens.map { $0.lens.corners(widenedBy: Self.margin, upTo: Self.widestAngle) }
        let size = zip(corners, densities).map { ($0.bottomRight - $0.topLeft) * $1 }.reduce(.zero, simd_max).rounded(.up)
        self.screens = screens
        viewpoints = zip(screens, zip(corners, densities)).map { screen, area in
            let (corners, density) = area
            let focalLength = density / size
            let middle = (corners.topLeft + corners.bottomRight) / 2
            return screen.seen(through: LensModel(focalLength: focalLength, center: 0.5 - middle * focalLength))
        }
        (self.width, self.height) = (Int(size.x), Int(size.y))
    }
}

extension GlassesViewpoint {
    /// 縦横の比が違う画面での視点です。画面の幅いっぱいに映り、上下に見える範囲だけが変わるものとします。
    fileprivate func fitting(aspectRatio: Double) -> GlassesViewpoint {
        let scale = aspectRatio * 9 / 16
        return seen(through: LensModel(
            focalLength: lens.focalLength * [1, scale], center: [lens.center.x, 0.5 + (lens.center.y - 0.5) * scale]))
    }

    fileprivate func seen(through lens: LensModel) -> GlassesViewpoint {
        GlassesViewpoint(position: position, orientation: orientation, lens: lens)
    }
}

extension LensModel {
    /// 画像の左上と右下を、それぞれ外側へ `margin`（rad）広げた方向です。正面から `limit`（rad）までに収めます。ゆがみは考えません。
    fileprivate func corners(
        widenedBy margin: Double, upTo limit: Double
    ) -> (topLeft: SIMD2<Double>, bottomRight: SIMD2<Double>) {
        func turned(_ direction: SIMD2<Double>, by angle: Double) -> SIMD2<Double> {
            func turned(_ slope: Double) -> Double { tan(min(max(atan(slope) + angle, -limit), limit)) }
            return [turned(direction.x), turned(direction.y)]
        }
        return (turned(-center / focalLength, by: -margin), turned((1 - center) / focalLength, by: margin))
    }
}
