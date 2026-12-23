import Foundation
import Metal
import QuartzCore
import Testing
@testable import XrealEye

/// 画面を更新するたびに、画像を描かせて、画面に出す流れを確かめます。
@MainActor
struct SpaceLoopTests {
    @Test func 描き終わるまで次を描かせず前の画像を残す() async throws {
        let gate = Gate()
        var (started, finished) = (0, 0)
        let bench = try SpaceBench(width: 16, height: 9, displayMode: .mono) { frame in
            started += 1
            let color: PixelColor = started == 1 ? .red : .blue
            try? await TestTexture(frame.targets[0].texture).fill { _, _ in color }
            if started == 2 { await gate.wait() }
            finished += 1
        }
        #expect(await bench.refresh())
        #expect(bench.screen.color(x: 8, y: 4) == .red)
        for _ in 0..<3 { #expect(await bench.refresh(waiting: 0.05)) }
        #expect(started == 2)
        #expect(bench.screen.color(x: 8, y: 4) == .red)
        gate.open()
        #expect(await waitUntil { finished == 2 })
        #expect(await bench.refresh(waiting: 0))
        #expect(bench.screen.color(x: 8, y: 4) == .blue)
    }

    @Test func 画面に出る時刻の姿勢を渡し追跡できない間は最後の姿勢を渡す() async throws {
        let turned = HeadPose.turned(left: 30)
        let script = PoseScript(nil)
        var frames: [GlassesSpaceFrame] = []
        let bench = try SpaceBench(width: 16, height: 9, displayMode: .mono, pose: script) { frames.append($0) }
        #expect(await bench.refresh())
        script.follow(turned)
        // 遅れて動く環境でも確かめられるよう、ずっと先に出るものとします。
        let before = CACurrentMediaTime()
        #expect(await bench.refresh(period: 100))
        script.follow(nil)
        #expect(await bench.refresh())
        #expect(frames.map(\.pose) == [.front, turned, turned])
        #expect((before + 100...CACurrentMediaTime() + 131).contains(frames[1].displayTime))
        // 描かせるときと出すときに、それぞれ画面に出るまでの時間を渡して、姿勢を求めます。描き終えたら、期限を待たずに出します。
        #expect(script.intervals.count == 6)
        #expect(script.intervals[2...3].allSatisfy { (100...131).contains($0) })
    }

    @Test func 描く内容と見せ方を途中で替える() async throws {
        let bench = try SpaceBench(width: 32, height: 9, displayMode: .mono) { frame in
            try? await TestTexture(frame.targets[0].texture).fill { _, _ in .red }
        }
        // 使い終わったテクスチャがたまってから替えます。
        for _ in 0..<3 { #expect(await bench.refresh()) }
        #expect(bench.screen.color(x: 24, y: 4) == .red)
        bench.show(SpaceContent(calibration: .typical, displayMode: .stereo, pose: { _ in nil }) { frame in
            for (target, color) in zip(frame.targets, [PixelColor.red, .blue]) {
                try? await TestTexture(target.texture).fill { _, _ in color }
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
            try? await TestTexture(frame.targets[0].texture).fill { _, _ in .red }
        }
        try await bench.screen.fill { _, _ in .blue }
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

    @Test func 描き終わらない間は前の画像をいまの向きに合わせて出し直す() async throws {
        let gate = Gate()
        var (started, finished) = (0, 0)
        let script = PoseScript(.front)
        let bench = try Scenery.bench(width: 320, height: 90, displayMode: .stereo, pose: script) { frame in
            started += 1
            await Scenery.draw(frame)
            if started == 2 { await gate.wait() }
            finished += 1
        }
        #expect(await bench.refresh())
        // 2枚目は、待っても描き終わりません。その後の更新では、待たずに出します。
        for (turn, limit) in [(Float(0.5), 0.05), (1, 10), (1.4, 10)] {
            script.follow(.turned(left: turn))
            let start = CACurrentMediaTime()
            #expect(await bench.refresh(waiting: limit))
            #expect(CACurrentMediaTime() - start < 5)
            await Scenery.check(bench.screen, displayMode: .stereo, for: .turned(left: turn))
        }
        #expect(started == 2)
        // 遅れて描き終えた2枚目は、次の更新で出します。1枚目では、左の端が足りません。
        gate.open()
        #expect(await waitUntil { finished == 2 })
        script.follow(.turned(left: 1.9))
        #expect(await bench.refresh(waiting: 0))
        await Scenery.check(bench.screen, displayMode: .stereo, for: .turned(left: 1.9))
    }

    @Test func 間に合いそうになければ前の画像を先に出してから次の更新に出る画像を描かせる() async throws {
        let script = PoseScript(.front)
        var displayTimes: [Double] = []
        let bench = try Scenery.bench(width: 32, height: 9, displayMode: .stereo, pose: script) { frame in
            displayTimes.append(frame.displayTime)
            // 1枚目だけ、描くのに時間がかかります。
            if displayTimes.count == 1 { try? await Task.sleep(for: .milliseconds(200)) }
        }
        #expect(await bench.refresh(period: 100))
        #expect(script.intervals.map { ($0 / 100).rounded() } == [1, 1])
        // 0.1秒しか待てなければ、先に100秒後の姿勢で1枚目を出し、200秒後に出る画像を描かせます。
        #expect(await bench.refresh(waiting: 0.1, period: 100))
        #expect(script.intervals.dropFirst(2).map { ($0 / 100).rounded() } == [1, 2])
        #expect(await waitUntil { displayTimes.count == 2 })
        #expect(((displayTimes[1] - displayTimes[0]) / 100).rounded() == 1)
        // 速く描き終えても、すぐには待つ形に戻しません。
        #expect(await bench.refresh(waiting: 0.1, period: 100))
        #expect(script.intervals.dropFirst(4).map { ($0 / 100).rounded() } == [1, 2])
        // 速く描き終えることが続けば、待つ形に戻します。ほかの試験と重なって遅れると、数え直しになります。
        var turns = 0
        repeat {
            turns += 1
            script.clear()
            #expect(await waitUntil { displayTimes.count == turns + 2 })
            #expect(await bench.refresh(waiting: 0.1, period: 100))
        } while script.intervals.map { ($0 / 100).rounded() } != [1, 1] && turns < 200
        #expect((2..<200).contains(turns))
    }
}
