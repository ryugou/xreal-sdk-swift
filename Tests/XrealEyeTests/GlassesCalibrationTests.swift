import CoreGraphics
import Foundation
import simd
import Testing
@testable import XrealEye

/// 工場で測った値の記録の読み方です。
struct GlassesCalibrationTests {
    @Test func 画面とカメラは公開資料の実測どおり同じ方を向きカメラは両目の間の少し上と前にある() throws {
        let calibration = try GlassesCalibration(factoryRecord: TestCalibration.record)
        let camera = try #require(calibration.camera)
        let eyes = calibration.centerEye
        // センサーが傾いているため、画面から見た位置に直して確かめます。
        func seen(_ viewpoint: GlassesViewpoint) -> SIMD3<Float> {
            eyes.orientation.inverse.act(viewpoint.position - eyes.position) * 1000
        }
        #expect(simd_distance(seen(calibration.leftEye), [-34.4, 0, 0]) < 0.1)
        #expect(simd_distance(seen(calibration.rightEye), [34.4, 0, 0]) < 0.1)
        #expect(simd_distance(seen(camera), [0.1, 5.9, -27.5]) < 0.1)
        #expect(simd_length(eyes.position) < 1e-6)
        #expect(eyes.angle(to: camera) < degrees(1.5))
        #expect(abs(calibration.leftEye.angle(to: calibration.rightEye) - degrees(0.81)) < degrees(0.01))
        // センサーの向きから見て、画面は約35度下を向いています。
        let forward = eyes.orientation.act([0, 0, -1])
        #expect(abs(Double(asin(forward.y)) + degrees(35.65)) < degrees(0.05))
    }

    /// 位置は、同じ値からOpenCVの式で別に計算したものです。
    @Test(arguments: [
        (SIMD3<Float>(0, 0, -1), CGPoint(x: 0.501042, y: 0.497531)), (SIMD3<Float>(0.6, 0.3, -1), CGPoint(x: 0.782039, y: 0.746763)),
        (SIMD3<Float>(-0.9, -0.4, -1), CGPoint(x: 0.081677, y: 0.164936)), (SIMD3<Float>(1, -0.55, -1), CGPoint(x: 0.963800, y: 0.043821)),
    ])
    func カメラの視野とゆがみから映像の中の位置を求める(direction: SIMD3<Float>, expected: CGPoint) throws {
        let camera = try #require(try GlassesCalibration(factoryRecord: TestCalibration.record).camera)
        #expect(camera.point(toward: direction).isClose(to: expected))
    }

    @Test(arguments: [(1080, 0.505185, 0.710148), (1200, 0.560741, 0.765704)])
    func 画面の中の位置は上下中央の16対9の範囲で求める(rows: Int, center: Double, upper: Double) throws {
        let record = try TestCalibration.record(replacing: "\"resolution\": [1920, 1080]", with: "\"resolution\": [1920, \(rows)]")
        let left = try GlassesCalibration(factoryRecord: record).leftEye
        #expect(left.point(toward: [0, 0, -1]).isClose(to: CGPoint(x: 0.511562, y: center)))
        #expect(left.point(toward: [0.2, 0.1, -1]).isClose(to: CGPoint(x: 0.739083, y: upper)))
    }

    @Test(arguments: [
        ("\"num_of_cameras\": 1, \"device_1\"", "\"num_of_cameras\": 0, \"unused\""), ("\"RGB_camera\"", "\"unused\""),
    ])
    func Eyeがなければカメラの値だけがない(old: String, new: String) throws {
        let calibration = try GlassesCalibration(factoryRecord: TestCalibration.record(replacing: old, with: new))
        #expect(calibration.camera == nil)
        #expect(try calibration.leftEye == GlassesCalibration(factoryRecord: TestCalibration.record).leftEye)
    }

