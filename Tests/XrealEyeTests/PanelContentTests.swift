import Observation
import SwiftUI
import Testing
@testable import XrealEye

/// SwiftUIの表示を、板に映す画像にすることを確かめます。
@MainActor
struct PanelContentTests {
    private static func content(width: CGFloat, @ViewBuilder _ content: @escaping () -> some View) -> PanelContent {
        PanelContent(width: width) { AnyView(content()) }
    }

    /// 表示の中の位置（ポイント）の色です。
    private static func color(_ content: PanelContent, x: Int, y: Int) -> PixelColor? {
        content.latest.flatMap { PixelProbe.color(in: $0, x: x * 3, y: y * 3) }
    }

    @Test func 上下左右を保ち1ポイントを3画素で描く() throws {
        let content = Self.content(width: 40) {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Color(cgColor: PixelColor.red.cgColor)
                    Color(cgColor: PixelColor.blue.cgColor)
                }
                Color.clear
            }
            .frame(height: 20)
        }
        let picture = try #require(content.latest)
        #expect((CVPixelBufferGetWidth(picture), CVPixelBufferGetHeight(picture)) == (120, 60))
        #expect(Self.color(content, x: 10, y: 5) == .red)
        #expect(Self.color(content, x: 30, y: 5) == .blue)
        #expect(Self.color(content, x: 10, y: 15) == .black)
    }

    @Test func 大きな表示は長い辺を4096画素に収める() throws {
        let content = Self.content(width: 2000) {
            HStack(spacing: 0) {
                Color(cgColor: PixelColor.red.cgColor)
                Color(cgColor: PixelColor.blue.cgColor)
            }
            .frame(height: 500)
        }
        let picture = try #require(content.latest)
        #expect((CVPixelBufferGetWidth(picture), CVPixelBufferGetHeight(picture)) == (4096, 1024))
        // 縮めても、全体を描きます。
        #expect(PixelProbe.color(in: picture, x: 2040, y: 1023) == .red)
        #expect(PixelProbe.color(in: picture, x: 2056, y: 1023) == .blue)
        #expect(PixelProbe.color(in: picture, x: 4095, y: 1023) == .blue)
    }

    @Test func 高さが0の表示は透明な1画素の高さで描く() throws {
        let picture = try #require(Self.content(width: 20) { Color.red.frame(height: 0) }.latest)
        #expect((CVPixelBufferGetWidth(picture), CVPixelBufferGetHeight(picture)) == (60, 1))
        #expect(PixelProbe.color(in: picture, x: 30, y: 0) == .black)
    }

    @Test func 暗い画面用の配色で描く() throws {
        let content = Self.content(width: 20) { Color.primary.frame(height: 20) }
        let color = try #require(Self.color(content, x: 10, y: 10))
        #expect(color.red > 200)
    }

    @available(iOS 17.2, macOS 14.2, *)
    @Test func Observableの値が変わると描き直す() async throws {
        let model = Model()
        let content = Self.content(width: 20) { model.color.frame(height: 20) }
        #expect(Self.color(content, x: 10, y: 10) == .red)
        // 透明にしたときに、使い回した入れ物に残っている前の画像を出しません。
        for expected in [PixelColor.blue, .red, .black, .blue, .black] {
            model.color = expected == .black ? .clear : Color(cgColor: expected.cgColor)
            #expect(await waitUntil { Self.color(content, x: 10, y: 10) == expected }, "\(expected)")
        }
    }

    @Test func ObservableObjectの値が変わると描き直す() async throws {
        let model = OldModel()
        let content = Self.content(width: 20) { OldModelView(model: model) }
        #expect(Self.color(content, x: 10, y: 10) == .red)
        model.color = Color(cgColor: PixelColor.blue.cgColor)
        #expect(await waitUntil { Self.color(content, x: 10, y: 10) == .blue })
    }

    @Test func 値が変わらなければ描き直さない() async throws {
        let model = OldModel()
        let content = Self.content(width: 20) { OldModelView(model: model) }
        model.color = Color(cgColor: PixelColor.blue.cgColor)
        #expect(await waitUntil { Self.color(content, x: 10, y: 10) == .blue })
        let picture = content.latest
        try await Task.sleep(for: .milliseconds(100))
        #expect(content.latest === picture)
    }

    @Test func 描く間に状態が変わる表示は変わった後の大きさで描く() throws {
        let picture = try #require(Self.content(width: 20) { GrowingView() }.latest)
        #expect((CVPixelBufferGetWidth(picture), CVPixelBufferGetHeight(picture)) == (60, 120))
        for y in [1, 118] { #expect(PixelProbe.color(in: picture, x: 30, y: y) == .blue) }
    }

    @Test func 描いている途中の画像を渡さず描き終えた画像を書き換えない() async throws {
        let model = OldModel()
        let content = Self.content(width: 20) { OldModelView(model: model) }
        let first = try #require(content.latest)
        model.color = Color(cgColor: PixelColor.blue.cgColor)
        #expect(await waitUntil { Self.color(content, x: 10, y: 10) == .blue })
        #expect(PixelProbe.color(in: first, x: 30, y: 30) == .red)
    }

    @Test nonisolated func 画像を替えている間もほかのスレッドから読める() async {
        let output = PanelOutput()
        for _ in 1...5 {
            // 替えながら作ると、手放した画像のメモリーを次の画像が使い、壊れていても読めてしまいます。先に作っておきます。
            let pictures = LockedBox((0..<30_000).compactMap { _ in
                var created: CVPixelBuffer?
                CVPixelBufferCreate(nil, 1, 1, kCVPixelFormatType_32BGRA, nil, &created)
                return created.map { SharedPicture(buffer: $0) }
            })
            await repeatConcurrently(4) { thread in
                if thread == 0 {
                    for _ in 0..<30_000 { pictures.mutate { output.buffer = $0.removeLast().buffer } }
                } else {
                    for _ in 0..<60_000 { _ = output.buffer.map(CVPixelBufferGetWidth) }
                }
            }
            #expect(output.buffer.map(CVPixelBufferGetWidth) == 1)
        }
    }

    @Test(arguments: [(nil, 0.25), (200, 0.5)] as [(CGFloat?, Float)])
    func 板の幅に合わせて1ミリか決めたポイント数で描き半透明の濃さも保つ(points: CGFloat?, edge: Float) async throws {
        let back = try GlassesPanel(position: [0, 0, -1], width: 0.4) {
            Color(cgColor: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)).frame(height: 200)
        }
        // 幅は、省くと400ポイントです。
        let height = (points ?? 400) / 2
        let front = try GlassesPanel(position: [0, 0, -1], width: 0.4, points: points) {
            HStack(spacing: 0) {
                Color(cgColor: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.6)).frame(width: 100, height: height)
                Color.clear
            }
        }
        let bench = try SpaceBench(width: 320, height: 180, displayMode: .mono, panels: [back, front])
        await bench.refresh()
        let eyes = [GlassesCalibration.typical.centerEye]
        await bench.screen.compare(with: .facing(.front, distance: 1, size: [0.4, 0.2]), through: eyes, tolerance: 2) { place, _ in
            if abs(place.x - edge) < 0.01 { return nil }
            let level: UInt8 = place.x < edge ? 102 : 255
            return PixelColor(red: level, green: level, blue: level)
        }
    }

    @Test func 別のスレッドで板を手放してもメインスレッドで片付ける() async throws {
        let isMain = LockedBox<Bool?>(nil)
        var panel: GlassesPanel? = try {
            let keeper = Keeper { isMain.mutate { $0 = Thread.isMainThread } }
            return try GlassesPanel(position: [0, 0, -1], width: 0.1) {
                Color.red.frame(height: 20).onAppear { _ = keeper }
            }
        }()
        let last = LockedBox(panel)
        panel = nil
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                last.mutate { $0 = nil }
                continuation.resume()
            }
        }
        #expect(await waitUntil { isMain.value != nil })
        #expect(isMain.value == true)
    }
}

@Observable
private final class Model {
    var color = Color(cgColor: PixelColor.red.cgColor)
}

private final class OldModel: ObservableObject {
    @Published var color = Color(cgColor: PixelColor.red.cgColor)
}

private struct OldModelView: View {
    @ObservedObject var model: OldModel

    var body: some View { model.color.frame(height: 20) }
}

/// 現れると、高さと色を変えます。
private struct GrowingView: View {
    @State private var isGrown = false

    var body: some View {
        Color(cgColor: (isGrown ? PixelColor.blue : .red).cgColor)
            .frame(height: isGrown ? 40 : 10)
            .onAppear { isGrown = true }
    }
}

/// なくなるときに知らせます。
private final class Keeper {
    private let onEnd: () -> Void

    init(_ onEnd: @escaping () -> Void) { self.onEnd = onEnd }

    deinit { onEnd() }
}
