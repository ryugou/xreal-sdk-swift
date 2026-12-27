import SwiftUI

/// 板に映すSwiftUIの表示の中にある、`Button` の場所と動きです。どのスレッドからでも使えます。
final class PanelButtons: ObservableObject, @unchecked Sendable {
    /// `Button` 1つ分の動きです。描き直すと変わることがあるため、最後に描いたときのものを持ちます。
    @MainActor
    final class Action {
        fileprivate var configuration: PrimitiveButtonStyleConfiguration?
    }

    /// `Button` 1つ分の場所です。
    struct Spot: Equatable, Sendable {
        let action: Action
        /// 表示の中の範囲です。単位はポイントです。
        let frame: CGRect

        static func == (one: Spot, other: Spot) -> Bool { one.action === other.action && one.frame == other.frame }
    }

    /// 指している `Button` です。見た目を変えるために使います。
    @MainActor @Published private(set) var pointed: Action?

    private let lock = NSLock()
    // 以下は `lock` で守ります。
    /// 表示の大きさです。単位はポイントです。
    private var size = CGSize.zero
    /// 奥のものから並びます。
    private var spots: [Spot] = []
    private var latest: Action?

    func resize(to size: CGSize) { lock.withLock { self.size = size } }

    func place(_ spots: [Spot]) { lock.withLock { self.spots = spots } }

    /// 指しているところを伝えます。
    ///
    /// - Parameter place: 表示の中の場所です。左上を(0, 0)、右下を(1, 1)とします。指していなければ `nil` です。
    func point(at place: SIMD2<Float>?) {
        let isChanged = lock.withLock {
            let action = place.flatMap(action(at:))
            defer { latest = action }
            return action !== latest
        }
        guard isChanged else { return }
        DispatchQueue.main.async { [self] in pointed = lock.withLock { latest } }
    }

    /// この場所の `Button` を押します。
    ///
    /// - Returns: `Button` がなければ `false` です。
    @MainActor
    func press(at place: SIMD2<Float>) -> Bool {
        guard let configuration = lock.withLock({ action(at: place) })?.configuration else { return false }
        configuration.trigger()
        return true
    }

    /// `lock` を持っている間に呼びます。
    private func action(at place: SIMD2<Float>) -> Action? {
        let point = CGPoint(x: CGFloat(place.x) * size.width, y: CGFloat(place.y) * size.height)
        return spots.last { $0.frame.contains(point) }?.action
    }
}

/// `Button` の場所を伝え、指している間は見た目を変えるスタイルです。
struct PanelButtonStyle: PrimitiveButtonStyle {
    /// 板に映す表示の、左上を原点とする座標です。
    static let space = NamedCoordinateSpace.named("XrealEye.GlassesPanel")

    let buttons: PanelButtons

    func makeBody(configuration: Configuration) -> some View {
        PanelButton(configuration: configuration, buttons: buttons)
    }
}

/// 板の中の `Button` の場所を集めます。
struct PanelButtonSpots: PreferenceKey {
    static let defaultValue: [PanelButtons.Spot] = []

    static func reduce(value: inout [PanelButtons.Spot], nextValue: () -> [PanelButtons.Spot]) { value += nextValue() }
}

private struct PanelButton: View {
    /// 指している間に敷く四角の、ボタンからはみ出す幅です。角の丸みも、同じ大きさにします。
    private static let highlightMargin: CGFloat = 12
    private static let highlightOpacity = 0.3

    let configuration: PrimitiveButtonStyleConfiguration
    @ObservedObject var buttons: PanelButtons
    @State private var action = PanelButtons.Action()
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        action.configuration = configuration
        return label
    }

    private var label: some View {
        configuration.label
            .foregroundStyle(isEnabled ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
            .background {
                if buttons.pointed === action {
                    RoundedRectangle(cornerRadius: Self.highlightMargin).fill(.white.opacity(Self.highlightOpacity))
                        .padding(-Self.highlightMargin)
                }
            }
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: PanelButtonSpots.self,
                        value: isEnabled ? [PanelButtons.Spot(action: action, frame: proxy.frame(in: PanelButtonStyle.space))] : [])
                }
            }
    }
}
