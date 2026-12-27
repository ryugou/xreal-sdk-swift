import simd

/// 映像の1コマに写った手です。
struct HandSight: Sendable {
    /// 映像の中で見つける関節です。手のひらの骨の付け根と、手のひらの真ん中は、映像では見分けられません。
    static let joints = HandJoint.allCases.filter { joint in
        switch joint {
        case .palm, .indexMetacarpal, .middleMetacarpal, .ringMetacarpal, .littleMetacarpal: false
        default: true
        }
    }
    /// ``joints`` の中の、指ごとの関節の数です。手首の後に、親指から順に並びます。
    static let jointsPerDigit = 4
    /// 手のひらの、幅に対する長さの割合です。
    private static let palmRatio = 1.3

    /// ``joints`` の順に並べた、関節の見える方向です。前へ1進む間に、右と下へ進む長さで表します。
    var directions: [SIMD2<Double>]
    /// 関節ごとの確かさです。0から1で、0の関節は使いません。
    var confidences: [Double]

    /// ``joints`` に含まれる関節の見える方向です。
    func direction(of joint: HandJoint) -> SIMD2<Double> { directions[Self.joints.firstIndex(of: joint)!] }

    /// 手首から、4本の指の付け根の真ん中までの、見える長さと向きです。
    var palm: SIMD2<Double> {
        [HandJoint.indexProximal, .middleProximal, .ringProximal, .littleProximal].map(direction).reduce(.zero, +) / 4 - direction(of: .wrist)
    }

    /// 小指の付け根から、人差し指の付け根までの、見える長さと向きです。
    var across: SIMD2<Double> { direction(of: .indexProximal) - direction(of: .littleProximal) }

    /// 手のひらの、見える大きさです。手を傾けると、長さと幅のどちらかが短く見えるため、大きいほうから決めます。
    var size: Double { max(simd_length(palm), Self.palmRatio * simd_length(across)) }
}

/// 手の形です。関節の曲げ方から、骨組みの座標での関節の場所を求めておきます。
struct HandShape: Sendable {
    /// 関節の曲げ方です。``HandModel/joints(_:isLeft:)`` の順に並べます。
    let angles: [Double]
    let isLeft: Bool
    /// すべての関節です。`HandJoint.allCases` の順に並べます。
    let joints: [HandModel.Joint]
    /// 映像の中で、``HandSight/joints`` の点が付く場所です。
    let landmarks: [SIMD3<Double>]

    init(_ angles: [Double], isLeft: Bool) {
        let joints = HandModel.joints(angles, isLeft: isLeft)
        (self.angles, self.isLeft, self.joints) = (angles, isLeft, joints)
        landmarks = Self.landmarkShifts.map { index, shift in joints[index].position + joints[index].forward * shift }
    }

    /// 点を付ける関節の番号と、点が関節より指の先の側へずれる長さです。
    ///
    /// Visionの点は、手首と親指の付け根では、骨の端より先に付きます。ずれの長さは、関節の場所が分かっている手の写真と3Dモデルを調べて決めました。
    private static let landmarkShifts: [(index: Int, shift: Double)] = HandSight.joints.map { joint in
        (joint.index, [HandJoint.wrist: 11, .thumbMetacarpal: 7][joint] ?? 0)
    }
}

/// カメラから見た手の場所と向きと、手の形です。
///
/// 座標は、右がX、下がY、奥がZです。
struct HandPlacement: Sendable {
    /// 見える方向を求めるときの、奥行きの下限です。単位はmです。
    private static let leastDepth = 0.02

    /// 手首の場所です。単位はmです。
    var position: SIMD3<Double>
    /// 骨組みの座標を、カメラの座標に直す回転です。
    var orientation: simd_quatd
    var shape: HandShape
    /// 骨組みの1 mmが、この手の何mにあたるかです。
    var scale: Double

    var isLeft: Bool { shape.isLeft }

    /// すべての関節です。`HandJoint.allCases` の順に並べます。場所の単位はmです。
    var joints: [HandModel.Joint] {
        let turn = simd_double3x3(orientation)
        return shape.joints.map { joint in
            HandModel.Joint(position: seen(joint.position, by: turn), forward: turn * joint.forward, back: turn * joint.back)
        }
    }

    /// 映像の中で、``HandSight/joints`` の点が付く場所です。
    var landmarks: [SIMD3<Double>] {
        let turn = simd_double3x3(orientation)
        return shape.landmarks.map { seen($0, by: turn) }
    }

    /// 骨組みの中の場所を、カメラから見た場所に直します。
    ///
    /// - Parameter place: 右手の骨組みでの場所です。左手では、左右を裏返します。
    func place(of place: SIMD3<Double>) -> SIMD3<Double> {
        seen(SIMD3(isLeft ? -place.x : place.x, place.y, place.z), by: simd_double3x3(orientation))
    }

    /// 骨組みの座標での場所を、カメラから見た場所に直します。
    ///
    /// - Parameter turn: ``orientation`` を行列にしたものです。
    private func seen(_ place: SIMD3<Double>, by turn: simd_double3x3) -> SIMD3<Double> { position + turn * (place * scale) }

    /// カメラから見た場所の、見える方向を求めるときの奥行きです。カメラのすぐ近くや後ろの場所でも、方向が決まるようにします。
    static func depth(of place: SIMD3<Double>) -> Double { max(place.z, leastDepth) }

    /// カメラから見た場所の、見える方向です。前へ1進む間に、右と下へ進む長さで表します。
    static func direction(toward place: SIMD3<Double>) -> SIMD2<Double> { SIMD2(place.x, place.y) / depth(of: place) }

    /// 手の甲が、カメラの側に向いているかどうかです。
    var showsBack: Bool { orientation.act([0, 1, 0]).z < 0 }
}
