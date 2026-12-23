import simd

/// 公開のAPIが受け取らない値です。
enum UnusableValues {
    /// 長さや距離にできない値です。
    static let lengths: [Float] = [0, -0.4, .nan, .infinity]
    /// 場所にできない値です。
    static let positions: [SIMD3<Float>] = [[.nan, 0, -1], [0, .infinity, -1], [0, 0, -.infinity]]
    /// 向きにできない値です。
    static let orientations = ([.zero, [0, .nan, 0, 1], [.infinity, 0, 0, 1]] as [SIMD4<Float>]).map(simd_quatf.init(vector:))
}
