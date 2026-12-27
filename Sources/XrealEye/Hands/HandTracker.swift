import CoreVideo
import Foundation
import simd

/// ``HandTracker`` に使えない値です。
public enum HandTrackerError: Error, Equatable, Sendable {
    /// 手の長さが ``HandTracker/handLengths`` の外です。
    case invalidHandLength(Float)
}

/// Eyeの映像から、手の関節の場所と、つまむ動きを求めます。
///
/// コマが届くたびに ``update(_:for:)`` に渡すと、左右の手の場所と形を求めます。結果は、いつでも ``hands`` で読み取れます。
public final class HandTracker: @unchecked Sendable {
    /// 手の長さとして使える範囲です。単位はmです。
    public static let handLengths: ClosedRange<Float> = 0.1...0.25
    /// 日本人の成人の、手の長さの平均です。
    private static let typicalHandLength: Float = 0.178

    private let detect: @Sendable (CVPixelBuffer, HandDetector.Turn) throws -> [HandFinder.Sighting]
    private let onUpdate: @Sendable (TrackedHands) -> Void
    private let patience: TimeInterval
    private let worker = FrameWorker(label: "eye.hand")
    /// `worker` の処理の中だけで使います。
    private var finder: HandFinder
    private let lock = NSLock()
    /// `lock` で守ります。
    private var latest = TrackedHands(left: nil, right: nil)

    /// 手の長さを、日本人の成人の平均の178 mmとして求めます。
    ///
    /// - Parameters:
    ///   - camera: 映像を撮るカメラです。``GlassesCalibration/camera`` を渡します。
    ///   - onUpdate: 手を調べるたびに、左右の手を渡して呼びます。見失った手は、0.3秒がたつと `nil` になります。どちらの手も見えない間は、映像を調べられなくなったときと、また調べられるようになったときだけ呼びます。内部の直列キューから順に呼びます。
    public convenience init(camera: GlassesViewpoint, onUpdate: @escaping @Sendable (TrackedHands) -> Void = { _ in }) {
        self.init(
            camera: camera, handLength: Self.typicalHandLength, detect: HandDetector(lens: camera.lens).hands,
            onUpdate: onUpdate)
    }

    /// - Parameters:
    ///   - camera: 映像を撮るカメラです。``GlassesCalibration/camera`` を渡します。
    ///   - handLength: 手のひらに近い手首のしわから、中指の先までの長さです。単位はmで、``handLengths`` のどれかです。手までの距離は、この長さから求めます。
    ///   - onUpdate: ``init(camera:onUpdate:)`` と同じです。
    public convenience init(
        camera: GlassesViewpoint, handLength: Float, onUpdate: @escaping @Sendable (TrackedHands) -> Void = { _ in }
    ) throws(HandTrackerError) {
        guard Self.handLengths.contains(handLength) else { throw .invalidHandLength(handLength) }
        self.init(
            camera: camera, handLength: handLength, detect: HandDetector(lens: camera.lens).hands, onUpdate: onUpdate)
    }

    /// - Parameters:
    ///   - patience: コマが届かなくなってから、見失ったと知らせるまでの時間です。単位は秒です。
    ///   - detect: コマを渡した向きに回して、写っている手を調べる処理です。
    init(
        camera: GlassesViewpoint, handLength: Float, patience: TimeInterval = HandFinder.patience,
        detect: @escaping @Sendable (CVPixelBuffer, HandDetector.Turn) throws -> [HandFinder.Sighting],
        onUpdate: @escaping @Sendable (TrackedHands) -> Void
    ) {
        finder = HandFinder(camera: camera, handLength: Double(handLength))
        self.patience = patience
        self.detect = detect
        self.onUpdate = onUpdate
    }

    /// 左右の手です。どのスレッドからでも読み取れます。
    public var hands: TrackedHands { lock.withLock { latest } }

    /// コマに写っている手を調べます。
    ///
    /// 調べ終わるのを待たずに戻ります。前のコマを調べている間に渡したコマは、調べません。どのスレッドからでも呼べます。
    ///
    /// - Parameters:
    ///   - frame: 受け取ったコマです。
    ///   - pose: コマを撮影したときの頭の姿勢です。``HeadTracker/pose(for:)`` で求めます。省くと、正面を向いていたものとします。
    public func update(_ frame: EyeFrame, for pose: HeadPose = .front) {
        worker.perform { [self] in
            // 調べられなかったコマは、手が写っていないものとして進め、理由を知らせます。
            var failure: NSError?
            var hands = finder.find(for: pose, at: Double(frame.capturedAt) / 1e9) { turn in
                do {
                    return try detect(frame.pixelBuffer, turn)
                } catch {
                    failure = error as NSError
                    return []
                }
            }
            hands.failure = failure
            tell(hands)
            // コマが届かなくなったときも、見失ったことを知らせます。最後のコマを調べられなかった理由は残します。
            worker.expectNext(within: patience) { [weak self, failure] in
                self?.tell(TrackedHands(left: nil, right: nil, failure: failure))
            }
        }
    }

    private func tell(_ hands: TrackedHands) {
        let last = lock.withLock {
            defer { latest = hands }
            return latest
        }
        // 理由の中身は、調べられない間にも、コマごとに変わることがあります。
        let failureTurned = (hands.failure == nil) != (last.failure == nil)
        if failureTurned || [last.left, last.right, hands.left, hands.right].contains(where: { $0 != nil }) {
            onUpdate(hands)
        }
    }
}
