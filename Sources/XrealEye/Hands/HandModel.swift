import simd

/// 手の骨組みです。関節の曲げ方から、関節の場所と向きを求めます。
///
/// 座標は、右手の甲を上にして見下ろしたとき、右がX、甲の側がY、手首の側がZです。原点は手首の関節です。左手は、Xを逆にします。長さの単位はmmです。
enum HandModel {
    /// 手首のしわから中指の先までの長さです。
    ///
    /// 手首の関節から中指の先までは194 mmです。しわまでの6.5 mmは、産業技術総合研究所の「AIST日本人の手の寸法データ」の、2通りの測り方の平均（L01の184.2 mmとL02の178.0 mm）の比から決めました。
    static let length = 187.5
    /// 手首の関節から、4本の指の付け根の真ん中までの長さです。
    static let palmLength = 85.0
    /// 親指と人差し指の先でつまむ場所です。手の3Dモデルで決めました。
    static let pinchPoint = SIMD3<Double>(-25, -62, -112)

    static let digitCount = 5
    /// 指ごとの角度の数です。
    static let anglesPerDigit = 4
    static let angleCount = digitCount * anglesPerDigit

    /// 関節の場所と、そこから先の骨の向きです。
    struct Joint {
        var position = SIMD3<Double>.zero
        /// 指の先へ向かう方向です。
        var forward = SIMD3<Double>(0, 0, -1)
        /// 手の甲や爪の側へ向かう方向です。
        var back = SIMD3<Double>(0, 1, 0)

        /// OpenXRの決まりに合わせた向きです。指の先がZの逆、手の甲がYです。
        var orientation: simd_quatd { simd_quatd(simd_double3x3(simd_cross(back, -forward), back, -forward)) }
    }

    private struct Digit {
        /// 手のひらの骨の、手首に近い端です。親指では `root` と同じです。
        var base: SIMD3<Double>
        /// 最初に曲がる関節です。
        var root: SIMD3<Double>
        /// `root` から指の先までの、関節の間の長さです。
        var bones: SIMD3<Double>
        /// 曲げる面の傾き（度）です。傾けると、曲げたときに指の先が集まります。
        var roll: Double
    }

    /// 親指から順に並べた指です。
    ///
    /// 骨の長さは、成人の手のX線写真で測った平均（Tohoku J. Exp. Med. 185(3): 209-216、表5の男性）に、関節のすき間の2.5 mmと、指の先の肉の4 mmを足したものです。関節の並びは、手の幅と長さに合わせた目安です。
    private static let digits = [
        Digit(base: [-20, -6, -24], root: [-20, -6, -24], bones: [48.5, 33.5, 27], roll: 0),
        Digit(base: [-13, 2, -19.9], root: [-27, 1, -89], bones: [43.5, 26.5, 22], roll: 5),
        Digit(base: [-2, 3, -24.5], root: [-3, 3, -91], bones: [48.5, 31.5, 23], roll: 0),
        Digit(base: [8, 2, -25.3], root: [18, 1, -85], bones: [45.5, 30.5, 23], roll: -5),
        Digit(base: [16, -1, -20.6], root: [37, -4, -73], bones: [36.5, 22.5, 21], roll: -12),
    ]

    /// 親指を曲げる向きが、手のひらの面から傾いている角度です。
    private static let thumbTwist = 30 * Double.pi / 180

    /// すべての関節です。`HandJoint.allCases` の順に並べます。
    ///
    /// - Parameter angles: 親指から順に、指ごとに4つの角度を並べます。`root` の曲げ、`root` の開き、次の関節の曲げ、先に近い関節の曲げの順で、単位はラジアンです。
    static func joints(_ angles: [Double], isLeft: Bool) -> [Joint] {
        var joints = [Joint(), Joint(position: (digits[2].base + digits[2].root) / 2)]
        joints.reserveCapacity(HandJoint.allCases.count)
        for (index, digit) in digits.enumerated() {
            let first = index * anglesPerDigit
            let (bend, spread) = (angles[first], angles[first + 1])
            let (along, toward) = index == 0 ? thumbAxes(bend, spread) : fingerAxes(spread, roll: digit.roll)
            if index > 0 {
                let forward = simd_normalize(digit.root - digit.base)
                joints.append(Joint(position: digit.base, forward: forward, back: upright([0, 1, 0], to: forward)))
            }
            var position = digit.root
            // 親指の `root` の曲げは、`along` に入っています。
            var total = index == 0 ? 0 : bend
            for bone in 0..<3 {
                if bone > 0 { total += angles[first + bone + 1] }
                let forward = along * cos(total) + toward * sin(total)
                let back = along * sin(total) - toward * cos(total)
                joints.append(Joint(position: position, forward: forward, back: back))
                position += forward * digit.bones[bone]
                if bone == 2 { joints.append(Joint(position: position, forward: forward, back: back)) }
            }
        }
        return isLeft ? joints.map(\.reflected) : joints
    }

