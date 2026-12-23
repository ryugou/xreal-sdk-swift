import simd
import Testing
@testable import XrealEye

/// 頭の向きの表し方を確かめます。
struct HeadTrackingTypesTests {
    @Test func 頭の正面の方向は向きに合わせて変わる() {
        func direction(_ rotation: simd_quatd) -> SIMD3<Double> {
            SIMD3(HeadPose(orientation: simd_quatf(rotation)).direction)
        }
        #expect(simd_distance(direction(.identity), [0, 0, -1]) < 1e-6)
        #expect(simd_distance(direction(simd_quatd(heading: degrees(90))), [-1, 0, 0]) < 1e-6)
        #expect(simd_distance(direction(simd_quatd(angle: degrees(90), axis: [1, 0, 0])), [0, 1, 0]) < 1e-6)
    }
}
