import simd
import Testing
@testable import XrealEye

/// 手の骨組みの形を確かめます。
struct HandModelTests {
    private static let shapes = [SyntheticHand.Shape.open, .relaxed, .pointing, .pinching]

    private static func joints(_ shape: SyntheticHand.Shape, isLeft: Bool = false) -> [HandModel.Joint] {
        HandModel.joints(shape.angles.map { $0 * .pi / 180 }, isLeft: isLeft)
    }

    /// 親指から順に並べた、指ごとの関節です。
    private static let digits: [[HandJoint]] = [
        [.thumbMetacarpal, .thumbProximal, .thumbDistal, .thumbTip],
        [.indexMetacarpal, .indexProximal, .indexIntermediate, .indexDistal, .indexTip],
        [.middleMetacarpal, .middleProximal, .middleIntermediate, .middleDistal, .middleTip],
        [.ringMetacarpal, .ringProximal, .ringIntermediate, .ringDistal, .ringTip],
        [.littleMetacarpal, .littleProximal, .littleIntermediate, .littleDistal, .littleTip],
    ]

    @Test func 関節は手首と手のひらと5本の指の26か所にある() {
        #expect(HandJoint.allCases.count == 26)
        #expect(HandJoint.allCases == [.wrist, .palm] + Self.digits.joined())
        #expect(Self.joints(.relaxed).count == 26)
        #expect(HandJoint.allCases.map(\.index) == Array(0..<26))
    }

    @Test(arguments: shapes) func 骨の長さは曲げても変わらず向きは次の関節を指す(shape: SyntheticHand.Shape) {
        let (joints, straight) = (Self.joints(shape), Self.joints(.open))
        for (first, second) in Self.digits.flatMap({ zip($0, $0.dropFirst()) }) {
            let bone = joints[second.index].position - joints[first.index].position
            #expect(abs(simd_length(bone) - simd_distance(straight[second.index].position, straight[first.index].position)) < 1e-9)
            #expect(simd_distance(simd_normalize(bone), joints[first.index].forward) < 1e-9)
        }
        for joint in joints {
            // 向きは、指の先がZの逆、甲と爪の側がYです。
            #expect(simd_distance(joint.orientation.act([0, 0, -1]), joint.forward) < 1e-9)
            #expect(simd_distance(joint.orientation.act([0, 1, 0]), joint.back) < 1e-9)
        }
    }

    @Test func 手首の関節から中指の先までの骨の長さはしわからの長さより長い() {
        let joints = Self.joints(SyntheticHand.Shape(angles: .init(repeating: 0, count: 20)))
        let reach = simd_distance(joints[HandJoint.middleTip.index].position, .zero)
        #expect(abs(reach - 194) < 0.1)
        #expect(HandModel.length == 187.5)
    }

    @Test func 曲げると指の先は手のひらの側へ動く() {
        let straight = SyntheticHand.Shape(angles: .init(repeating: 0, count: 20))
        for digit in 1...4 {
            var bent = straight
            bent.angles[digit * 4] = 60
            let (from, to) = (Self.joints(straight), Self.joints(bent))
            let tip = Self.digits[digit].last!.index
            #expect(to[tip].position.y < from[tip].position.y - 50)
        }
        // 親指は、曲げるとほかの指の側へ動きます。
        var bent = straight
        bent.angles[2] = 60
        #expect(Self.joints(bent)[HandJoint.thumbTip.index].position.x > Self.joints(straight)[HandJoint.thumbTip.index].position.x + 20)
    }

    @Test func 右手の親指は甲から見て左にあり左手は裏返しになる() {
        let (right, left) = (Self.joints(.open), Self.joints(.open, isLeft: true))
        #expect(right[HandJoint.thumbTip.index].position.x < right[HandJoint.littleTip.index].position.x)
        for (right, left) in zip(right, left) {
            #expect(left.position == [-right.position.x, right.position.y, right.position.z])
            #expect(left.forward == [-right.forward.x, right.forward.y, right.forward.z])
            #expect(left.back == [-right.back.x, right.back.y, right.back.z])
        }
    }
}
