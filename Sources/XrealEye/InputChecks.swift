import simd

// 利用側から受け取った値の確認です。

extension BinaryFloatingPoint {
    /// 長さや距離に使える、0より大きい有限の数かどうかです。
    var isPositiveFinite: Bool { self > 0 && isFinite }
}

extension SIMD3<Float> {
    /// どの成分も有限の数かどうかです。
    var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite }

    /// 長さを1に直した方向です。長さが0のものと、有限の数でない値を含むものは、方向にならないため `nil` です。
    var unit: SIMD3<Float>? { SIMD4(self, 0).unit.map { [$0.x, $0.y, $0.z] } }
}

extension simd_quatf {
    /// 長さを1に直した向きです。長さが0のものと、有限の数でない値を含むものは、向きにならないため `nil` です。
    var unit: simd_quatf? { vector.unit.map(simd_quatf.init(vector:)) }
}

extension SIMD4<Float> {
    fileprivate var unit: SIMD4<Float>? {
        // `Float` では、大きな値の2乗が範囲を超えます。
        let vector = SIMD4<Double>(self)
        let length = simd_length(vector)
        return length.isPositiveFinite ? SIMD4<Float>(vector / length) : nil
    }
}
