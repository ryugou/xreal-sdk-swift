import Foundation

/// 待ち時間の決まりです。試験では別の値に替えます。
struct EyeStreamTiming: Equatable, Sendable {
    /// 映像と制御の接続が整うまでの時間です。
    var connectTimeout: TimeInterval
    /// 要求への応答が届くまでの時間です。
    var replyTimeout: TimeInterval
    /// 校正値が届くまでの時間です。約220 KBあり、ほかの応答より長くかかります。
    var calibrationTimeout: TimeInterval
    /// 開始が受け付けられてから、最初のコマを復号できるまでの時間です。
    var firstFrameTimeout: TimeInterval
    /// 受信中に新しいコマがこの間届かなければ、途切れとして知らせます。
    var stallTimeout: TimeInterval
    /// 途切れたままさらにこの間たったら、接続し直します。
    var reconnectAfterStall: TimeInterval
    /// メガネを操作している間に何もこの間届かなければ、応答するかどうかを確かめます。
    var idleTimeout: TimeInterval
    /// 接続し直すまでの間隔です。失敗が続くほど後ろの値を使い、最後の値を繰り返します。
    var retryDelays: [TimeInterval]
    /// 期限を確かめる間隔です。
    var tick: TimeInterval

    static let standard = EyeStreamTiming(
        connectTimeout: 4, replyTimeout: 3, calibrationTimeout: 10, firstFrameTimeout: 6, stallTimeout: 2,
        reconnectAfterStall: 4, idleTimeout: 10, retryDelays: [1, 2, 4, 8], tick: 0.25)

    func retryDelay(afterFailures failures: Int) -> TimeInterval {
        guard let last = retryDelays.last else { return 1 }
        return failures <= retryDelays.count ? retryDelays[max(failures, 1) - 1] : last
    }
}

/// `EyeStreamClient` の接続の段階です。
enum EyeStreamStage {
    case idle
    case connectingVideo(deadline: ContinuousClock.Instant)
    case connectingControl
    /// 前の接続でメガネが撮影したままかもしれないため、開始の前に停止を送りました。
    case resetting(EyeControlRequest, deadline: ContinuousClock.Instant)
    case starting(EyeControlRequest, deadline: ContinuousClock.Instant)
    case awaitingVideo(deadline: ContinuousClock.Instant)
    case streaming
    case waitingToRetry
    /// 送った停止の結果が決まってから接続し直します。
    case waitingForStop

    /// 届いた映像を復号して知らせる段階かどうかです。開始を送った後だけ `true` です。
    var acceptsVideo: Bool {
        switch self {
        case .starting, .awaitingVideo, .streaming: true
        default: false
        }
    }
}
