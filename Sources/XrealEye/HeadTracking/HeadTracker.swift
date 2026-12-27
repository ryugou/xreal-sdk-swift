import Foundation
import QuartzCore

/// XREAL 1Sのセンサーから、頭の向きを求めます。
///
/// 1Sとだけ有線のローカルTCPで通信し、値を受け取るだけです。メガネには何も求めません。XREAL Eyeを取り付けていない1Sでも使えます。
///
/// 向きは、描くたびに ``pose(predicting:)`` で読み取ります。左右の向きは時間とともに少しずつずれるため、``recenter(keepsHorizon:)`` で正面を合わせ直せるようにしてください。
public final class HeadTracker: @unchecked Sendable {
    /// これより先の向きは求めません。単位は秒です。回り続けると仮定するため、長いほど外れやすくなります。
    static let longestPrediction = 0.1
    static let log = EventLog("HeadTracker")

    private let state: HeadTrackingState
    private let stream: MotionStream

    /// 追跡を準備します。``start()`` を呼ぶまで通信しません。
    ///
    /// - Parameters:
    ///   - mode: 頭の動きへの追い方です。後から ``mode`` で切り替えられます。
    ///   - onPhase: 状態の変化を受け取ります。内部の直列キューから順に呼びます。
    public convenience init(
        mode: HeadTrackingMode = .threeDoF, onPhase: @escaping @Sendable (HeadTrackingPhase) -> Void
    ) {
        self.init(endpoint: .glasses, timing: .standard, mode: mode, onPhase: onPhase)
    }

    init(endpoint: EyeEndpoint, timing: EyeStreamTiming, mode: HeadTrackingMode,
         onPhase: @escaping @Sendable (HeadTrackingPhase) -> Void) {
        let state = HeadTrackingState(mode: mode)
        self.state = state
        stream = MotionStream(endpoint: endpoint, timing: timing) { event in
            guard let phase = state.receive(event) else { return }
            Self.log.changed(to: phase, failing: "track head")
            onPhase(phase)
        }
    }

    /// 頭の動きへの追い方です。追跡中でも切り替えられます。どのスレッドからでも使えます。
    public var mode: HeadTrackingMode {
        get { state.mode }
        set { state.mode = newValue }
    }

    /// 追跡を始めます。最初に向いていた方が正面になります。止めるまでは、途切れても自動で接続し直します。すでに始めているときは何もしません。
    public func start() {
        stream.start()
    }

    /// 追跡を止めます。
    public func stop() {
        stream.stop()
    }

    /// 頭の姿勢です。追跡していない間と途切れている間は `nil` です。どのスレッドからでも呼べます。
    ///
    /// - Parameter interval: 何秒後の姿勢を求めるかです。描いた画像が目に届くまでの時間を渡すと、頭を動かしたときの遅れが小さくなります。センサーの最後の値の時刻から、その0.1秒後までの間で求めます。それより前か後を求めると、近い方の端の姿勢になります。有限の数でない値では `nil` を返します。
    public func pose(predicting interval: TimeInterval = 0) -> HeadPose? {
        state.pose(predicting: interval)
    }

    /// コマを撮影したときの頭の姿勢です。どのスレッドからでも呼べます。
    ///
    /// 映像は撮影から遅れて届くため、いまの姿勢とは違います。追跡していない間と途切れている間、撮影から約2秒を過ぎたコマでは `nil` です。追い方と正面は、いまのものを使います。
    public func pose(for frame: EyeFrame) -> HeadPose? {
        pose(at: frame.capturedAt)
    }

    /// メガネの時計（ナノ秒）での、この時刻の頭の姿勢です。
    func pose(at timestamp: UInt64) -> HeadPose? {
        state.pose(at: timestamp)
    }

    /// センサーの最後の値から何秒後の姿勢を求めるかです。`interval` が有限の数でなければ `nil` です。
    ///
    /// - Parameter age: 最後の値が届いてからの時間です。
    static func prediction(_ interval: TimeInterval, after age: TimeInterval) -> TimeInterval? {
        interval.isFinite ? min(max(0, age + interval), longestPrediction) : nil
    }

    /// いま向いている方を正面にします。どのスレッドからでも呼べます。
    ///
    /// - Parameter keepsHorizon: `true` では左右の向きだけを合わせ、水平を保ちます。`false` では上下の向きと傾きも合わせるため、寝転んだまま正面にするときなどに使います。
    public func recenter(keepsHorizon: Bool = true) {
        state.recenter(keepsHorizon: keepsHorizon)
    }
}

/// 受け取る側と描く側の両方から使う、追跡の状態です。
private final class HeadTrackingState: @unchecked Sendable {
    private let lock = NSLock()
    private var model: HeadPoseModel
    private var phase = HeadTrackingPhase.stopped
    /// 最新の値を受け取った時刻です。
    private var receivedAt = 0.0

    init(mode: HeadTrackingMode) {
        model = HeadPoseModel(mode: mode)
    }

    var mode: HeadTrackingMode {
        get { lock.withLock { model.mode } }
        set { lock.withLock { model.mode = newValue } }
    }

    /// 知らせを反映し、状態が変わったら新しい状態を返します。
    func receive(_ event: MotionStream.Event) -> HeadTrackingPhase? {
        lock.withLock {
            let previous = phase
            switch event {
            case .started:
                model.reset()
                phase = .connecting
            case .samples(let samples):
                for sample in samples { model.update(sample) }
                receivedAt = CACurrentMediaTime()
                if model.hasPose { phase = .tracking }
            case .interrupted(let reason):
                model.interrupt()
                phase = .interrupted(reason)
            case .stopped:
                phase = .stopped
            }
            return phase == previous ? nil : phase
        }
    }

    func recenter(keepsHorizon: Bool) {
        lock.withLock { model.recenter(keepsHorizon: keepsHorizon) }
    }

    func pose(predicting interval: TimeInterval) -> HeadPose? {
        lock.withLock {
            guard phase == .tracking,
                  let ahead = HeadTracker.prediction(interval, after: CACurrentMediaTime() - receivedAt) else { return nil }
            return model.pose(after: ahead)
        }
    }

    func pose(at timestamp: UInt64) -> HeadPose? {
        lock.withLock { phase == .tracking ? model.pose(at: timestamp) : nil }
    }
}
