/// 公開のAPIが受け取らない値です。
enum UnusableValues {
    /// 長さや距離にできない値です。
    static let lengths: [Float] = [0, -0.4, .nan, .infinity]
}
