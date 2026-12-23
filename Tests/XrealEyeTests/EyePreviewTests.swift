import CoreVideo
import Foundation
import SwiftUI
import Testing
@testable import XrealEye

/// 受信中の映像の表示を確かめます。
@MainActor
struct EyePreviewTests {
    @Test func 受信中の映像を複数の層に表示し止めると消す() async throws {
        let harness = try await EyeHarness()
        let layers = [EyePreviewLayer(), EyePreviewLayer()]
        for layer in layers { layer.connect(to: harness.client.preview, contentMode: .fit) }
        #expect(layers.allSatisfy { $0.picture == nil })
        harness.client.start()
        #expect(await waitUntil { layers.allSatisfy { $0.picture != nil } })
        for layer in layers {
            let picture = try #require(layer.picture)
            #expect(PixelProbe.matches(picture, left: .red, right: .blue))
            #expect(layer.contents != nil)
        }
        _ = await harness.client.stopAndConfirm()
        #expect(await waitUntil { layers.allSatisfy { $0.picture == nil && $0.contents == nil } })
    }

    @Test func 途切れると表示を消す() async throws {
        let harness = try await EyeHarness(timing: EyeHarness.timing { $0.retryDelays = [60] }) {
            $0.closeVideoAfterFrames = 10
        }
        let layer = EyePreviewLayer()
        layer.connect(to: harness.client.preview, contentMode: .fit)
        harness.client.start()
        #expect(await waitUntil { layer.picture != nil })
        #expect(await harness.waitForInterruption { _ in true })
        #expect(await waitUntil { layer.picture == nil })
        harness.client.stop()
    }

    @Test func 受信の途中で置いた層にも最新のコマを表示する() async throws {
        let feed = EyePreviewFeed()
        let picture = try TestPicture.split()
        feed.receive(Self.frame(picture))
        let layer = EyePreviewLayer()
        layer.connect(to: feed, contentMode: .fit)
        #expect(layer.picture === picture)
    }

    @Test func 続けて届いたコマは最後の1枚を表示する() async throws {
        let feed = EyePreviewFeed()
        let layer = EyePreviewLayer()
        layer.connect(to: feed, contentMode: .fit)
        let pictures = try (0..<5).map { _ in try TestPicture.split() }
        for picture in pictures { feed.receive(Self.frame(picture)) }
        #expect(await waitUntil { layer.picture === pictures.last })
    }

    @Test func 受信のスレッドとほかのスレッドから同時に使っても混ざらない() async throws {
        let feed = EyePreviewFeed()
        let layer = EyePreviewLayer()
        layer.connect(to: feed, contentMode: .fit)
        let frames = try (0..<2).map { sequence in
            EyeFrame(pixelBuffer: try TestPicture.split(), receivedAt: Date(), sequence: UInt64(sequence))
        }
        let mixed = LockedBox(0)
        await repeatConcurrently(20_000) { index in
            feed.receive(.frame(frames[index % 2]))
            guard let latest = feed.latestFrame, latest.pixelBuffer !== frames[Int(latest.sequence)].pixelBuffer else { return }
            mixed.mutate { $0 += 1 }
        }
        #expect(mixed.value == 0)
        feed.receive(.frame(frames[0]))
        #expect(await waitUntil { layer.picture === frames[0].pixelBuffer })
    }

    @Test func 別の受信に替えると前の受信のコマを表示しない() async throws {
        let (first, second) = (EyePreviewFeed(), EyePreviewFeed())
        let layer = EyePreviewLayer()
        layer.connect(to: first, contentMode: .fit)
        first.receive(Self.frame(try TestPicture.split()))
        #expect(await waitUntil { layer.picture != nil })
        layer.connect(to: second, contentMode: .fit)
        #expect(layer.picture == nil)
        let witness = EyePreviewLayer()
        witness.connect(to: first, contentMode: .fit)
        let late = try TestPicture.split()
        first.receive(Self.frame(late))
        #expect(await waitUntil { witness.picture === late })
        #expect(layer.picture == nil)
    }

    /// 横長の映像を正方形の枠に置き、上端と中央の画素を確かめます。
    @Test(arguments: [(ContentMode.fit, PixelColor.black, PixelColor.black), (.fill, .red, .blue)])
    func 枠に合わせて全体を収めるか広げて切る(mode: ContentMode, topLeft: PixelColor, topRight: PixelColor) throws {
        let feed = EyePreviewFeed()
        feed.receive(Self.frame(try TestPicture.split(width: 128, height: 64)))
        let layer = EyePreviewLayer()
        layer.bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
        layer.position = CGPoint(x: 50, y: 50)
        layer.connect(to: feed, contentMode: mode)
        let drawn = try TestPicture.rendering(of: layer)
        let seen = [(40, 5), (60, 5), (40, 50), (60, 50)].map { PixelProbe.color(in: drawn, x: $0.0, y: $0.1) }
        for (color, expected) in zip(seen, [topLeft, topRight, .red, .blue]) {
            #expect(try #require(color).isClose(to: expected, tolerance: 8))
        }
    }

    @Test func 画面に置くと渡した受信の映像を表示する() async throws {
        let client = EyeStreamClient { _ in }
        let screen = PreviewScreen(EyePreview(client, contentMode: .fill))
        let layer = try #require(screen.previewLayer())
        #expect(layer.contentsGravity == .resizeAspectFill)
        #expect(layer.bounds.size == PreviewScreen.size)
        let picture = try TestPicture.split()
        client.preview.receive(Self.frame(picture))
        #expect(await waitUntil { layer.picture === picture })
    }

    private static func frame(_ picture: CVPixelBuffer) -> EyeStreamEvent {
        .frame(EyeFrame(pixelBuffer: picture, receivedAt: Date(), sequence: 1))
    }
}

/// SwiftUIの部品を、画面に出さずに組み立てます。
@MainActor
private struct PreviewScreen {
    static let size = CGSize(width: 120, height: 80)
    #if os(macOS)
    private let host: NSHostingView<EyePreview>

    init(_ preview: EyePreview) {
        host = NSHostingView(rootView: preview)
        host.frame = CGRect(origin: .zero, size: Self.size)
        host.layoutSubtreeIfNeeded()
    }

    func previewLayer() -> EyePreviewLayer? { Self.search(host) }

    private static func search(_ view: NSView) -> EyePreviewLayer? {
        if let layer = view.layer as? EyePreviewLayer { return layer }
        return view.subviews.lazy.compactMap(search).first
    }
    #else
    private let window = UIWindow(frame: CGRect(origin: .zero, size: Self.size))

    init(_ preview: EyePreview) {
        window.rootViewController = UIHostingController(rootView: preview.ignoresSafeArea())
        window.isHidden = false
        window.layoutIfNeeded()
    }

    func previewLayer() -> EyePreviewLayer? { Self.search(window) }

    private static func search(_ view: UIView) -> EyePreviewLayer? {
        if let layer = view.layer as? EyePreviewLayer { return layer }
        return view.subviews.lazy.compactMap(search).first
    }
    #endif
}
