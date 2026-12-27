import QuartzCore
import SwiftUI

/// 現実の空間に置いたものを、メガネの画面に出すSwiftUIの部品です。
///
/// 出せるものは2つあります。片方だけでも、両方を重ねても使えます。
/// - 3Dの物体：画面を更新するたびに、目ごとの視点と頭の姿勢を渡して、画像を描かせます。描く仕組みは決めていないため、SceneKit、RealityKit、Metalのどれでも描けます。描いた画像は、描いた後に頭の向きが変わった分だけずらして、画面に出します。描くのが画面の更新に間に合わないときも、前の画像を、いまの向きに合わせて出し直します。
/// - 板：動画、カメラの映像、SwiftUIの表示などを映す、四角い板です。``GlassesPanel`` で作ります。
///
/// 画面から外れている間は描きません。Metalを使えない環境では、理由をログに出し、何も出しません。途中で描けなくなったときも、理由をログに出します。続けて描けない間は、最初の1回だけ出します。
public struct GlassesSpaceView: View {
    private(set) var content: SpaceContent

    /// - Parameters:
    ///   - tracker: 頭の姿勢を求める追跡です。表示するだけでは追跡を始めません。追跡を始めるまでは、正面を向いているものとします。
    ///   - calibration: 目の位置と視野です。``GlassesControl/calibration()`` で読み取ったものを渡します。
    ///   - displayMode: メガネの画面の見せ方です。``GlassesDisplayMode/stereo`` では、左目の画像を左半分に、右目の画像を右半分に出します。
    ///   - panels: 空間か頭に固定して出す板です。先に並べたものほど、奥に出します。
    ///   - draw: 3Dの物体の画像を描く処理です。前の処理が終わってから、次を呼びます。`async` の処理では、GPUが描き終わるまで待ってから戻ります。板だけを出すときは省きます。
    public init(
        tracker: HeadTracker, calibration: GlassesCalibration = .typical, displayMode: GlassesDisplayMode = .mono,
        panels: [GlassesPanel] = [], draw: (@MainActor (GlassesSpaceFrame) async -> Void)? = nil
    ) {
        content = SpaceContent(
            calibration: calibration, displayMode: displayMode, pose: { tracker.pose(predicting: $0) },
            capturePose: { tracker.pose(at: $0) }, panels: panels, draw: draw)
    }

    public var body: some View {
        SpaceSurface(content: content)
    }

    /// 指した先に印を出し、板に置いた `Button` を押せるようにします。
    public func pointer(_ pointer: GlassesPointer) -> GlassesSpaceView {
        var view = self
        view.content.pointer = pointer
        return view
    }

    /// 出しているものを、カメラの映像にも重ねられるようにします。
    ///
    /// カメラの位置と視野には、部品に渡した校正値の ``GlassesCalibration/camera`` を使います。1つの ``FirstPersonComposer`` は、1つの部品に付けます。重ねている間だけ、カメラの視点の描く先が、``GlassesSpaceFrame/targets`` の最後に加わります。
    public func captured(by composer: FirstPersonComposer) -> GlassesSpaceView {
        var view = self
        view.content.composer = composer
        return view
    }

    /// 画面への出し方を計測し、約1秒ごとに値を渡します。付けなければ、計測しません。
    public func onMetrics(_ action: @escaping @MainActor (GlassesSpaceMetrics) -> Void) -> GlassesSpaceView {
        var view = self
        view.content.onMetrics = action
        return view
    }
}

/// 画像と板を出す層を、SwiftUIの画面に置きます。
private struct SpaceSurface {
    let content: SpaceContent
}

#if os(macOS)
extension SpaceSurface: NSViewRepresentable {
    func makeNSView(context: Context) -> SpaceHost {
        SpaceHost(SpaceScreen(content))
    }

    func updateNSView(_ view: SpaceHost, context: Context) {
        view.screen.show(content)
    }
}

final class SpaceHost: NSView {
    let screen: SpaceScreen

    init(_ screen: SpaceScreen) {
        self.screen = screen
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        place()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        screen.remove()
        place()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        place()
    }

    private func place() {
        guard let window, let layer else { return }
        screen.place(in: layer, size: bounds.size, scale: window.backingScaleFactor)
    }
}
#else
extension SpaceSurface: UIViewRepresentable {
    func makeUIView(context: Context) -> SpaceHost {
        SpaceHost(SpaceScreen(content))
    }

    func updateUIView(_ view: SpaceHost, context: Context) {
        view.screen.show(content)
    }
}

final class SpaceHost: UIView {
    let screen: SpaceScreen

    init(_ screen: SpaceScreen) {
        self.screen = screen
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        place()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        screen.remove()
        place()
    }

    private func place() {
        guard window != nil else { return }
        screen.place(in: layer, size: bounds.size, scale: traitCollection.displayScale)
    }
}
#endif

/// 画面に置かれている間だけ、描き続けます。
@MainActor
final class SpaceScreen {
    private static let log = EventLog("GlassesSpaceView")

    private let loop: SpaceLoop?
    /// 描く層を更新します。画面に置かれている間だけあります。
    private var refresher: SpaceRefresher?

    /// - Parameter compositor: 用意できていなければ、理由をログに出し、何も描きません。
    init(_ content: SpaceContent, compositor: Result<SpaceCompositor, any Error> = SpaceCompositor.shared) {
        switch compositor {
        case .success(let compositor):
            loop = SpaceLoop(content, compositor: compositor)
        case .failure(let reason):
            loop = nil
            Self.log.failed(to: "prepare drawing", reason)
        }
    }

    deinit {
        refresher?.stop()
    }

    func show(_ content: SpaceContent) {
        loop?.show(content)
    }

    /// 描く層を `parent` に入れ、大きさを合わせます。
    func place(in parent: CALayer, size: CGSize, scale: CGFloat) {
        let pixels = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        guard let loop, pixels.width >= 1, pixels.height >= 1 else { return remove() }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let layer = refresher?.layer ?? CAMetalLayer()
        layer.frame = CGRect(origin: .zero, size: size)
        layer.contentsScale = scale
        layer.drawableSize = pixels
        if refresher == nil { run(loop, on: layer, in: parent) }
    }

    /// 層を外します。画面に出ないままの画像がたまった層には、置き直しても更新が届かないため、使い回しません。
    func remove() {
        guard let refresher else { return }
        self.refresher = nil
        refresher.stop()
        refresher.layer.removeFromSuperlayer()
        loop?.close()
    }

    private func run(_ loop: SpaceLoop, on layer: CAMetalLayer, in parent: CALayer) {
        layer.device = loop.compositor.device
        layer.pixelFormat = SpaceCompositor.screenFormat
        layer.isOpaque = true
        layer.backgroundColor = CGColor(gray: 0, alpha: 1)
        parent.addSublayer(layer)
        loop.open()
        let refresher = SpaceRefresher(layer: layer) { update in
            let drawable = update.drawable
            loop.refresh(
                drawable.texture, deadline: update.targetTimestamp, displayTime: update.targetPresentationTimestamp,
                present: { $0.present(drawable) })
        }
        self.refresher = refresher
        refresher.start()
    }
}
