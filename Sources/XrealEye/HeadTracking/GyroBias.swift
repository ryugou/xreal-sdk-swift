import simd

/// 止まっていても0にならない角速度のずれを、区間ごとの平均から求めます。単位はrad/sです。
///
/// ばらつきの小さい、頭が止まっている区間ほど重く扱います。かぶったまま静止しても頭は少し揺れるため、1つの区間だけでは決めません。
struct GyroBias {
    /// 平均を取る区間の長さ（秒）です。
    private static let window = 1.0
    /// 平均がどの軸でもこれ以下の区間だけを使います。これより速い動きは、頭が回っているものとして扱います。
    private static let maxBias = 0.03
    /// 測る前のずれの見込み（標準偏差）です。
    private static let expected = 0.01
    /// 1区間ごとにずれが変わりうる大きさ（標準偏差）です。温まる間などの、ゆっくりした変化に追従します。
    private static let drift = 1.3e-4

    private(set) var value = SIMD3<Double>.zero
    private var uncertainty = SIMD3<Double>(repeating: Self.expected * Self.expected)
    private var elapsed = 0.0
    private var count = 0.0
    private var sum = SIMD3<Double>.zero
    private var squares = SIMD3<Double>.zero

    /// 角速度を1つ足します。区間の終わりで、ずれを直します。
    mutating func observe(_ angularVelocity: SIMD3<Double>, step: Double) {
        elapsed += step
        count += 1
        sum += angularVelocity
        squares += angularVelocity * angularVelocity
        guard elapsed >= Self.window else { return }
        let mean = sum / count
        let variance = simd_max(squares / count - mean * mean, .zero)
        discardWindow()
        uncertainty += Self.drift * Self.drift
        guard simd_abs(mean).max() <= Self.maxBias else { return }
        let gain = uncertainty / (uncertainty + variance)
        value += gain * (mean - value)
        uncertainty *= 1 - gain
    }

    /// 途中の区間を捨てます。値が途切れたときに使います。求めたずれは残します。
    mutating func discardWindow() {
        elapsed = 0
        count = 0
        sum = .zero
        squares = .zero
    }
}
