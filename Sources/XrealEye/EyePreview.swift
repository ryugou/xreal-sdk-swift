import CoreVideo
import Foundation
import QuartzCore
import SwiftUI

/// 受信中の映像を表示するSwiftUIの部品です。
///
/// 受信中だけ、最新のコマを表示します。途切れている間と止めた後は何も表示せず、古いコマをいまの映像として見せません。同じ受信を、複数の画面に同時に表示できます。
///
/// 映像の縦横の比は変えません。余白を出さないときは、SwiftUIの `aspectRatio(_:contentMode:)` で枠の比を映像に合わせます。
public struct EyePreview: View {
    private let client: EyeStreamClient
    private let contentMode: ContentMode

    /// - Parameters:
    ///   - client: 映像を受け取る受信です。表示するだけでは受信を始めません。
    ///   - contentMode: 枠と映像の縦横の比が違うときの合わせ方です。`.fit` は映像の全体を収めます。`.fill` は枠いっぱいに広げ、はみ出した部分を切ります。
    public init(_ client: EyeStreamClient, contentMode: ContentMode = .fit) {
        self.client = client
        self.contentMode = contentMode
    }

    public var body: some View {
        EyePreviewSurface(feed: client.preview, contentMode: contentMode)
    }
}

/// コマを表示する層を、SwiftUIの画面に置きます。
private struct EyePreviewSurface {
    let feed: EyePreviewFeed
    let contentMode: ContentMode
}

#if os(macOS)
extension EyePreviewSurface: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.layer = EyePreviewLayer()
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        (view.layer as? EyePreviewLayer)?.connect(to: feed, contentMode: contentMode)
    }
}
#else
extension EyePreviewSurface: UIViewRepresentable {
    final class Host: UIView {
        override static var layerClass: AnyClass { EyePreviewLayer.self }
    }

    func makeUIView(context: Context) -> Host {
        Host()
    }

    func updateUIView(_ view: Host, context: Context) {
        (view.layer as? EyePreviewLayer)?.connect(to: feed, contentMode: contentMode)
    }
}
#endif

/// 復号した画像を、複製せずに表示する層です。
final class EyePreviewLayer: CALayer {
    private var feed: EyePreviewFeed?
    /// 表示している画像です。表示している間は、復号器に使い回されないよう持ち続けます。
    private(set) var picture: CVPixelBuffer?

    @MainActor func connect(to feed: EyePreviewFeed, contentMode: ContentMode) {
        contentsGravity = contentMode == .fit ? .resizeAspect : .resizeAspectFill
        masksToBounds = true
        guard feed !== self.feed else { return }
        self.feed?.remove(self)
        self.feed = feed
        feed.add(self)
    }

    @MainActor func show(_ picture: CVPixelBuffer?) {
        CATransaction.begin()
        // コマが替わるたびに、前のコマと重ねて切り替える動きが付かないようにします。
        CATransaction.setDisableActions(true)
        contents = picture.flatMap { CVPixelBufferGetIOSurface($0) }?.takeUnretainedValue()
        CATransaction.commit()
        self.picture = picture
    }
}

/// 最新のコマを、表示する層に渡します。描画が遅れたときは、途中のコマを飛ばします。
final class EyePreviewFeed: @unchecked Sendable {
    private let lock = NSLock()
    // 以下は `lock` で守ります。
    private let layers = NSHashTable<EyePreviewLayer>.weakObjects()
    private var latest: EyeFrame?
    private var deliveryScheduled = false

    /// 受信中の最新のコマです。受信中でなければ `nil` です。
    var latestFrame: EyeFrame? { lock.withLock { latest } }

    /// 受信の知らせを反映します。受信中でなくなったら、表示しているコマを消します。
    func receive(_ event: EyeStreamEvent) {
        switch event {
        case .frame(let frame): update(frame)
        case .phase(.live): break
        case .phase: update(nil)
        }
    }

    @MainActor func add(_ layer: EyePreviewLayer) {
        let picture = lock.withLock {
            layers.add(layer)
            return latest?.pixelBuffer
        }
        layer.show(picture)
    }

    @MainActor func remove(_ layer: EyePreviewLayer) {
        lock.withLock { layers.remove(layer) }
    }

    private func update(_ frame: EyeFrame?) {
        let schedules = lock.withLock {
            latest = frame
            guard !deliveryScheduled, layers.anyObject != nil else { return false }
            deliveryScheduled = true
            return true
        }
        if schedules { DispatchQueue.main.async { self.deliver() } }
    }

    @MainActor private func deliver() {
        let (picture, targets) = lock.withLock {
            deliveryScheduled = false
            return (latest?.pixelBuffer, layers.allObjects)
        }
        for layer in targets { layer.show(picture) }
    }
}
