import simd

/// 画像の中の位置と、そこに写る方向の対応です。
///
/// 画像の中の位置は、左上を(0, 0)、右下を(1, 1)とします。方向は、前へ1進む間に、右と下へ進む長さで表します。
struct LensModel: Equatable, Sendable {
    /// 画像の四隅の位置です。
    static let corners: [SIMD2<Double>] = [[0, 0], [1, 0], [0, 1], [1, 1]]
    /// ゆがみをもとに戻すときに、近づけることを繰り返す回数です。
    private static let refinements = 20
    /// 位置に直して戻した方向が、もとと同じとみなす差の上限です。
    private static let directionTolerance = 1e-3
    /// 方向に直して戻した位置が、もとと同じとみなす差の上限です。
    private static let pointTolerance = 1e-6

    /// 焦点距離です。画像の幅と高さを1とします。
    let focalLength: SIMD2<Double>
    /// 正面の方向が写る位置です。
    let center: SIMD2<Double>
    /// 中心から離れるほど大きくなるゆがみの係数です。OpenCVの決まりのk1、k2、k3で、ゆがみがなければ0です。
    var radial = SIMD3<Double>.zero
    /// レンズの傾きによるゆがみの係数です。OpenCVの決まりのp1、p2です。
    var tangential = SIMD2<Double>.zero

    /// この方向が写る位置です。画像の外なら `nil` を返します。
    func point(toward direction: SIMD2<Double>) -> SIMD2<Double>? {
        let point = projected(direction)
        guard (0...1).contains(point.x), (0...1).contains(point.y),
              // ゆがみの式は、画像から遠く離れた方向で折り返し、画像の中を指すことがあります。
              simd_distance(self.direction(at: point), direction) < Self.directionTolerance else { return nil }
        return point
    }

    /// この位置に写る方向です。ゆがみの式には逆の式がないため、近づけながら求めます。
    func direction(at point: SIMD2<Double>) -> SIMD2<Double> {
        let seen = (point - center) / focalLength
        var direction = seen
        for _ in 0..<Self.refinements { direction = (seen - shift(direction)) / scale(direction) }
        return direction
    }

    /// 画像の四隅まで、位置と方向を行き来できるかどうかです。壊れた係数を見分けるために使います。
    var isReversible: Bool {
        Self.corners.allSatisfy { simd_distance(projected(direction(at: $0)), $0) < Self.pointTolerance }
    }

    /// この方向が写る位置です。画像の外でも求めます。画像から遠く離れた方向では、正しくありません。
    func projected(_ direction: SIMD2<Double>) -> SIMD2<Double> {
        center + focalLength * (direction * scale(direction) + shift(direction))
    }

    private func scale(_ direction: SIMD2<Double>) -> Double {
        let square = simd_length_squared(direction)
        return 1 + square * (radial.x + square * (radial.y + square * radial.z))
    }

    private func shift(_ direction: SIMD2<Double>) -> SIMD2<Double> {
        let (x, y, square) = (direction.x, direction.y, simd_length_squared(direction))
        return [
            2 * tangential.x * x * y + tangential.y * (square + 2 * x * x),
            tangential.x * (square + 2 * y * y) + 2 * tangential.y * x * y,
        ]
    }
}
