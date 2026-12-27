import CoreImage
import QuartzCore
import SwiftUI
import Testing
@testable import XrealEye

/// 画面に置いている間だけ、画面の大きさに合わせて描き続けることを確かめます。
@MainActor
struct GlassesSpaceViewTests {
    @Test func 画面に置いている間だけ描かせ置き直しても描かせる() async throws {
        let script = PoseScript(nil)
        var count = 0
        let screen = SpaceScreen(SpaceContent(calibration: .typical, displayMode: .mono, pose: script.answer) { _ in count += 1 })
        let parent = CALayer()
        screen.place(in: parent, size: .zero, scale: 2)
        #expect(parent.sublayers == nil)
        for size in [CGSize(width: 32, height: 18), CGSize(width: 48, height: 27)] {
            let start = count
            screen.place(in: parent, size: size, scale: 2)
            #expect(await waitUntil { count > start }, "大きさ \(size)")
            // 画面に出ていない層には、3枚出した後は更新が届きません。届かなくなってから置き直しても、また届くことを確かめます。
            var updates = 0
            for _ in 0..<20 where updates != script.intervals.count {
                updates = script.intervals.count
                try await Task.sleep(for: .milliseconds(100))
            }
            weak var placed: CAMetalLayer?
            do {
                let layer = try #require(parent.sublayers?.first as? CAMetalLayer)
                #expect(layer.frame == CGRect(origin: .zero, size: size))
                #expect(layer.drawableSize == CGSize(width: size.width * 2, height: size.height * 2))
                placed = layer
            }
            screen.remove()
            #expect(parent.sublayers == nil)
            // 更新を続けるスレッドが残っていると、層も残ります。
            #expect(await waitUntil { placed == nil })
        }
        let stopped = count
        try await Task.sleep(for: .milliseconds(200))
        #expect(count == stopped)
    }

    @Test func 部品がなくなると更新を止めて描く処理を手放す() async {
        weak var kept: Gate?
        do {
            let gate = Gate()
            kept = gate
            var count = 0
            let screen = SpaceScreen(SpaceContent(calibration: .typical, displayMode: .mono, pose: { _ in nil }) { _ in
                gate.open()
                count += 1
            })
            screen.place(in: CALayer(), size: CGSize(width: 32, height: 18), scale: 1)
            #expect(await waitUntil { count > 0 })
        }
        #expect(await waitUntil { kept == nil })
    }

    @Test func 別の窓に移すと層を作り直し窓から外すとなくす() throws {
        let area = CGRect(x: 0, y: 0, width: 32, height: 18)
        let host = SpaceHost(SpaceScreen(SpaceContent(calibration: .typical, displayMode: .mono, pose: { _ in nil }) { _ in }))
        host.frame = area
        #if os(macOS)
        let windows = (0..<2).map { _ in
            NSWindow(contentRect: area, styleMask: .borderless, backing: .buffered, defer: false)
        }
        windows.forEach { $0.isReleasedWhenClosed = false }
        let parents = windows.compactMap(\.contentView)
        func layer() -> CAMetalLayer? { host.layer?.sublayers?.first as? CAMetalLayer }
        #else
        let parents = (0..<2).map { _ in UIWindow(frame: area) }
        func layer() -> CAMetalLayer? { host.layer.sublayers?.first as? CAMetalLayer }
        #endif
        parents[0].addSubview(host)
        let first = try #require(layer())
        parents[1].addSubview(host)
        let second = try #require(layer())
        #expect(first !== second)
        #expect(first.superlayer == nil)
        host.removeFromSuperview()
        #expect(layer() == nil)
    }

    @Test func SwiftUIの画面に置くと画面の画素に合わせた大きさで描かせる() async throws {
        var sizes: [SIMD2<Int>] = []
        let host = ViewHost(GlassesSpaceView(tracker: HeadTracker { _ in }) { frame in
            sizes.append([frame.targets[0].texture.width, frame.targets[0].texture.height])
        })
        #expect(await waitUntil { !sizes.isEmpty })
        let layer = try #require(host.layer(CAMetalLayer.self))
        #expect(layer.bounds.size == CGSize(width: 120, height: 80))
        let layout = SpaceLayout(
            displayMode: .mono, calibration: .typical, width: Int(120 * layer.contentsScale), height: Int(80 * layer.contentsScale))
        #expect(sizes[0] == [layout.width, layout.height])
    }

    @Test func SwiftUIの画面に板だけを置いて更新する() async throws {
        let times = LockedBox<[TimeInterval]>([])
        let panel = try GlassesPanel.centered { time in
            times.mutate { $0.append(time) }
            return nil
        }
        let host = ViewHost(GlassesSpaceView(tracker: HeadTracker { _ in }, panels: [panel]))
        #expect(await waitUntil { !times.value.isEmpty })
        #expect(try #require(host.layer(CAMetalLayer.self)).pixelFormat == SpaceCompositor.screenFormat)
    }

    @Test func 映像を撮影したときの頭の向きで重ねられる() async throws {
        let sensor = MockMotionSensor()
        try await sensor.start()
        // 値が届かなくなっても、途切れたとはみなしません。
        let timing = EyeHarness.timing { $0.stallTimeout = 600 }
        let tracker = HeadTracker(endpoint: try sensor.endpoint(), timing: timing, mode: .threeDoF) { _ in }
        tracker.start()
        defer { tracker.stop() }
        let panel = try GlassesPanel(position: [-0.45, 0.1, -1], width: 0.03, picture: TestPicture.split(right: .red))
        let composer = FirstPersonComposer()
        let host = ViewHost(GlassesSpaceView(tracker: tracker, panels: [panel]).captured(by: composer))
        let picture = try TestPicture.blank(width: 320, height: 180)
        let image = CIImage(cvPixelBuffer: picture)
        #expect(await waitUntil { (try? composer.compose(image, EyeFrame(picture))).map { $0 !== image } ?? false })
        // 0.5秒で約29度回る途中の、約14度のところで撮影します。
        let start = sensor.turn([0, 1, 0], for: 0.5)
        let frame = EyeFrame(picture, capturedAt: start + 250_000_000)
        #expect(await waitUntil { (tracker.pose()?.orientation.angle(to: HeadPose.front.orientation) ?? 0) > 25 })
        let pose = try #require(tracker.pose(for: frame))
        #expect(abs(pose.orientation.angle(to: HeadPose.front.orientation) - 14.3) < 1)
        let shot = try TestTexture(drawing: composer.compose(image, frame))
        let expected = try #require(GlassesCalibration.typicalCamera.point(of: panel.position, for: pose))
        let error = await shot.offset(from: expected, weights: [1, 0, -1])
        #expect(error < 0.2, "ずれ\(error)画素")
        #expect(host.layer(CAMetalLayer.self) != nil)
    }

    @Test func 描く用意ができなければ理由をログに出し何も置かない() async throws {
        let log = PackageLog("GlassesSpaceView")
        let content = SpaceContent(calibration: .typical, displayMode: .mono, pose: { _ in nil }) { _ in }
        let screen = SpaceScreen(content, compositor: .failure(MetalUnavailable()))
        let parent = CALayer()
        screen.show(content)
        screen.place(in: parent, size: CGSize(width: 32, height: 18), scale: 1)
        #expect(parent.sublayers == nil)
        let expected = [LoggedEvent(.error, "failed to prepare drawing: MetalUnavailable()")]
        #expect(try await log.events(including: expected).filter { $0 == expected[0] }.count == 1)
    }
}