    /// まっすぐ伸ばした指の方向と、曲げるときに向かう方向です。
    private static func fingerAxes(_ spread: Double, roll: Double) -> (along: SIMD3<Double>, toward: SIMD3<Double>) {
        let along = SIMD3(-sin(spread), 0, -cos(spread))
        let tilt = roll * .pi / 180
        return (along, upright([sin(tilt), -cos(tilt), 0], to: along))
    }

    /// 親指の付け根の骨の方向と、その先の関節を曲げるときに向かう方向です。
    private static func thumbAxes(_ bend: Double, _ spread: Double) -> (along: SIMD3<Double>, toward: SIMD3<Double>) {
        let along = SIMD3(-sin(spread) * cos(bend), -sin(bend), -cos(spread) * cos(bend))
        let across = SIMD3(cos(spread), 0, -sin(spread))
        let down = SIMD3(sin(spread) * sin(bend), -cos(bend), cos(spread) * sin(bend))
        return (along, across * cos(thumbTwist) + down * sin(thumbTwist))
    }

    /// `axis` と直角になるように直した方向です。
    private static func upright(_ direction: SIMD3<Double>, to axis: SIMD3<Double>) -> SIMD3<Double> {
        simd_normalize(direction - axis * simd_dot(direction, axis))
    }

    /// 力を抜いたときの角度です。並びは ``joints(_:isLeft:)`` と同じで、下の3つも同じです。
    static let rest = radians([[28, 38, 15, 15], [20, 4, 25, 15], [20, 0, 25, 15], [20, -4, 25, 15], [20, -10, 25, 15]])
    /// よく見る手の形の角度です。力を抜いた手、開いた手、人差し指だけを伸ばした手、にぎった手の順に並べます。
    static let samples = [
        rest,
        radians([[15, 50, 8, 5], [8, 8, 8, 5], [5, 0, 8, 5], [8, -6, 8, 5], [10, -14, 10, 6]]),
        radians([[45, 20, 30, 35], [5, 0, 8, 4], [70, 0, 90, 50], [75, -3, 92, 52], [75, -6, 90, 50]]),
        radians([[45, 20, 30, 35], [70, 0, 90, 50], [70, 0, 90, 50], [75, -3, 92, 52], [75, -6, 90, 50]]),
    ]
    /// 力を抜いたときの角度からの、ばらつきの目安です。
    static let variation = radians([[18, 18, 22, 28], [45, 9, 50, 30], [45, 7, 50, 30], [45, 7, 50, 30], [45, 9, 50, 30]])
    /// 動かせる範囲の下の端です。
    static let lowest = radians([[-10, 0, -20, -20], [-25, -18, -5, -5], [-25, -15, -5, -5], [-25, -18, -5, -5], [-25, -28, -5, -5]])
    /// 動かせる範囲の上の端です。
    static let highest = radians([[65, 70, 60, 85], [92, 22, 112, 80], [92, 15, 112, 80], [92, 15, 112, 80], [92, 15, 112, 80]])

    private static func radians(_ degrees: [[Double]]) -> [Double] { degrees.joined().map { $0 * .pi / 180 } }
}

private extension HandModel.Joint {
    /// 左右を裏返したものです。
    var reflected: HandModel.Joint {
        func reflected(_ vector: SIMD3<Double>) -> SIMD3<Double> { [-vector.x, vector.y, vector.z] }
        return HandModel.Joint(position: reflected(position), forward: reflected(forward), back: reflected(back))
    }
}
