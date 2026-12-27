import Foundation

/// ``GazeSelector`` に使えない時間です。
public enum GazeSelectorError: Error, Equatable, Sendable {
    /// 選ばれるまでに見続ける時間が、0より小さいか、有限の数ではありません。
    case invalidDwell(TimeInterval)
    /// 外れても見続けているとみなす時間が、0より小さいか、有限の数ではありません。
    case invalidTolerance(TimeInterval)
    /// 前に呼んでからの時間が、0より小さいか、有限の数ではありません。
    case invalidElapsed(TimeInterval)
}

/// 頭の正面にあるものを、見続けることで選びます。
///
/// 描くたびに、正面にあるものを ``update(_:elapsed:)`` に渡します。正面にあるかどうかは、``HeadPose/direction`` を使って、RealityKitなどの描画の仕組みで調べます。
public struct GazeSelector<Target: Equatable> {
    /// 1回に数える時間の上限です。描画が止まっていた時間を、見続けた時間に数えないために使います。単位は秒です。
    private static var longestStep: TimeInterval { 0.1 }

    /// いま見ているものです。少し外れただけでは変わりません。
    public private(set) var target: Target?
    /// 見ているものが選ばれるまでの進み具合です。0から1で、選ばれた後は、外れるまで1のままです。
    public private(set) var progress = 0.0

    private var dwell: TimeInterval = 1
    private var tolerance: TimeInterval = 0.2
    /// 見ているものから外れている時間です。
    private var away = 0.0

    /// 1秒見続けたものを選びます。0.2秒までは、外れても見続けているとみなします。
    public init() {}

    /// - Parameters:
    ///   - dwell: 選ばれるまでに見続ける時間です。単位は秒で、0以上です。
    ///   - tolerance: 外れても、見続けているとみなす時間です。単位は秒で、0以上です。省くと0.2秒です。
    public init(dwell: TimeInterval, tolerance: TimeInterval = 0.2) throws(GazeSelectorError) {
        guard Self.isDuration(dwell) else { throw .invalidDwell(dwell) }
        guard Self.isDuration(tolerance) else { throw .invalidTolerance(tolerance) }
        self.dwell = dwell
        self.tolerance = tolerance
    }

    private static func isDuration(_ seconds: TimeInterval) -> Bool { seconds >= 0 && seconds.isFinite }

    /// 正面にあるものを反映します。使えない時間を渡すと、何も反映せずに投げます。
    ///
    /// - Parameters:
    ///   - seen: 正面にあるものです。何もなければ `nil` を渡します。
    ///   - elapsed: 前に呼んでからの時間です。単位は秒で、0以上です。0.1秒を超える分は数えません。
    /// - Returns: 見続けた時間が達したときに一度だけ、選ばれたものを返します。もう一度選ぶには、いったん外れる必要があります。
    public mutating func update(_ seen: Target?, elapsed: TimeInterval) throws(GazeSelectorError) -> Target? {
        guard Self.isDuration(elapsed) else { throw .invalidElapsed(elapsed) }
        let step = min(elapsed, Self.longestStep)
        guard seen == target else {
            away += step
            if target == nil || away > tolerance {
                target = seen
                progress = 0
                away = 0
            }
            return nil
        }
        away = 0
        guard target != nil, progress < 1 else { return nil }
        progress = dwell > 0 ? min(progress + step / dwell, 1) : 1
        return progress < 1 ? nil : target
    }
}

extension GazeSelector: Sendable where Target: Sendable {}
