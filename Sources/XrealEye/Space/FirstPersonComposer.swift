import CoreImage
import CoreVideo
import Foundation
import QuartzCore

/// カメラの映像に重ねられなかった理由です。
public enum FirstPersonComposerError: Error, Equatable, Sendable {
    /// 重ねる先の画像の大きさを使えません。縦か横が1画素より小さいか、`CIImage.black` のように範囲が決まっていないか、GPUで扱える大きさを超えています。
    case invalidImageSize(CGSize)
    /// ``GlassesSpaceView`` に渡した校正値に、``GlassesCalibration/camera`` がありません。Eyeを取り付けてから読み取った校正値を渡してください。
    case cameraMissing
    /// GPUで描けませんでした。アプリが背面にあるときと、GPUの資源や空きメモリーが足りないときに起きます。値は、OSが報告した理由です。
    case drawingUnavailable(NSError)
}

/// カメラの映像に、メガネに出しているものを重ねます。使っている人に見えている様子を、動画に残せます。
///
/// ``GlassesSpaceView/captured(by:)`` で部品に付け、``compose(_:_:)`` を ``EyeRecorder`` に渡します。``GlassesSpaceView`` に出している3Dの物体、板、``GlassesPointer`` の印が、カメラに写った景色の同じ場所に重なります。
public final class FirstPersonComposer: @unchecked Sendable {
    /// カメラの1コマの長さ（ナノ秒）です。
    private static let frameDuration: UInt64 = 33_500_000

    /// メガネの画面に出しているものです。
    private struct Scene {
        let camera: GlassesViewpoint?
        let capturePose: @Sendable (UInt64) -> HeadPose?
        let hasObjects: Bool
        let panels: [PanelPicture]
        let compositor: SpaceCompositor
        /// カメラの視点で描く画像の入れ物です。画面に置き直すと、新しくなります。
        let pool: SpacePicturePool
    }

    private let longestWait: TimeInterval
    private let longestPause: TimeInterval
    private let condition = NSCondition()
    // 以下は `condition` で守ります。
    /// 画面に出している間だけあります。
    private var scene: Scene?
    /// 次に描く画像の、範囲と頭の姿勢です。描き始めると空にします。
    private var request: (layout: SpaceLayout, pose: HeadPose)?
    /// 最後に描き終えた、カメラの視点の画像です。描く先を用意できなければ、その理由です。
    private var latest: Result<SpacePicture, any Error>?
    private var lastPose = HeadPose.front
    private var composedAt = -Double.infinity

    /// 重ねる処理を、1つずつ行います。
    private let rendering = NSLock()
    /// `rendering` で守ります。
    private var renderer: CameraRenderer?

    public convenience init() {
        self.init(longestWait: 0.2, longestPause: 0.5)
    }

    /// - Parameters:
    ///   - longestWait: 重ね始めるときに、3Dの物体を描き終えるのを待つ長さです。単位は秒です。
    ///   - longestPause: これより長く間が空いたら、重ね始めとみなします。単位は秒です。
    init(longestWait: TimeInterval, longestPause: TimeInterval) {
        self.longestWait = longestWait
        self.longestPause = longestPause
    }

    /// コマの画像に、メガネに出しているものを重ねます。``EyeRecorder`` の `compose` に、そのまま渡せます。
    ///
    /// GPUが描き終わるまで待つため、メインスレッドでは呼ばないでください。重ね始めの1枚では、3Dの物体を描き終えるまで、最長で0.2秒待ちます。間に合わなければ、物体は次の画像から重ねます。
    ///
    /// - Parameters:
    ///   - image: 重ねる先の画像です。コマの全体が写ったものを渡します。
    ///   - frame: 映像のコマです。撮影したときの頭の姿勢を求めるために使います。追跡していない間は、最後の姿勢を使います。
    /// - Returns: 重ねた画像です。``GlassesSpaceView`` を画面に出していないときは、`image` をそのまま返します。
    public func compose(_ image: CIImage, _ frame: EyeFrame) throws(FirstPersonComposerError) -> CIImage {
        let area = image.extent
        // 範囲の決まっていない画像の幅と高さは、整数に直せません。
        guard let width = Int32(exactly: area.width.rounded()), let height = Int32(exactly: area.height.rounded()),
              min(width, height) > 0 else { throw .invalidImageSize(area.size) }
        guard let scene = condition.withLock({ scene }) else { return image }
        guard let camera = scene.camera else { throw .cameraMissing }
        let picture: CVPixelBuffer
        do {
            picture = try rendering.withLock {
                let renderer = try fittingRenderer(for: camera, width: Int(width), height: Int(height), with: scene.compositor)
                let (objects, panels, pose) = try condition.withLock { try contents(for: frame, layout: renderer.layout) }
                return try renderer.render(objects, panels, for: pose)
            }
        } catch is UnsupportedTextureSize {
            throw .invalidImageSize(area.size)
        } catch {
            throw .drawingUnavailable(error as NSError)
        }
        // メガネの画面と同じ濃さになるよう、画面に出す値のまま重ねます。
        let screen = CGColorSpace(name: CGColorSpace.sRGB)!
        return CIImage(cvPixelBuffer: picture, options: [.colorSpace: NSNull()])
            .transformed(by: CGAffineTransform(translationX: area.minX, y: area.minY))
            .composited(over: image.matchedFromWorkingSpace(to: screen)!)
            .matchedToWorkingSpace(from: screen)!
    }

