import CoreGraphics
import simd
@testable import XrealEye

extension SimulatedPicture {
    /// ``sheet(at:)`` の色です。
    static let sheetColor = PixelColor(red: 40, green: 200, blue: 40)

    /// 1色に塗った画像を、利用者に向けて置きます。
    static func sheet(at place: SIMD3<Float>) throws -> SimulatedPicture {
        let image = try Poster.image(width: 64, height: 1) { context in
            context.setFillColor(sheetColor.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return try SimulatedPicture(position: place, width: 0.2, image: image)
    }

    /// ``sheet(at:)`` で置いた画像が、カメラから見えるはずの場所に写っているかどうかです。画像のすぐ内側と、すぐ外側を調べます。
    func isShown(in frame: EyeFrame, for head: HeadPose) -> Bool {
        let facing = simd_quatf.facingViewer(from: position)
        func hasColor(_ x: Float, _ y: Float) -> Bool? {
            GlassesCalibration.typicalCamera.point(of: position + facing.act([x, y, 0]), for: head).flatMap {
                PixelProbe.color(in: frame.pixelBuffer, x: Int($0.x * 1280), y: Int((1 - $0.y) * 720))
            }?.isClose(to: Self.sheetColor, tolerance: 2)
        }
        let sides: [(Float, Float)] = [(1, 0), (-1, 0), (0, 1), (0, -1)]
        return sides.allSatisfy { hasColor($0.0 * 0.09, $0.1 * 0.09) == true && hasColor($0.0 * 0.11, $0.1 * 0.11) == false }
    }
}
