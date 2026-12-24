import simd
import Testing
@testable import XrealEye

/// Core Motionが求めたiPhoneの向きを、頭の向きと同じ座標に直すことを確かめます。
struct PhonePoseTests {
    /// iPhoneの持ち方です。
    ///
    /// 角度の単位は度です。上の端を左に向け、上に上げ、左の端が下がるように傾けた分を表します。
    struct Grip: CustomTestStringConvertible {
        var left = 0.0
        var up = 0.0
        var tilted = 0.0

        var testDescription: String { "左へ\(left)度、上へ\(up)度、左下がりに\(tilted)度" }

        /// Core Motionの四元数です。画面を上に、上の端を基準のYに向けて水平に置いたときが、回さない向きです。
        var attitude: simd_quatd {
            simd_quatd(angle: degrees(left), axis: [0, 0, 1]) * simd_quatd(angle: degrees(up), axis: [1, 0, 0])
                * simd_quatd(angle: degrees(-tilted), axis: [0, 1, 0])
        }

        /// 直した向きです。
        var phone: simd_quatd { simd_quatd(real: attitude.real, imag: attitude.imag.turnedFromCoreMotion) }

        /// 向いている方向です。左右の角度は `heading` から数えます。
        func direction(from heading: Double = 0) -> SIMD3<Float> {
            let left = degrees(left - heading)
            return SIMD3<Float>(SIMD3(-sin(left) * cos(degrees(up)), sin(degrees(up)), -cos(left) * cos(degrees(up))))
        }
    }

    private static let grips = [
        Grip(), Grip(left: 30), Grip(up: 40), Grip(up: -35), Grip(tilted: 60), Grip(left: 170, up: 25, tilted: -20),
        Grip(left: -100, up: -50, tilted: 100),
    ]

    @Test(arguments: grips)
    func 最初に向けていた方を正面とし上下の向きはそのまま使う(grip: Grip) {
        var aim = PhoneAim()
        #expect(simd_distance(aim.pose(of: grip.phone).direction, grip.direction(from: grip.left)) < 1e-6)
        // 続けて向きを変えると、変えた分だけ動きます。
        let next = Grip(left: grip.left + 20, up: 10, tilted: 5)
        #expect(simd_distance(aim.pose(of: next.phone).direction, next.direction(from: grip.left)) < 1e-6)
    }

    @Test(arguments: grips)
    func 重力の向きと合う(grip: Grip) {
        var aim = PhoneAim()
        let orientation = aim.pose(of: grip.phone).orientation
        // iPhoneの座標での重力の向きです。右の端、上の端、画面が、それぞれどれだけ下を向いているかを表します。
        let gravity = SIMD3<Float>(grip.attitude.inverse.act([0, 0, -1]))
        #expect(abs(orientation.act([1, 0, 0]).y + gravity.x) < 1e-6)
        #expect(abs(orientation.act([0, 0, -1]).y + gravity.y) < 1e-6)
        #expect(abs(orientation.act([0, 1, 0]).y + gravity.z) < 1e-6)
    }

    @Test func 立てて持っているときは裏のカメラの方を正面とする() {
        for left in [0.0, 75, -160] {
            var aim = PhoneAim()
            let pose = aim.pose(of: Grip(left: left, up: 89.9).phone)
            // 上の端は真上を、裏は正面を向きます。
            #expect(simd_distance(pose.orientation.act([0, -1, 0]), [0, 0, -1]) < 0.01)
        }
    }

    @Test func 左右の向きだけを頭に合わせる() {
        var aim = PhoneAim()
        _ = aim.pose(of: Grip(left: 50, up: 10).phone)
        aim.recenter(Grip(left: 80, up: 20, tilted: 15).phone, to: .turned(left: -30, up: 12, tilted: 8), keepsHorizon: true)
        // 左へ80度のときに、頭の向いている右へ30度を指します。上下の向きは、重力のとおりです。
        for next in [Grip(left: 80, up: 20), Grip(left: 95, up: -10, tilted: 40)] {
            #expect(simd_distance(aim.pose(of: next.phone).direction, next.direction(from: 110)) < 1e-6)
        }
    }

    @Test func 上下の向きと傾きも頭に合わせる() {
        var aim = PhoneAim()
        let head = HeadPose.turned(left: -30, up: 70, tilted: 8)
        let phone = Grip(left: 80, up: 25, tilted: 15).phone
        aim.recenter(phone, to: head, keepsHorizon: false)
        #expect(simd_distance(aim.pose(of: phone).orientation.vector, head.orientation.vector) < 1e-6)
        // その後は、iPhoneから見て左へ回した分だけ、頭から見て左へ動きます。
        let turned = phone * simd_quatd(heading: degrees(10))
        let expected = head.orientation.act(HeadPose.turned(left: 10).direction)
        #expect(simd_distance(aim.pose(of: turned).direction, expected) < 1e-6)
    }
}
