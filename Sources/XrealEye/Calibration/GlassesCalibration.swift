import simd

/// メガネごとに工場で測った、左右の目とEyeのカメラの位置と向きと視野です。
///
/// ``GlassesControl/calibration()`` で読み取ります。
public struct GlassesCalibration: Equatable, Sendable {
    /// 左目です。
    public let leftEye: GlassesViewpoint
    /// 右目です。
    public let rightEye: GlassesViewpoint
    /// Eyeのカメラです。Eyeを取り付けていなければ `nil` です。
    public let camera: GlassesViewpoint?

    /// 両目の真ん中です。両目に同じ画面を見せるとき（``GlassesDisplayMode/mono``）に使います。
    public var centerEye: GlassesViewpoint {
        GlassesViewpoint(
            position: (leftEye.position + rightEye.position) / 2,
            orientation: simd_slerp(leftEye.orientation, rightEye.orientation, 0.5),
            lens: LensModel(
                focalLength: (leftEye.lens.focalLength + rightEye.lens.focalLength) / 2,
                center: (leftEye.lens.center + rightEye.lens.center) / 2))
    }

    /// 代表の値です。メガネをつながずに、プレビューや試験で使います。
    ///
    /// 公開資料に記録された1SとEyeの値を、左右対称に丸めたものです。メガネごとの違いは入っていません。
    public static let typical = GlassesCalibration(
        leftEye: typicalEye(side: -1), rightEye: typicalEye(side: 1), camera: typicalCamera)

    /// 代表のカメラです。
    static let typicalCamera = GlassesViewpoint(
        position: [0, 0.0075, -0.03], orientation: HeadPose.front.orientation,
        lens: LensModel(focalLength: [0.475, 0.844], center: [0.5, 0.5], radial: [-0.055, 0.07, -0.034]))

    /// 左右の画面は64 mm離れ、少し内側を向いて、約4 m先で重なります。
    ///
    /// - Parameter side: 左なら-1、右なら1です。
    private static func typicalEye(side: Float) -> GlassesViewpoint {
        GlassesViewpoint(
            position: [side * 0.032, 0, 0], orientation: simd_quatf(angle: side * 0.0077, axis: [0, 1, 0]),
            lens: LensModel(focalLength: [1.297, 2.283], center: [0.5, 0.5]))
    }
}