    @Test(arguments: [
        ("display", "\"display\":", "\"displays\":"), // 欄がありません。
        ("display.target_type", "\"IMU\",", "\"SLAM\","), // 位置と向きの基準が違います。
        ("RGB_camera.device_1.camera_model", "\"radial\"", "\"fisheye\""), // ゆがみの決まりが違います。
        ("SLAM_camera.device_1", "\"SLAM_camera\"", "\"unused\""), // カメラの位置がありません。
        ("RGB_camera.device_1.fc", "[957.3, 957.4]", "[957.3]"), ("RGB_camera.device_1.fc", "[957.3, 957.4]", "[0, 957.4]"),
        ("RGB_camera.device_1.fc", "[957.3, 957.4]", "[\"957.3\", 957.4]"),
        ("RGB_camera.device_1.cc", "[1010.1, 758.8]", "[1010.1, 758.8, 0]"),
        ("RGB_camera.device_1.cc", "[1010.1, 758.8]", "[2100, 758.8]"), ("RGB_camera.device_1.cc", "[1010.1, 758.8]", "[1010.1, 100]"),
        ("RGB_camera.device_1.resolution", "[2016, 1512]", "[2016, 1000]"),
        ("RGB_camera.device_1.resolution", "[2016, 1512]", "[0, 0]"), ("RGB_camera.device_1.resolution", "[2016, 1512]", "[2016]"),
        ("RGB_camera.device_1.kc", "[-0.0553, 0.0705", "[-5.53, 0.0705"), ("RGB_camera.device_1.kc", "[-0.0553, 0.0705", "[0.0705"),
        // レンズの中心がずれて、反対側の隅でだけ、位置と方向を行き来できません。
        ("RGB_camera.device_1.kc", "[1010.1, 758.8]", "[947.5, 722]"), ("RGB_camera.device_1.kc", "[1010.1, 758.8]", "[1068.5, 722]"),
        ("RGB_camera.device_1.kc", "[1010.1, 758.8]", "[947.5, 790]"), ("RGB_camera.device_1.kc", "[1010.1, 758.8]", "[1068.5, 790]"),
        ("SLAM_camera.device_1.imu_p_cam", "[-0.0249, 0.0159, -0.0030]", "[-0.0249, 0.0159]"),
        ("SLAM_camera.device_1.imu_p_cam", "[-0.0249, 0.0159, -0.0030]", "[-24.9, 15.9, -3.0]"),
        ("SLAM_camera.device_1.imu_q_cam", "[0.3010, 0.0057, 0.0068, 0.9536]", "[0.3010, 0.0057, 0.0068]"),
        ("SLAM_camera.device_1.imu_q_cam", "[0.3010, 0.0057, 0.0068, 0.9536]", "[0, 0, 0, 0]"),
        ("display.k_left_display", "2213.6, 534.4, 0, 0, 1]", "2213.6, 534.4]"),
        ("display.k_left_display", "[2184.2, 0, 982.2,", "[-2184.2, 0, 982.2,"), ("display.k_left_display", "[2184.2, 0, 982.2,", "[2184.2, 0, 2082.2,"),
        ("display.k_left_display", "2213.6, 534.4,", "2213.6, -34.4,"), ("display.resolution", "[1920, 1080]", "[1920, 1000]"),
        ("display.target_p_right_display", "[0.0093, 0.0046, -0.0290]", "[9.3, 4.6, -29.0]"),
        ("display.target_q_right_display", "[-0.3073, -0.0007, 0.0011, 0.9516]", "[-0.3073, -0.0007, 0.0011, 9.516]"),
        ("", "\"display_distortion\": {", ""), // かっこの数が合いません。
    ])
    func 足りない欄やありえない値がある記録は欄の名前を付けて断る(field: String, old: String, new: String) throws {
        let record = try TestCalibration.record(replacing: old, with: new)
        #expect(throws: GlassesControlError.calibrationUnreadable(field: field)) { try GlassesCalibration(factoryRecord: record) }
    }

    @Test func 代表の値は左右対称で両目の視線は約4メートル先で交わる() throws {
        let typical = GlassesCalibration.typical
        let camera = try #require(typical.camera)
        #expect(typical.centerEye.point(of: [0, 0, -4])?.isClose(to: CGPoint(x: 0.5, y: 0.5)) == true)
        #expect(simd_almost_equal_elements(typical.centerEye.transform(), matrix_identity_float4x4, 1e-6))
        for eye in [typical.leftEye, typical.rightEye] {
            #expect(eye.point(of: [0, 0, -4.156])?.isClose(to: CGPoint(x: 0.5, y: 0.5), within: 1e-3) == true)
        }
        #expect(abs(simd_distance(typical.leftEye.position, typical.rightEye.position) - 0.064) < 1e-6)
        // 映像には、画面より広い範囲が写ります。
        #expect(try #require(camera.point(of: [0.38, 0.21, -1])).x < 0.7)
        #expect(typical.leftEye.point(of: [0.45, 0, -1]) == nil)
    }
}

extension GlassesViewpoint {
    /// もう一方の視点との向きの差（rad）です。
    fileprivate func angle(to other: GlassesViewpoint) -> Double {
        simd_quatd(vector: SIMD4<Double>(orientation.vector)).angle(to: simd_quatd(vector: SIMD4<Double>(other.orientation.vector)))
    }

    /// 視点から見た方向が写る位置です。
    fileprivate func point(toward direction: SIMD3<Float>) -> CGPoint? {
        point(of: position + orientation.act(direction))
    }
}

extension CGPoint {
    func isClose(to other: CGPoint, within tolerance: Double = 1e-5) -> Bool {
        hypot(x - other.x, y - other.y) < tolerance
    }
}

extension CGPoint? {
    fileprivate func isClose(to other: CGPoint) -> Bool { self?.isClose(to: other) == true }
}
