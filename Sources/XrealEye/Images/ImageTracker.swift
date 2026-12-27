import Foundation
import simd

/// 映像の中に見つけた画像の、場所と向きです。
///
/// 場所と向きは、正面を基準にした座標で表します。``GlassesPanel`` と、SceneKitやRealityKitの物体に、そのまま使えます。
public struct TrackedImage: Equatable, Sendable {
    /// ``ReferenceImage`` に付けた名前です。
    public let name: String
    /// 画像の中心の場所です。単位はmで、原点は両目の真ん中です。
    public let position: SIMD3<Float>
    /// 画像の向きです。画像の右がX、上がY、表側の手前がZです。
    public let orientation: simd_quatf
    /// 実物の幅です。単位はmです。
    public let width: Float
    /// 実物の高さです。単位はmです。
    public let height: Float
}

/// 画像を探した結果です。
public struct ImageTrackingResult: Equatable, Sendable {
    /// 追っている画像です。まだ見つけていないときと、見失って0.5秒がたった後は `nil` です。
    public let image: TrackedImage?
    /// 渡されたコマを調べられなかった理由です。調べられていれば `nil` です。
    ///
    /// 調べられない間は、画像が写っていないものとして扱います。
    public let failure: NSError?
}

/// 登録した画像を、Eyeの映像から見つけて追います。
///
/// コマが届くたびに ``update(_:for:)`` に渡すと、画像の場所と向きを知らせます。止まっている画像も、動いている画像も追えます。同時に追うのは1枚です。何枚か写っているときは、よく合う1枚を選びます。
public final class ImageTracker: @unchecked Sendable {
    private let onUpdate: @Sendable (ImageTrackingResult) -> Void
    private let queue = DispatchQueue(label: "eye.image", qos: .userInitiated)
    private let lock = NSLock()
    /// コマを調べている間かどうかです。`lock` で守ります。
    private var isBusy = false
    // 以下は `queue` の中だけで使います。
    private var finder: ImageFinder
    private var latest = ImageTrackingResult(image: nil, failure: nil)
    private var loss: DispatchWorkItem?

    /// - Parameters:
    ///   - images: 見つける画像です。空なら、何も見つけません。
    ///   - camera: 映像を撮るカメラです。``GlassesCalibration/camera`` を渡します。
    ///   - onUpdate: 画像を見つけるたびに、場所と向きを渡して呼びます。見失って0.5秒がたったときと、映像を調べられなくなったとき、また調べられるようになったときも、1回ずつ呼びます。内部の直列キューから順に呼びます。
    public init(
        images: [ReferenceImage], camera: GlassesViewpoint, onUpdate: @escaping @Sendable (ImageTrackingResult) -> Void
    ) {
        finder = ImageFinder(images: images, camera: camera)
        self.onUpdate = onUpdate
    }

    /// コマに写っている画像を調べます。
    ///
    /// 調べ終わるのを待たずに戻ります。前のコマを調べている間に渡したコマは、調べません。どのスレッドからでも呼べます。
    ///
    /// - Parameters:
    ///   - frame: 受け取ったコマです。
    ///   - pose: コマを撮影したときの頭の姿勢です。``HeadTracker/pose(for:)`` で求めます。省くと、正面を向いていたものとします。
    public func update(_ frame: EyeFrame, for pose: HeadPose = .front) {
        let starts = lock.withLock {
            defer { isBusy = true }
            return !isBusy
        }
        guard starts else { return }
        queue.async { [self] in
            defer { lock.withLock { isBusy = false } }
            // 調べられなかったコマは、画像が写っていないものとして進め、理由を知らせます。
            var (found, failure): (TrackedImage?, NSError?) = (nil, nil)
            do {
                found = finder.find(in: try GrayImage(frame.pixelBuffer), for: pose, at: Double(frame.capturedAt) / 1e9)
            } catch {
                failure = error as NSError
            }
            if let found {
                expectNextUpdate()
                tell(ImageTrackingResult(image: found, failure: nil))
            } else if failure != latest.failure {
                tell(ImageTrackingResult(image: latest.image, failure: failure))
            }
        }
    }

    /// 次に見つけるまでに時間がたちすぎたら、見失ったことを知らせます。コマが届かなくなったときも同じです。
    private func expectNextUpdate() {
        loss?.cancel()
        let loss = DispatchWorkItem { [weak self] in
            if let self { tell(ImageTrackingResult(image: nil, failure: latest.failure)) }
        }
        self.loss = loss
        queue.asyncAfter(deadline: .now() + ImageFinder.patience, execute: loss)
    }

    /// `queue` の中で呼びます。
    private func tell(_ result: ImageTrackingResult) {
        latest = result
        onUpdate(result)
    }
}
