import simd
@testable import XrealEye

/// 現実に置いた手です。カメラの映像の中で、関節が見えるところを求めます。
struct SyntheticHand: Sendable {
    /// 指の曲げ方です。親指から順に、付け根の曲げ、付け根の開き、次の関節の曲げ、先に近い関節の曲げを並べます。単位は度です。
    struct Shape: Sendable {
        var angles: [Double]

        static let open = Shape(angles: [15, 50, 8, 5, 8, 8, 8, 5, 5, 0, 8, 5, 8, -6, 8, 5, 10, -14, 10, 6])
        static let relaxed = Shape(angles: [28, 38, 15, 15, 20, 4, 25, 15, 20, 0, 25, 15, 20, -4, 25, 15, 20, -10, 25, 15])
        static let pointing = Shape(angles: [45, 20, 30, 35, 5, 0, 8, 4, 70, 0, 90, 50, 75, -3, 92, 52, 75, -6, 90, 50])
        static let pinching = Shape(angles: [22, 29, 29, 30, 29, -1, 58, 34, 25, 0, 30, 18, 22, -4, 28, 16, 20, -10, 25, 15])

        /// もう1つの形へ、`share` の割合だけ近づけた形です。
        func mixed(with other: Shape, _ share: Double) -> Shape {
            Shape(angles: zip(angles, other.angles).map { $0 + ($1 - $0) * share })
        }
    }

    var isLeft = false
    /// 手首の関節の場所です。
    var wrist: SIMD3<Float> = [0.1, -0.1, -0.35]
    /// 手のひらの向きです。指の先がZの逆、手の甲がYです。
    var orientation = Self.raised
    var shape = Shape.relaxed
    /// 手首のしわから中指の先までの長さです。
    var length: Float = 0.178

    /// 手の甲を顔に向けて、指を上へ伸ばした向きです。
    static let raised = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])

    /// 左右に `gap` ずつ離し、`depth` だけ前に置いた両手です。
    static func pair(apart gap: Float, depth: Float = 0.35) -> (left: SyntheticHand, right: SyntheticHand) {
        (SyntheticHand(isLeft: true, wrist: [-gap, -0.1, -depth]), SyntheticHand(wrist: [gap, -0.1, -depth]))
    }

    private var joints: [HandModel.Joint] { HandModel.joints(shape.angles.map { $0 * .pi / 180 }, isLeft: isLeft) }

    private func place(of point: SIMD3<Double>) -> SIMD3<Float> {
        wrist + orientation.act(SIMD3<Float>(point) * length / Float(HandModel.length))
    }

    func position(of joint: HandJoint) -> SIMD3<Float> { place(of: joints[joint.index].position) }

    /// 関節が映像の中で見えるところです。映像の外の関節は、確かさを0にします。
    ///
    /// - Parameter guess: 映像から判定した左右です。左手なら `true` です。
    func sighting(from camera: GlassesViewpoint, for head: HeadPose = .front, guess: Bool? = nil) -> HandFinder.Sighting {
        let joints = joints
        var sight = HandSight(directions: [], confidences: [])
        for joint in HandSight.joints {
            // 手首と親指の付け根では、点が関節より指の先の側に付きます。
            let ahead: Double = switch joint {
            case .wrist: 11
            case .thumbMetacarpal: 7
            default: 0
            }
            let bone = joints[joint.index]
            let point = camera.point(of: place(of: bone.position + bone.forward * ahead), for: head)
            sight.directions.append(point.map { camera.lens.direction(at: [$0.x, 1 - $0.y]) } ?? .zero)
            sight.confidences.append(point == nil ? 0 : 1)
        }
        return HandFinder.Sighting(sight: sight, isLeft: guess)
    }
}
