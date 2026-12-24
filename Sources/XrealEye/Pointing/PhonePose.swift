import simd

/// iPhoneの姿勢です。
public struct PhonePose: Equatable, Sendable {
    /// 正面を基準にした、iPhoneの向きです。
    ///
    /// 座標は ``HeadPose`` と同じで、右がX、上がY、手前がZです。画面を上に、上の端を正面に向けて水平に置いたときが、回さない向きです。
    public let orientation: simd_quatf

    /// iPhoneの上の端が向いている方向です。長さは1です。
    public var direction: SIMD3<Float> { orientation.act([0, 0, -1]) }
}

/// iPhoneの向きを、頭の向きと同じ座標に合わせます。
struct PhoneAim {
    /// 合わせる前の向きに左から掛ける回転です。まだ合わせていなければ `nil` です。
    private var alignment: simd_quatd?

    /// 合わせた姿勢です。まだ合わせていなければ、いま向いている方を正面とします。
    mutating func pose(of phone: simd_quatd) -> PhonePose {
        let alignment = alignment ?? simd_quatd(heading: -phone.heading)
        self.alignment = alignment
        return PhonePose(orientation: simd_quatf(alignment * phone))
    }

    /// iPhoneの向きを、頭の向きに合わせます。水平を保つときは、左右の向きだけを合わせます。
    mutating func recenter(_ phone: simd_quatd, to head: HeadPose, keepsHorizon: Bool) {
        let head = simd_quatd(head.orientation)
        alignment = keepsHorizon ? simd_quatd(heading: head.heading - phone.heading) : head * phone.inverse
    }
}

extension SIMD3<Double> {
    /// Core Motionの座標の値を、``PhonePose`` の座標に直します。
    ///
    /// Core Motionの座標は、iPhoneでは右がX、上の端がY、画面の手前がZです。向きの基準では、上がZです。
    var turnedFromCoreMotion: SIMD3<Double> { [x, z, -y] }
}
