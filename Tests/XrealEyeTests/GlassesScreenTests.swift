#if os(iOS)
import SwiftUI
import Testing
import UIKit
@testable import XrealEye

/// メガネの画面に出す表示を確かめます。試験では外部の画面を作れないため、代わりの窓に載せます。
@MainActor
struct GlassesScreenTests {
    @Test func iPhoneの環境の値を引き継ぎ画面で変わる値はメガネに合わせる() async throws {
        let stage = Stage()
        let screens = try TwoScreens(stage)
        let seen = try #require(stage.environment)
        #expect(seen.locale.identifier == "fr")
        #expect(seen[Stage.self] === stage)
        #expect(seen.colorScheme == .dark)
        #expect(seen.displayScale == 1)
        #expect(seen.horizontalSizeClass == .regular)
        #expect(seen.verticalSizeClass == .regular)
        let label = try #require(screens.label())
        #expect(label.traitCollection.userInterfaceStyle == .dark)
    }

    @Test func 画面の端まで使い何も描いていないところは黒にする() async throws {
        let screens = try TwoScreens(Stage())
        let drawn = try TestPicture.rendering(of: screens.glasses.layer)
        let white = PixelColor(red: 255, green: 255, blue: 255)
        for (x, y, expected) in [(0, 0, white), (159, 0, white), (80, 45, .black), (0, 89, .black), (159, 89, .black)] {
            #expect(PixelProbe.color(in: drawn, x: x, y: y) == expected)
        }
    }

    @Test func iPhone側の値の変化と動きが伝わる() async throws {
        let stage = Stage()
        let screens = try TwoScreens(stage)
        stage.place = 1
        #expect(await waitUntil { stage.places.last == 1 })
        #expect(stage.places.allSatisfy { $0 == 0 || $0 == 1 })
        withAnimation(.linear(duration: 0.3)) { stage.place = 2 }
        #expect(await waitUntil { stage.places.last == 2 })
        #expect(stage.places.contains { $0 > 1 && $0 < 2 })
        withExtendedLifetime(screens) {}
    }

    @Test func 出さない間と部品を外した後は表示が消える() async throws {
        let stage = Stage()
        let screens = try TwoScreens(stage)
        #expect(await waitUntil { stage.isShown })
        stage.isEnabled = false
        #expect(await waitUntil { !stage.isShown })
        stage.place = 3
        stage.isEnabled = true
        #expect(await waitUntil { stage.isShown && stage.places.last == 3 })
        stage.isPlaced = false
        #expect(await waitUntil { !stage.isShown })
        withExtendedLifetime(screens) {}
    }

    @Test func 見えている間だけメガネの画面を使い上に別の画面を重ねても続ける() async throws {
        let stage = Stage()
        let screens = try TwoScreens(stage)
        let controller = screens.controller
        #expect(controller.needsScreen)
        stage.isEnabled = false
        #expect(await waitUntil { !controller.needsScreen })
        stage.isEnabled = true
        #expect(await waitUntil { controller.needsScreen })
        stage.path = [1]
        #expect(await waitUntil { !controller.needsScreen })
        stage.path = []
        #expect(await waitUntil { controller.needsScreen })
        stage.isCovered = true
        #expect(await waitUntil { controller.presentedViewController != nil })
        // 試験の窓では全画面の重ね合わせが終わらないため、隠れたという知らせを直接送ります。
        controller.viewDidDisappear(false)
        #expect(controller.needsScreen)
    }
}

/// iPhone側で変える値と、メガネの表示が見た値です。
@MainActor @Observable
private final class Stage {
    var place = 0.0
    var isEnabled = true
    var isPlaced = true
    var path: [Int] = []
    var isCovered = false
    @ObservationIgnored var places: [Double] = []
    @ObservationIgnored var environment: EnvironmentValues?
    @ObservationIgnored var isShown = false
}

private struct PhoneContent: View {
    @Bindable var stage: Stage

    var body: some View {
        NavigationStack(path: $stage.path) {
            Group {
                if stage.isPlaced {
                    Color.clear.glassesScreen(isEnabled: stage.isEnabled) { GlassesContent(place: stage.place) }
                }
            }
            .navigationDestination(for: Int.self) { _ in Color.clear }
        }
        .fullScreenCover(isPresented: $stage.isCovered) { Color.clear }
        .environment(\.locale, Locale(identifier: "fr"))
        .environment(stage)
    }
}

/// 上の端に白い帯を描き、見えた値を記録します。
private struct GlassesContent: View, Animatable {
    var place: Double
    @Environment(Stage.self) private var stage
    @Environment(\.self) private var environment

    nonisolated var animatableData: Double {
        get { place }
        set { place = newValue }
    }

    var body: some View {
        let _ = stage.places.append(place)
        let _ = stage.environment = environment
        VStack(spacing: 0) {
            Color.white.frame(height: 20)
            Label()
            Spacer(minLength: 0)
        }
        .onAppear { stage.isShown = true }
        .onDisappear { stage.isShown = false }
    }

    struct Label: UIViewRepresentable {
        func makeUIView(context: Context) -> UILabel { UILabel() }
        func updateUIView(_ label: UILabel, context: Context) {}
    }
}

/// iPhoneの画面に部品を置き、そのメガネ用の表示を、別の窓に載せます。
@MainActor
private struct TwoScreens {
    let phone = UIWindow(frame: CGRect(x: 0, y: 0, width: 60, height: 120))
    let glasses = UIWindow(frame: CGRect(x: 0, y: 0, width: 160, height: 90))
    let controller: GlassesScreenController<GlassesContent>

    init(_ stage: Stage) throws {
        Self.set(phone, scale: 3, sizeClass: .compact)
        phone.rootViewController = UIHostingController(rootView: PhoneContent(stage: stage))
        phone.isHidden = false
        phone.layoutIfNeeded()
        controller = try #require(Self.search(phone.rootViewController))
        Self.set(glasses, scale: 1, sizeClass: .regular)
        glasses.backgroundColor = .red
        controller.host.additionalSafeAreaInsets.top = 10
        glasses.rootViewController = controller.host
        glasses.isHidden = false
        glasses.layoutIfNeeded()
    }

    func label() -> UILabel? { Self.search(glasses) }

    private static func set(_ window: UIWindow, scale: CGFloat, sizeClass: UIUserInterfaceSizeClass) {
        window.traitOverrides.userInterfaceStyle = .light
        window.traitOverrides.displayScale = scale
        window.traitOverrides.horizontalSizeClass = sizeClass
        window.traitOverrides.verticalSizeClass = sizeClass
    }

    private static func search(_ controller: UIViewController?) -> GlassesScreenController<GlassesContent>? {
        if let found = controller as? GlassesScreenController<GlassesContent> { return found }
        return controller?.children.lazy.compactMap(search).first
    }

    private static func search(_ view: UIView) -> UILabel? {
        if let label = view as? UILabel { return label }
        return view.subviews.lazy.compactMap(search).first
    }
}
#endif
