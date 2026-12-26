import Foundation
import simd
import Testing
@testable import XrealEye

/// 試験用の校正値の記録です。メガネが返すものと同じ欄があり、値は公開資料にある実測値を丸めています。個体番号は架空です。
enum TestCalibration {
    /// Eyeを取り付けたOneシリーズの値です。1Sと違い、センサーが画面に対して上下に約35度傾いているため、向きの読み違いに気づけます。
    static let record = """
    {
      "FSN": "TEST-0000", "glasses_version": 8, "last_modified_time": "2026-01-02 03:04:05",
      "IMU": {"num_of_imus": 1},
      "RGB_camera": {"num_of_cameras": 1, "device_1": {
        "camera_model": "radial", "fc": [957.3, 957.4], "cc": [1010.1, 758.8], "resolution": [2016, 1512],
        "kc": [-0.0553, 0.0705, 0.0013, 0.0004, -0.0343], "rolling_shutter_time": 0.00179}},
      "SLAM_camera": {"num_of_cameras": 1, "device_1": {
        "camera_model": "radial", "fc": [239.3, 239.3], "cc": [252.5, 189.7], "resolution": [504.0, 378.0],
        "kc": [-0.0553, 0.0705, 0.0013, 0.0004, -0.0343], "rolling_shutter_time": 0.00179,
        "imu_p_cam": [-0.0249, 0.0159, -0.0030], "imu_q_cam": [0.3010, 0.0057, 0.0068, 0.9536]}},
      "display": {
        "num_of_displays": 2, "resolution": [1920, 1080], "target_type": "IMU",
        "k_left_display": [2184.2, 0, 982.2, 0, 2213.6, 534.4, 0, 0, 1],
        "k_right_display": [2184.3, 0, 963.9, 0, 2219.7, 540.9, 0, 0, 1],
        "target_p_left_display": [-0.0595, 0.0048, -0.0286], "target_q_left_display": [-0.3049, 0.0050, -0.0022, 0.9524],
        "target_p_right_display": [0.0093, 0.0046, -0.0290], "target_q_right_display": [-0.3073, -0.0007, 0.0011, 0.9516]},
      "display_distortion": {"left_display": {"type": 1, "data": [0]}, "right_display": {"type": 1, "data": [0]}}
    }
    """

    /// 最初に見つかった1か所だけを書き換えた記録です。
    static func record(replacing old: String, with new: String) throws -> String {
        let range = try #require(record.range(of: old), "書き換える場所がありません: \(old)")
        return record.replacingCharacters(in: range, with: new)
    }

    /// 1Sと同じ約220 KBの記録です。
    static func fullSize() throws -> String {
        let grid = Array(repeating: "12345", count: 31_000).joined(separator: ", ")
        return try record(replacing: "\"data\": [0]", with: "\"data\": [\(grid)]")
    }
}

extension GlassesCalibration {
    /// 左右の目とカメラの視点が、位置も向きも視野も違う値です。
    static let uneven = GlassesCalibration(
        leftEye: GlassesViewpoint(
            position: [-0.03, 0.001, 0], orientation: simd_quatf(angle: -0.03, axis: [0, 1, 0]),
            lens: LensModel(focalLength: [1.3, 2.4], center: [0.51, 0.42])),
        rightEye: GlassesViewpoint(
            position: [0.034, -0.001, 0], orientation: simd_quatf(angle: 0.02, axis: simd_normalize([1, 1, 0])),
            lens: LensModel(focalLength: [1.33, 2.26], center: [0.49, 0.45])),
        camera: GlassesViewpoint(
            position: [0.012, 0.02, -0.03], orientation: simd_quatf(angle: 0.08, axis: simd_normalize([1, -0.6, 0.4])),
            lens: LensModel(
                focalLength: [0.475, 0.85], center: [0.52, 0.47], radial: [-0.055, 0.07, -0.034], tangential: [0.002, -0.001])))
}
