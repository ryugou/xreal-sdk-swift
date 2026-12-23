import simd

// 利用側から受け取った値の確認です。

extension BinaryFloatingPoint {
    /// 長さや距離に使える、0より大きい有限の数かどうかです。
    var isPositiveFinite: Bool { self > 0 && isFinite }
}

extension SIMD3<Float> {
    /// どの成分も有限の数かどうかです。
    var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite }
}

extension simd_quatf {
    /// 長さを1に直した向きです。長さが0のものと、有限の数でない値を含むものは、向きにならないため `nil` です。
    var unit: simd_quatf? {
        // `Float` では、大きな値の2乗が範囲を超えます。
        let vector = SIMD4<Double>(vector)
        let length = simd_length(vector)
        return length.isPositiveFinite ? simd_quatf(vector: SIMD4<Float>(vector / length)) : nil
    }
}
