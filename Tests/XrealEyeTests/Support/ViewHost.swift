import QuartzCore
import SwiftUI

/// SwiftUIの部品を、画面に出さずに組み立てます。
@MainActor
struct ViewHost<Content: View> {
    static var size: CGSize { CGSize(width: 120, height: 80) }
    #if os(macOS)
    private let host: NSHostingView<Content>
    private let window: NSWindow

    init(_ content: Content) {
        host = NSHostingView(rootView: content)
        window = NSWindow(
            contentRect: CGRect(origin: .zero, size: Self.size), styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        update()
    }

    /// 変わった状態を、すぐに反映します。
    func update() { host.layoutSubtreeIfNeeded() }

    func layer<Layer: CALayer>(_ type: Layer.Type) -> Layer? { Self.search(host) }

    private static func search<Layer: CALayer>(_ view: NSView) -> Layer? {
        if let layer = view.layer.flatMap(find) as Layer? { return layer }
        return view.subviews.lazy.compactMap { search($0) }.first
    }
    #else
    private let window = UIWindow(frame: CGRect(origin: .zero, size: Self.size))

    init(_ content: Content) {
        window.rootViewController = UIHostingController(rootView: content.ignoresSafeArea())
        window.isHidden = false
        update()
    }

    /// 変わった状態を、すぐに反映します。
    func update() { window.layoutIfNeeded() }

    func layer<Layer: CALayer>(_ type: Layer.Type) -> Layer? { Self.search(window) }

    private static func search<Layer: CALayer>(_ view: UIView) -> Layer? {
        if let layer = find(in: view.layer) as Layer? { return layer }
        return view.subviews.lazy.compactMap { search($0) }.first
    }
    #endif

    /// ビューの層か、その層に直接入れた層です。
    private static func find<Layer: CALayer>(in layer: CALayer) -> Layer? {
        ([layer] + (layer.sublayers ?? [])).lazy.compactMap { $0 as? Layer }.first
    }
}
