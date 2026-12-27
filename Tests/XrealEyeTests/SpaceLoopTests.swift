import Foundation
import Metal
import QuartzCore
import simd
import Testing
@testable import XrealEye

/// 画面を更新するたびに、画像を描かせて、画面に出す流れを確かめます。
@MainActor
struct SpaceLoopTests {
    @Test func 描き終わるまで次を描かせず前の画像を残す() async throws {
        let gate = Gate()
        var count = 0
        let bench = try SpaceBench(width: 16, height: 9, displayMode: .mono) { frame in
            count += 1
            let color: PixelColor = count == 1 ? .red : .blue
            try? await TestTexture.fill(frame.targets[0].texture) { _, _ in color }
            if count == 2 { await gate.wait() }
        }
        #expect(await bench.refresh())
        #expect(bench.screen.color(x: 8, y: 4) == .red)
        for _ in 0..<3 { #expect(await !bench.refresh(waiting: 0.05)) }
        #expect(count == 2)
        #expect(bench.screen.color(x: 8, y: 4) == .red)
        gate.open()
        #expect(await bench.refresh())
        #expect(bench.screen.color(x: 8, y: 4) == .blue)
    }

    @Test func 間に合った画像を優先し間に合わなければ遅れて描き終えた画像を出す() async throws {
        let colors: [PixelColor] = [.red, .blue, .red, .blue]
        let gates = colors.map { _ in Gate() }
        var (started, finished) = (0, 0)
        let bench = try SpaceBench(width: 16, height: 9, displayMode: .mono) { frame in
            let turn = started
            started += 1
            try? await TestTexture.fill(frame.targets[0].texture) { _, _ in colors[turn] }
            await gates[turn].wait()
            finished += 1
        }
        #expect(await !bench.refresh(waiting: 0))
        gates[0].open()
        #expect(await waitUntil { finished == 1 })
        // 1枚目は遅れたため、間に合った2枚目を出します。
        gates[1].open()
        #expect(await bench.refresh())
        #expect(bench.screen.color(x: 8, y: 4) == .blue)
        #expect(await !bench.refresh(waiting: 0))
        gates[2].open()
        #expect(await waitUntil { finished == 3 })
        // 4枚目が間に合わないため、遅れた3枚目を出します。
        #expect(await bench.refresh(waiting: 0.05))
        #expect(bench.screen.color(x: 8, y: 4) == .red)
        gates[3].open()
    }

    @Test func 画面に出る時刻の姿勢を渡し追跡できない間は最後の姿勢を渡す() async throws {
        let requests = Requests()
        let turned = HeadPose(orientation: simd_quatf(angle: 0.5, axis: [0, 1, 0]))
        var frames: [GlassesSpaceFrame] = []
        let bench = try SpaceBench(width: 16, height: 9, displayMode: .mono, pose: requests.answer) { frames.append($0) }
        #expect(await bench.refresh())
        requests.pose = turned
        // 遅れて動く環境でも確かめられるよう、ずっと先に出るものとします。
        let before = CACurrentMediaTime()
        #expect(await bench.refresh(displayedIn: 100))
        requests.pose = nil
        #expect(await bench.refresh())
        #expect(frames.map(\.pose) == [.front, turned, turned])
        #expect((before + 100...CACurrentMediaTime() + 100).contains(frames[1].displayTime))
        #expect((90...100).contains(requests.intervals[1]))
    }

    @Test func 描く内容と見せ方を途中で替える() async throws {
        let bench = try SpaceBench(width: 32, height: 9, displayMode: .mono) { frame in
            try? await TestTexture.fill(frame.targets[0].texture) { _, _ in .red }
        }
        #expect(await bench.refresh())
        #expect(bench.screen.color(x: 24, y: 4) == .red)
        bench.show(SpaceContent(calibration: .typical, displayMode: .stereo, pose: { _ in nil }) { frame in
            for (target, color) in zip(frame.targets, [PixelColor.red, .blue]) {
                try? await TestTexture.fill(target.texture) { _, _ in color }
            }
        })
        #expect(await bench.refresh())
        #expect(bench.screen.color(x: 8, y: 4) == .red)
        #expect(bench.screen.color(x: 24, y: 4) == .blue)
    }

    @Test func 画面から外れる前に描き始めた画像は出さない() async throws {
        let gates = [Gate(), Gate(), Gate()]
        var (started, finished) = (0, 0)
        let bench = try SpaceBench(width: 16, height: 9, displayMode: .mono) { _ in
            let turn = started
            started += 1
            await gates[turn].wait()
            finished += 1
        }
        // 描き終えていた画像と、描いている間だった画像の両方を確かめます。
        #expect(await !bench.refresh(waiting: 0))
        gates[0].open()
        #expect(await waitUntil { finished == 1 })
        bench.close()
        #expect(await !bench.refresh(waiting: 0))
        #expect(started == 1)
        bench.open()
        #expect(await !bench.refresh(waiting: 0))
        bench.close()
        bench.open()
        gates[1].open()
        #expect(await waitUntil { finished == 2 })
        #expect(await !bench.refresh(waiting: 0.05))
        #expect(started == 3)
        gates[2].open()
    }

    @Test func 描く先を用意できない間は理由を1回だけログに出し用意できれば描く() async throws {
        let log = PackageLog("GlassesSpaceView")
        let longest = try #require(MTLCreateSystemDefaultDevice()).longestTextureSide
        // 片目の画像を16:9にすると、テクスチャにできない大きさになる画面です。
        let height = longest * 5 / 8
        let layout = SpaceLayout(displayMode: .stereo, calibration: .typical, width: 2, height: height)
        try #require(layout.width > longest)
        let bench = try SpaceBench(width: 2, height: height, displayMode: .stereo) { _ in }
        for _ in 0..<3 { #expect(await !bench.refresh()) }
        bench.show(SpaceContent(calibration: .typical, displayMode: .mono, pose: { _ in nil }) { _ in })
        #expect(await bench.refresh())
        let reason = UnsupportedTextureSize(width: layout.width, height: layout.height)
        #expect(try await log.count(of: LoggedEvent(.error, "failed to prepare frame: \(reason)")) == 1)
    }

    @Test func 画面に出す命令を作れない間は理由を1回だけログに出し作れれば出す() async throws {
        let log = PackageLog("GlassesSpaceView")
        let compositor = try SpaceCompositor()
        let bench = try SpaceBench(width: 16, height: 9, displayMode: .mono, compositor: compositor) { frame in
            try? await TestTexture.fill(frame.targets[0].texture) { _, _ in .red }
        }
        try await TestTexture.fill(bench.screen.texture) { _, _ in .blue }
        let exhausted = ExhaustedQueue(compositor.context.queue)
        for _ in 0..<3 { #expect(await !bench.refresh()) }
        #expect(bench.screen.color(x: 8, y: 4) == .blue)
        exhausted.recover()
        #expect(await bench.refresh())
        #expect(bench.screen.color(x: 8, y: 4) == .red)
        #expect(try await log.count(of: LoggedEvent(.error, "failed to show frame: MetalUnavailable()")) == 1)
    }

    @Test func GPUが失敗して画面に出せなければ理由を1回だけログに出す() async throws {
        let log = PackageLog("GlassesSpaceView")
        // 合図が来ないまま待たせると、OSが約5秒で打ち切ります。ほかの試験を待たせないよう、命令の列を分けます。
        let compositor = try SpaceCompositor()
        let bench = try SpaceBench(width: 16, height: 9, displayMode: .mono, compositor: compositor) { _ in }
        let blocker = try #require(compositor.device.makeSharedEvent())
        for _ in 0..<2 { #expect(await bench.refresh(blocker: blocker)) }
        // 合図を待たない命令が終われば、先に送った2つも終わっています。
        #expect(await bench.refresh())
        let expected = LoggedEvent(.error, "failed to show frame: \(MTLCommandBufferErrorDomain) \(MTLCommandBufferError.timeout.rawValue)")
        #expect(try await log.count(of: expected) == 1)
    }
}

/// 頭の姿勢を求められた時刻を記録し、決めた姿勢を返します。
private final class Requests: @unchecked Sendable {
    private let lock = NSLock()
    private var log: [TimeInterval] = []
    private var current: HeadPose?

    var pose: HeadPose? {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }
    var intervals: [TimeInterval] { lock.withLock { log } }

    func answer(_ interval: TimeInterval) -> HeadPose? {
        lock.withLock {
            log.append(interval)
            return current
        }
    }
}
