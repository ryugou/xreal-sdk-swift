// 利用側から受け取った値の確認です。

extension BinaryFloatingPoint {
    /// 長さや距離に使える、0より大きい有限の数かどうかです。
    var isPositiveFinite: Bool { self > 0 && isFinite }
}
