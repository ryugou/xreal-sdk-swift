import SwiftUI
#if os(iOS)
import UIKit

extension View {
    /// メガネの画面に、iPhoneの画面とは別の表示を出します。
    ///
    /// メガネをつないでいて、このビューが見えている間、`content` をメガネの画面いっぱいに出します。移動先の画面やほかのタブに隠れている間は出しません。何も描いていないところは黒になり、メガネでは透けて見えます。
    ///
    /// iPhoneの画面から環境の値を引き継ぎます。ただし、配色は暗い画面用に、拡大率などはメガネの画面に合わせます。操作は受け付けません。
    ///
    /// - Parameters:
    ///   - isEnabled: 表示を出すかどうかです。`false` の間は、iPhoneの画面がそのままメガネに映ります。
    ///   - content: メガネの画面に出す表示です。
    public func glassesScreen<Content: View>(isEnabled: Bool = true, @ViewBuilder content: () -> Content) -> some View {
        background {
            GlassesScreenAnchor(content: isEnabled ? content() : nil)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
    }
}

private let log = EventLog("glassesScreen")

/// iPhoneの画面に置く、大きさのない部品です。見えている間、メガネの画面に窓を出します。
private struct GlassesScreenAnchor<Content: View>: UIViewControllerRepresentable {
    let content: Content?

    func makeUIViewController(context: Context) -> GlassesScreenController<Content> {
        GlassesScreenController()
    }

    func updateUIViewController(_ controller: GlassesScreenController<Content>, context: Context) {
        withTransaction(context.transaction) {
            controller.show(content.map { GlassesScreenContent(content: $0, inherited: context.environment) })
        }
    }

    static func dismantleUIViewController(_ controller: GlassesScreenController<Content>, coordinator: ()) {
        controller.show(nil)
    }
}

/// iOSから渡される外部の画面に、窓を置きます。
///
/// iOS 26以前は、外部の画面が自動で渡されます。iOS 27のSDKで作ったアプリには、登録している間だけ渡されます。
final class GlassesScreenController<Content: View>: UIViewController {
    private let model: GlassesScreenModel<Content>
    private var hasContent = false
    private var isVisible = false
    /// メガネの画面を使うかどうかです。
    var needsScreen: Bool { hasContent && isVisible }
    private var window: UIWindow?
    /// メガネの画面いっぱいに置く、表示の入れ物です。画面がつなぎ直されても、同じものを新しい窓に載せます。
    private(set) lazy var host: UIViewController = {
        let host = UIHostingController(rootView: GlassesScreenRoot(model: model))
        host.safeAreaRegions = []
        host.view.backgroundColor = .black
        return host
    }()
    /// iOS 27以降の `UISceneAccessoryRegistration` です。古いiOSにはない型なので、`NSObject` として持ちます。
    private var registration: NSObject?

    init() {
        model = GlassesScreenModel()
        super.init(nibName: nil, bundle: nil)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(sceneWillConnect), name: UIScene.willConnectNotification, object: nil)
        center.addObserver(self, selector: #selector(sceneDidDisconnect), name: UIScene.didDisconnectNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// 表示を替えます。`nil` を渡すと、窓を閉じます。
    func show(_ content: GlassesScreenContent<Content>?) {
        model.content = content
        hasContent = content != nil
        update()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isVisible = true
        update()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // 上に別の画面を重ねただけなら、表示を続けます。画面の移動やタブの切り替えで隠れたときは閉じます。
        isVisible = presentedViewController != nil
        update()
    }

    private func update() {
        requestScene(needsScreen)
        if !needsScreen {
            close()
        } else if window == nil, let scene = UIApplication.shared.connectedScenes.lazy.compactMap(Self.glassesScene).first {
            open(in: scene)
        }
    }

    @objc private func sceneWillConnect(_ notification: Notification) {
        guard needsScreen, let scene = Self.glassesScene(notification.object) else { return }
        open(in: scene)
    }

    @objc private func sceneDidDisconnect(_ notification: Notification) {
        guard let scene = Self.glassesScene(notification.object), window?.windowScene === scene else { return }
        close()
    }

    private static func glassesScene(_ scene: Any?) -> UIWindowScene? {
        guard let scene = scene as? UIWindowScene, scene.session.role == .windowExternalDisplayNonInteractive else { return nil }
        return scene
    }

    private func open(in scene: UIWindowScene) {
        // 端が切れる画面のために縮小する処理を止め、画素を1対1で出します。
        scene.screen.overscanCompensation = .none
        close()
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.isHidden = false
        self.window = window
        let size = scene.screen.nativeBounds.size
        log.notice("screen opened", ["width": Int(size.width), "height": Int(size.height)])
    }

    private func close() {
        guard let window else { return }
        window.rootViewController = nil
        window.isHidden = true
        self.window = nil
        log.notice("screen closed")
    }

    /// iOS 27以降で、外部の画面を渡してもらうかどうかを伝えます。
    private func requestScene(_ isEnabled: Bool) {
        #if compiler(>=6.4)
        guard #available(iOS 27, *) else { return }
        if let registration = registration as? UISceneAccessoryRegistration {
            registration.isEnabled = isEnabled
        } else if isEnabled {
            let configuration = UISceneConfiguration(name: nil, sessionRole: .windowExternalDisplayNonInteractive)
            configuration.delegateClass = GlassesSceneDelegate.self
            registration = registerSceneAccessory(.externalNonInteractive(sceneConfiguration: configuration))
        }
        #endif
    }
}

/// 登録に必要な、場面の担当です。窓は `GlassesScreenController` が置くため、何もしません。
private final class GlassesSceneDelegate: UIResponder, UIWindowSceneDelegate {}

/// いま出す表示です。iPhone側の `withAnimation` がメガネの表示にも伝わるよう、窓に渡し直さず、値の変化として伝えます。
@MainActor @Observable private final class GlassesScreenModel<Content: View> {
    var content: GlassesScreenContent<Content>?
}

private struct GlassesScreenRoot<Content: View>: View {
    let model: GlassesScreenModel<Content>

    var body: some View { model.content }
}

/// iPhoneの画面の環境の値を引き継ぎ、メガネの画面で変わる値だけを置き換えた表示です。
struct GlassesScreenContent<Content: View>: View {
    let content: Content
    let inherited: EnvironmentValues
    @Environment(\.displayScale) private var displayScale
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        content
            .environment(\.colorScheme, .dark)
            .environment(\.displayScale, displayScale)
            .environment(\.horizontalSizeClass, horizontalSizeClass)
            .environment(\.verticalSizeClass, verticalSizeClass)
            .environment(\.self, inherited)
    }
}
#endif