    /// カメラと映像の大きさが同じ間は、使い回します。`rendering` を持っている間に呼びます。
    private func fittingRenderer(
        for camera: GlassesViewpoint, width: Int, height: Int, with compositor: SpaceCompositor
    ) throws -> CameraRenderer {
        if let renderer, renderer.fits(camera, width: width, height: height) { return renderer }
        let made = try CameraRenderer(camera: camera, width: width, height: height, compositor: compositor)
        renderer = made
        return made
    }

    /// 重ねるものと、撮影したときの頭の姿勢です。次のコマに重ねる画像も頼みます。`condition` を持っている間に呼びます。
    private func contents(for frame: EyeFrame, layout: SpaceLayout) throws -> (SpacePicture?, [PanelPicture], HeadPose) {
        lastPose = scene?.capturePose(frame.capturedAt) ?? lastPose
        let now = CACurrentMediaTime()
        if now - composedAt > longestPause {
            // 前に重ねたときの画像は古いため、描き直すのを待ちます。
            (latest, request) = (nil, (layout, lastPose))
            let limit = Date(timeIntervalSinceNow: Thread.isMainThread ? 0 : longestWait)
            while let scene, scene.hasObjects, latest == nil, condition.wait(until: limit) {}
        }
        composedAt = now
        // 映像は撮影から遅れて届くため、次のコマを撮影したときの姿勢も、たいていは分かっています。
        request = (layout, scene?.capturePose(frame.capturedAt &+ Self.frameDuration) ?? lastPose)
        return (try latest?.get(), scene?.panels ?? [], lastPose)
    }
}

/// ``SpaceLoop`` から呼ぶ処理です。
extension FirstPersonComposer {
    /// 画面を更新するたびに、出した板を受け取ります。
    func show(_ content: SpaceContent, _ panels: [PanelPicture], with compositor: SpaceCompositor) {
        condition.withLock {
            scene = Scene(
                camera: content.calibration.camera, capturePose: content.capturePose, hasObjects: content.draw != nil,
                panels: panels, compositor: compositor, pool: scene?.pool ?? SpacePicturePool(device: compositor.device))
            if content.draw == nil { latest = nil }
        }
    }

    /// 画面から外れたときに呼びます。
    func clear() {
        condition.withLock {
            (scene, latest, request) = (nil, nil, nil)
            condition.broadcast()
        }
    }

    /// カメラの視点で描く、次の画像です。前に渡した後にコマが届いていないときと、描く先を用意できないときは `nil` です。用意できない理由は、``compose(_:_:)`` が投げます。
    func nextPicture() -> SpacePicture? {
        condition.withLock {
            guard let request, let scene else { return nil }
            self.request = nil
            do {
                return try scene.pool.picture(for: request.layout, pose: request.pose)
            } catch {
                receive(.failure(error))
                return nil
            }
        }
    }

    /// 描き終えた画像を受け取ります。
    func finish(_ picture: SpacePicture) {
        condition.withLock {
            // 描いている間に画面から外れていれば、使いません。
            guard picture.pool === scene?.pool else { return }
            receive(.success(picture))
        }
    }

    /// 待っている ``compose(_:_:)`` に渡します。`condition` を持っている間に呼びます。
    private func receive(_ result: Result<SpacePicture, any Error>) {
        latest = result
        condition.broadcast()
    }
}
