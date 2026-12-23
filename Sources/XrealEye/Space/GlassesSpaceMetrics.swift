import Foundation

/// メガネの画面への出し方を、約1秒の間計測した値です。時間は、どれも秒で表します。
///
/// ``GlassesSpaceView/onMetrics(_:)`` で受け取ります。
public struct GlassesSpaceMetrics: Equatable, Sendable {
    /// 計測した長さです。
    public let duration: TimeInterval
    /// その間に、メガネの画面が更新された回数です。
    public let refreshCount: Int
    /// 画面の更新のうち、その時刻に合わせた画面を出せなかった回数です。前の画面が残ります。
    public let missedRefreshCount: Int
    /// 新しく描いて、画面に出した画像の枚数です。ほかの更新では、前の画像を、いまの頭の向きに合わせて出し直しています。
    public let frameCount: Int
    /// 画像を描くのにかかった時間の平均です。描く処理が、メインスレッドの空きを待った時間も含みます。描いた画像がなければ0です。
    public let averageDrawingTime: TimeInterval
    /// 画像を描くのにかかった時間のうち、最も長いものです。
    public let longestDrawingTime: TimeInterval
    /// 画面に出す直前に頭の姿勢を求めてから、画面に出る見込みの時刻までの長さの平均です。この長さだけ先の姿勢を見込んで、画像と板を出す場所を決めています。
    public let averagePredictionTime: TimeInterval
}

/// 画面の更新1回分です。時刻は、どれも `CACurrentMediaTime()` と同じ時計の秒数です。
struct SpaceUpdate {
    /// 画面に出す命令を、GPUが終えるまでの期限です。
    let deadline: TimeInterval
    /// 画面に出る見込みの時刻です。期限の、画面の更新1回分だけ後です。
    let displayTime: TimeInterval
    /// 頭の姿勢を求めた時刻です。
    let posedTime: TimeInterval
    /// 新しく描いた画像を出すときは、描くのにかかった時間です。
    let drawingTime: TimeInterval?
}

/// 画面の更新の結果を集め、約1秒ごとにまとめます。
struct SpaceMeter {
    private static let period: TimeInterval = 1

    /// 計測を始めた時刻です。最初の更新が届くまでは `nil` です。
    private var start: TimeInterval?
    private var last: TimeInterval = 0
    private var refreshCount = 0
    private var updateCount = 0
    private var timelyCount = 0
    private var predictionTime: TimeInterval = 0
    private var drawingTimes: [TimeInterval] = []

    init() {}

    private init(start: TimeInterval) {
        (self.start, last) = (start, start)
    }

    /// - Parameter finishedTime: 画面に出す命令を、GPUが終えた時刻です。終えられなければ `nil` です。
    /// - Returns: 計測を始めてから1秒たっていれば、まとめた値です。次の計測は、この更新から始めます。
    mutating func add(_ update: SpaceUpdate, finishedTime: TimeInterval?) -> GlassesSpaceMetrics? {
        guard let start else {
            self = SpaceMeter(start: update.displayTime)
            return nil
        }
        // 更新の知らせが届かずに飛ばした分も数えます。
        let interval = update.displayTime - update.deadline
        refreshCount += max(interval > 0 ? Int(((update.displayTime - last) / interval).rounded()) : 1, 1)
        last = update.displayTime
        updateCount += 1
        if let finishedTime, finishedTime <= update.deadline { timelyCount += 1 }
        predictionTime += update.displayTime - update.posedTime
        if let drawingTime = update.drawingTime { drawingTimes.append(drawingTime) }
        guard last - start >= Self.period else { return nil }
        let metrics = GlassesSpaceMetrics(
            duration: last - start, refreshCount: refreshCount, missedRefreshCount: refreshCount - timelyCount,
            frameCount: drawingTimes.count, averageDrawingTime: drawingTimes.reduce(0, +) / Double(max(drawingTimes.count, 1)),
            longestDrawingTime: drawingTimes.max() ?? 0, averagePredictionTime: predictionTime / Double(updateCount))
        self = SpaceMeter(start: last)
        return metrics
    }
}
