import Foundation
import simd

/// 前のコマまでに見つけた画像の、場所と動きです。
struct ImageTrack {
    /// 1コマでこれより大きく回ったら、傾きの取り違えを直したとみなします。向きの四元数の内積で表した、約17度です。
    private static let largestTurn: Float = 0.989
    /// 続けて動いてきたとみなす、コマの間隔の上限です。
    private static let longestInterval: TimeInterval = 0.1
    /// 動きが続いているとみなす時間の上限です。前の2コマの間隔に対する倍率です。
    private static let longestShare = 2.0

    let index: Int
    let image: TrackedImage
    let time: TimeInterval
    /// 1つ前に見つけた場所と時刻です。続けて動いてきたとみなせないときは `nil` です。
    private let previous: (image: TrackedImage, time: TimeInterval)?

    init(index: Int, image: TrackedImage, time: TimeInterval, after last: ImageTrack?) {
        (self.index, self.image, self.time) = (index, image, time)
        previous = last.flatMap { last in
            let isTurned = abs(simd_dot(last.image.orientation, image.orientation)) < Self.largestTurn
            let isNext = time > last.time && time - last.time < Self.longestInterval
            return last.index == index && !isTurned && isNext ? (last.image, last.time) : nil
        }
    }

    /// 同じ速さで動き続けているとしたときの、場所と向きです。
    func expected(at time: TimeInterval) -> (position: SIMD3<Float>, orientation: simd_quatf) {
        guard let previous else { return (image.position, image.orientation) }
        let share = Float(min((time - self.time) / (self.time - previous.time), Self.longestShare))
        return (
            image.position + (image.position - previous.image.position) * share,
            simd_slerp(previous.image.orientation, image.orientation, 1 + share)
        )
    }
}
