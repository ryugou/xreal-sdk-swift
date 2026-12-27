import simd
import Testing
@testable import XrealEye

/// 1コマに写った関節に、手の骨組みを重ねられることを確かめます。
///
/// 計算が続くため、ほかの試験を待たせないように、1つずつ動かします。
@Suite(.serialized) struct HandFitterTests {
    /// 位置と向きの計算の誤りに気づけるように、傾けて取り付けたカメラです。
    private static let camera = PosterCamera.small.viewpoint

    /// 骨組みを重ねた結果です。`change` で、見え方を変えられます。
    private static func fitted(_ hand: SyntheticHand, change: (inout HandSight) -> Void = { _ in }) throws -> HandPlacement {
        var sight = hand.sighting(from: camera).sight
        try #require(sight.confidences.allSatisfy { $0 > 0 })
        change(&sight)
        return HandFitter(sight: sight).fitted(isLeft: hand.isLeft, scale: Double(hand.length) / HandModel.length).placement
    }

    /// すべての関節が、骨組みのとおりに写った映像です。
    ///
    /// - Parameter confidence: 関節の番号を渡すと、見え方の確かさを返します。
    private static func sight(of hand: HandPlacement, confidence: (Int) -> Double = { _ in 1 }) -> HandSight {
        HandSight(directions: hand.landmarks.map { SIMD2($0.x, $0.y) / $0.z }, confidences: hand.landmarks.indices.map(confidence))
    }

    private static func found(_ placement: HandPlacement) -> TrackedHand {
        TrackedHand(placement, isPinching: false, from: CameraSight(of: camera, for: .front))
    }

    /// 奥へ傾けた手と手前へ傾けた手は、1台のカメラでは、よく似て見えます。
    ///
    /// 前の6つは、正面を向いた手だけから合わせ始めると、向きを大きくまちがえる手です。奥と手前の、どちらかだけを加えても、半分はまちがえます。後の2つは、甲と手のひらを逆に見て合わせ始めると、まちがえる手です。
    @Test func 奥や手前に傾けた手の向きが分かる() {
        func turned(_ angle: Double, _ axis: SIMD3<Double>) -> simd_quatd { simd_quatd(angle: angle * .pi / 180, axis: axis) }
        for (lean, turn, roll, isLeft) in [
            (-80.0, -150.0, 20.0, false), (-75, 180, -40, true), (-70, 180, -20, true),
            (70, 150, 0, false), (75, 180, 0, true), (80, -30, 0, true), (75, 30, -20, false), (80, -150, 40, true),
        ] {
            let raised = HandModel.Joint(forward: [0, -1, 0], back: [0, 0, -1]).orientation
            let hand = HandPlacement(
                position: [0.1, 0.12, 0.38], orientation: turned(lean, [1, 0, 0]) * turned(roll, [0, 0, 1]) * turned(turn, [0, 1, 0]) * raised,
                shape: HandShape(SyntheticHand.Shape.open.angles.map { $0 * .pi / 180 }, isLeft: isLeft), scale: 1e-3)
            let found = HandFitter(sight: Self.sight(of: hand)).fitted(isLeft: isLeft, scale: hand.scale).placement
            #expect(simd_length((found.orientation.inverse * hand.orientation).imag) < 0.05)
        }
    }

    /// 変わり方の式がずれていても、繰り返して直せば同じ答えに近づくため、ほかの試験では気づけません。
    @Test func 少しずれた手は5回直すだけでぴったり重なる() {
        let hand = HandPlacement(
            position: [0.1, 0.12, 0.38], orientation: simd_quatd(rotationVector: [0.9, 0.5, -0.4]),
            shape: HandShape(HandModel.rest, isLeft: false), scale: 1e-3)
        var start = hand
        start.orientation = simd_quatd(rotationVector: [0.02, -0.02, 0.02]) * hand.orientation
        start.position += [0.004, -0.003, 0.01]
        let sight = Self.sight(of: hand) { $0 % 2 == 0 ? 1 : 0.3 }
        let found = HandFitter(sight: sight).fitted(from: start, steps: 5, bendsJoints: false).placement
        for (place, expected) in zip(found.landmarks, hand.landmarks) { #expect(simd_distance(place, expected) < 1e-9) }
    }

    @Test func 一部の関節を見まちがえてもほかの関節の場所は変わらない() throws {
        for joint in [HandJoint.indexTip, .wrist, .littleProximal] {
            let hand = SyntheticHand()
            let found = Self.found(try Self.fitted(hand) { sight in
                sight.directions[HandSight.joints.firstIndex(of: joint)!] += [0.1, -0.05]
            })
            for other in HandJoint.allCases where other != joint {
                #expect(simd_distance(found.position(of: other), hand.position(of: other)) < 0.006)
            }
        }
    }

    @Test func 指が反りすぎて見えても動かせる範囲に収める() throws {
        // 横から見た手の、人差し指の真ん中の関節を、手の甲の側へ反らせます。
        var hand = SyntheticHand(orientation: simd_quatf(angle: .pi / 2, axis: [0, 1, 0]) * SyntheticHand.raised, shape: .open)
        hand.shape.angles[6] = -60
        let angles = try Self.fitted(hand).shape.angles
        for (index, angle) in angles.enumerated() {
            #expect(angle > HandModel.lowest[index] - 0.1)
            #expect(angle < HandModel.highest[index] + 0.1)
        }
    }
}
