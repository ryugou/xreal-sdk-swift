import Combine
import CoreVideo
import SwiftUI

/// SwiftUIの表示を、使う値が変わるたびに画像にします。
@MainActor
final class PanelContent {
    /// 1ポイントを、何画素で描くかです。
    private static var density: CGFloat { 3 }
    /// 画像の長い辺の上限（画素）です。大きな板で、メモリーを使いすぎないようにします。
    private static var longestSide: CGFloat { 4096 }

    /// 表示の中の `Button` です。
    nonisolated let buttons = PanelButtons()
    private let renderer: MainThreadValue<ImageRenderer<PanelRoot>>
    private let buffers = PictureBuffers()
    private var changes: AnyCancellable?
    private var failures = FailureLog("GlassesPanel", "draw content")
    private nonisolated let output = PanelOutput()

    /// - Parameter width: 表示の幅（ポイント）です。
    init(width: CGFloat, content: @escaping () -> AnyView) {
        let renderer = ImageRenderer(content: PanelRoot(width: width, buttons: buttons, content: content))
        if #available(iOS 17.2, macOS 14.2, *) { renderer.isObservationEnabled = true }
        self.renderer = MainThreadValue(renderer)
        draw()
    }

    /// 最後に描いた画像です。どのスレッドからでも読めます。
    nonisolated var latest: CVPixelBuffer? { output.buffer }

    private func draw() {
        // 描く間に状態を変える表示があります。大きさは変わる前のものが届くため、描かずに一度呼び、落ち着かせます。
        renderer.value.render(rasterizationScale: Self.density) { _, _ in }
        renderer.value.render(rasterizationScale: Self.density) { size, draw in
            buttons.resize(to: size)
            let scale = min(Self.density, Self.longestSide / max(size.width, size.height, 1))
            // 表示の高さが0のときは、透明な1画素の高さにします。
            let pixels = [size.width, size.height].map { max(Int(($0 * scale).rounded(.up)), 1) }
            let drawn = failures.attempt {
                let buffer = try buffers.buffer(width: pixels[0], height: pixels[1])
                try buffer.draw { context in
                    context.scaleBy(x: scale, y: scale)
                    draw(context)
                }
                return buffer
            }
            // 描けなければ、次に値が変わって描き直すまで、前の画像を出し続けます。
            if let drawn { output.buffer = drawn }
        }
        // 描くだけでも、変わったという知らせが届きます。描いた後に受け取り直して捨てないと、描き直し続けます。
        // 知らせは、値が変わる前に届くことがあるため、次の順番が来てから描きます。続けて届いた分は、1回にまとめます。
        changes = renderer.value.objectWillChange.debounce(for: 0, scheduler: DispatchQueue.main).sink { [weak self] in
            MainActor.assumeIsolated { self?.draw() }
        }
    }
}

/// 板に映す表示です。`body` の中で組み立てると、使う値の変化をSwiftUIが知らせます。
private struct PanelRoot: View {
    let width: CGFloat
    let buttons: PanelButtons
    let content: () -> AnyView

    var body: some View {
        content()
            .frame(width: width)
            .environment(\.colorScheme, .dark)
            .buttonStyle(PanelButtonStyle(buttons: buttons))
            .coordinateSpace(PanelButtonStyle.space)
            .onPreferenceChange(PanelButtonSpots.self) { [buttons] in buttons.place($0) }
    }
}

/// 最後に描いた画像です。
final class PanelOutput: @unchecked Sendable {
    private let lock = NSLock()
    private var latest: CVPixelBuffer?

    var buffer: CVPixelBuffer? {
        get { lock.withLock { latest } }
        set { lock.withLock { latest = newValue } }
    }
}

/// メインスレッドでだけ使うものです。画面に出すスレッドで最後に手放されても、メインスレッドで片付けます。
private final class MainThreadValue<Value>: @unchecked Sendable {
    @MainActor var value: Value { stored }
    private let stored: Value

    @MainActor init(_ value: Value) { stored = value }

    deinit {
        let last = Last(value: stored)
        DispatchQueue.main.async { withExtendedLifetime(last) {} }
    }

    private struct Last: @unchecked Sendable { let value: Value }
}
