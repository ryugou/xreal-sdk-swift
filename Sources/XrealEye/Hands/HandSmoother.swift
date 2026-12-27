import Foundation
import simd

/// 手の細かい揺れをならします。
///
/// 速く動いている間は、遅れないように、ならし方を弱めます。
struct HandSmoother {
    /// ならしても残す動きの速さです。
    private struct Response {
        /// 止まっているときのものです。単位はHzです。
        var slowest: Double
        /// 1秒あたりに変わる量が1増えるごとに、加えるものです。
        var gain: Double
    }

    private static let direction = Response(slowest: 2, gain: 20)
    /// 奥行きは揺れやすいため、見える方向より強くならします。
    private static let depth = Response(slowest: 1, gain: 10)
    private static let turn = Response(slowest: 1.5, gain: 2)
    private static let bend = Response(slowest: 2, gain: 2)
    /// 1秒あたりに変わる量をならすときに残す、動きの速さです。単位はHzです。
    private static let speedFrequency = 1.0

    // 1秒あたりに変わる量です。
    private var directionSpeed = 0.0
    private var depthSpeed = 0.0
    private var turnSpeed = 0.0
    private var bendSpeed = 0.0

    /// 前の結果を、新しい結果へ近づけたものです。
    ///
    /// - Parameter interval: 前の結果からたった時間です。単位は秒です。
    mutating func smoothed(_ last: HandPlacement, toward next: HandPlacement, after interval: TimeInterval) -> HandPlacement {
        /// 新しい値へ近づける割合です。
        func share(of change: Double, _ speed: inout Double, _ response: Response) -> Double {
            func portion(_ frequency: Double) -> Double { 1 - exp(-2 * .pi * frequency * interval) }
            speed += (change / interval - speed) * portion(Self.speedFrequency)
            return portion(response.slowest + response.gain * abs(speed))
        }
        var result = last
        let (from, to) = (last.position, next.position)
        let (old, new) = (SIMD2(from.x, from.y) / from.z, SIMD2(to.x, to.y) / to.z)
        let direction = old + (new - old) * share(of: simd_distance(old, new), &directionSpeed, Self.direction)
        let depth = from.z * pow(to.z / from.z, share(of: log(to.z / from.z), &depthSpeed, Self.depth))
        result.position = SIMD3(direction, 1) * depth
        let angle = (last.orientation.inverse * next.orientation).shortestAngle
        result.orientation = simd_slerp(last.orientation, next.orientation, share(of: angle, &turnSpeed, Self.turn))
        let bends = zip(last.shape.angles, next.shape.angles).map { $1 - $0 }
        let bend = share(of: bends.map(abs).max()!, &bendSpeed, Self.bend)
        result.shape = HandShape(zip(last.shape.angles, bends).map { $0 + $1 * bend }, isLeft: last.isLeft)
        return result
    }
}
