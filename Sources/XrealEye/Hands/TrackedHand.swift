import Foundation
import simd

/// 映像の中に見つけた手です。
///
/// 場所と向きは、正面を基準にした座標で表します。``GlassesPanel`` と、SceneKitやRealityKitの物体に、そのまま使えます。
public struct TrackedHand: Sendable {
    /// 親指と人差し指の先でつまんでいるかどうかです。
    public let isPinching: Bool
    /// 親指と人差し指でつまむ場所です。単位はmで、原点は両目の真ん中です。
    ///
    /// 手のひらに対して決まった場所なので、指を閉じたり開いたりしても動きません。``GlassesPointer`` に渡すと、手の先にあるものを指せます。
    public let pinchPoint: SIMD3<Float>
    private let joints: [(position: SIMD3<Float>, orientation: simd_quatf)]

    /// - Parameters:
    ///   - placement: カメラから見た手の置かれ方です。
    ///   - sight: 映像を撮ったときのカメラです。
    init(_ placement: HandPlacement, isPinching: Bool, from sight: CameraSight) {
        self.isPinching = isPinching
        pinchPoint = SIMD3(sight.place(at: placement.place(of: HandModel.pinchPoint)))
        joints = placement.joints.map { joint in
            (SIMD3(sight.place(at: joint.position)), simd_quatf((sight.rotation * joint.orientation).normalized))
        }
    }

    /// 関節の場所です。単位はmで、原点は両目の真ん中です。
    public func position(of joint: HandJoint) -> SIMD3<Float> { joints[joint.index].position }

    /// 関節の向きです。指の先がZの逆、手の甲と爪の側がYです。OpenXRと同じです。
    ///
    /// 手のひらを下に向けて前へ伸ばした手では、どの関節の向きも、正面を向いた頭の向きと同じになります。
    public func orientation(of joint: HandJoint) -> simd_quatf { joints[joint.index].orientation }
}

/// 左右の手です。
public struct TrackedHands: Sendable {
    /// 左手です。見えていなければ `nil` です。
    public let left: TrackedHand?
    /// 右手です。見えていなければ `nil` です。
    public let right: TrackedHand?
    /// 渡されたコマを調べられなかった理由です。Visionが報告したもので、調べられていれば `nil` です。
    ///
    /// 調べられない間は、手が写っていないものとして扱います。
    public internal(set) var failure: NSError?
}
