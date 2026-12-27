import Foundation
import Metal
import QuartzCore
import Testing
@testable import XrealEye

/// 画面を更新するたびに、画像を描かせ、板の画像を受け取って、画面に出す流れを確かめます。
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
        await bench.refresh()
        #expect(bench.screen.color(x: 8, y: 4) == .red)
        for _ in 0..<3 { await bench.refresh(waiting: 0.05) }
        #expect(started == 2)
        #expect(bench.screen.color(x: 8, y: 4) == .red)
        gate.open()
        #expect(await waitUntil { finished == 2 })
        await bench.refresh(waiting: 0)
        #expect(bench.screen.color(x: 8, y: 4) == .blue)
    }

    @Test func 画面に出る時刻の姿勢を渡し追跡できない間は最後の姿勢を渡す() async throws {
        let turned = HeadPose.turned(left: 30)
        let script = PoseScript(nil)
        var frames: [GlassesSpaceFrame] = []
        let bench = try SpaceBench(width: 16, height: 9, displayMode: .mono, pose: script) { frames.append($0) }
        await bench.refresh()
        script.follow(turned)
        // 遅れて動く環境でも確かめられるよう、ずっと先に出るものとします。
        let before = CACurrentMediaTime()
        await bench.refresh(period: 100)
        script.follow(nil)
        await bench.refresh()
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
        for _ in 0..<3 { await bench.refresh() }
        #expect(bench.screen.color(x: 24, y: 4) == .red)
        bench.show(SpaceContent(calibration: .typical, displayMode: .stereo, pose: { _ in nil }) { frame in
            for (target, color) in zip(frame.targets, [PixelColor.red, .blue]) {
                try? await TestTexture(target.texture).fill { _, _ in color }
            }
        })
        await bench.refresh()
        #expect(bench.screen.color(x: 8, y: 4) == .red)
        #expect(bench.screen.color(x: 24, y: 4) == .blue)
    }

    @Test(arguments: [(GlassesDisplayMode.mono, GlassesDisplayMode.stereo), (.stereo, .mono)])
    func 見せ方を替えた直後は次を描き終えるまで前の画像を出す(before: GlassesDisplayMode, after: GlassesDisplayMode) async throws {
        let gate = Gate()
        let bench = try SpaceBench(width: 32, height: 9, displayMode: before) { frame in
            for target in frame.targets { try? await TestTexture(target.texture).fill { _, _ in .red } }
        }
        await bench.refresh()
        bench.show(SpaceContent(calibration: .typical, displayMode: after, pose: { _ in nil }) { _ in await gate.wait() })
        await bench.refresh(waiting: 0.05)
        #expect(bench.screen.color(x: 8, y: 4) == .red)
        #expect(bench.screen.color(x: 24, y: 4) == .red)
        gate.open()
    }

    @Test func 画面から外れる前に描き始めた画像は出さない() async throws {
        let gates = [Gate(), Gate(), Gate()]
        var (started, finished) = (0, 0)
        let bench = try SpaceBench(width: 16, height: 9, displayMode: .mono) { frame in
            let turn = started
            started += 1
            try? await TestTexture(frame.targets[0].texture).fill { _, _ in .red }
            await gates[turn].wait()
            finished += 1
        }
        func checkEmpty(waiting limit: TimeInterval) async throws {
            try await bench.screen.fill { _, _ in .blue }
            await bench.refresh(waiting: limit)
            #expect(bench.screen.color(x: 8, y: 4) == .black)
        }
        // 描き終えていた画像と、描いている間だった画像の両方を確かめます。
        try await checkEmpty(waiting: 0)
        gates[0].open()
        #expect(await waitUntil { finished == 1 })
        bench.close()
        try await checkEmpty(waiting: 0)
        #expect(started == 1)
        bench.open()
        try await checkEmpty(waiting: 0)
        bench.close()
        bench.open()
        gates[1].open()
        #expect(await waitUntil { finished == 2 })
        try await checkEmpty(waiting: 0.05)
        #expect(await waitUntil { started == 3 })
        gates[2].open()
    }

    @Test func 描く先を用意できない間は理由を1回だけログに出し用意できれば描く() async throws {
        let log = PackageLog("GlassesSpaceView")
        let longest = try #require(MTLCreateSystemDefaultDevice()).longestTextureSide
        // 片目の画像を16:9にすると、テクスチャにできない大きさになる画面です。
        let height = longest * 5 / 8
        let layout = SpaceLayout(displayMode: .stereo, calibration: .typical, width: 2, height: height)
        try #require(layout.width > longest)
        var count = 0
        let bench = try SpaceBench(width: 2, height: height, displayMode: .stereo) { _ in count += 1 }
        for _ in 0..<3 { await bench.refresh() }
        #expect(count == 0)
        bench.show(SpaceContent(calibration: .typical, displayMode: .mono, pose: { _ in nil }) { _ in count += 1 })
        await bench.refresh()
        #expect(count == 1)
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
        for _ in 0..<3 { await bench.refresh() }
        #expect(bench.screen.color(x: 8, y: 4) == .blue)
        exhausted.recover()
        await bench.refresh()
        #expect(bench.screen.color(x: 8, y: 4) == .red)
        #expect(try await log.count(of: LoggedEvent(.error, "failed to show frame: MetalUnavailable()")) == 1)
    }

    @Test func GPUが失敗して画面に出せなければ理由を1回だけログに出す() async throws {
        let log = PackageLog("GlassesSpaceView")
        // 合図が来ないまま待たせると、OSが約5秒で打ち切ります。ほかの試験を待たせないよう、命令の列を分けます。
        let compositor = try SpaceCompositor()
        let bench = try SpaceBench(width: 16, height: 9, displayMode: .mono, compositor: compositor) { _ in }
        let blocker = try #require(compositor.device.makeSharedEvent())
        for _ in 0..<2 { await bench.refresh(blocker: blocker) }
        // 合図を待たない命令が終われば、先に送った2つも終わっています。
        await bench.refresh()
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
        await bench.refresh()
        // 2枚目は、待っても描き終わりません。その後の更新では、待たずに出します。
        for (turn, limit) in [(Float(0.5), 0.05), (1, 10), (1.4, 10)] {
            script.follow(.turned(left: turn))
            let start = CACurrentMediaTime()
            await bench.refresh(waiting: limit)
            #expect(CACurrentMediaTime() - start < 5)
            await Scenery.check(bench.screen, displayMode: .stereo, for: .turned(left: turn))
        }
        #expect(started == 2)
        // 遅れて描き終えた2枚目は、次の更新で出します。1枚目では、左の端が足りません。
        gate.open()
        #expect(await waitUntil { finished == 2 })
        script.follow(.turned(left: 1.9))
        await bench.refresh(waiting: 0)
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
        await bench.refresh(period: 100)
        #expect(script.intervals.map { ($0 / 100).rounded() } == [1, 1])
        // 0.1秒しか待てなければ、先に100秒後の姿勢で1枚目を出し、200秒後に出る画像を描かせます。
        await bench.refresh(waiting: 0.1, period: 100)
        #expect(script.intervals.dropFirst(2).map { ($0 / 100).rounded() } == [1, 2])
        #expect(await waitUntil { displayTimes.count == 2 })
        #expect(((displayTimes[1] - displayTimes[0]) / 100).rounded() == 1)
        // 速く描き終えても、すぐには待つ形に戻しません。
        await bench.refresh(waiting: 0.1, period: 100)
        #expect(script.intervals.dropFirst(4).map { ($0 / 100).rounded() } == [1, 2])
        // 速く描き終えることが続けば、待つ形に戻します。ほかの試験と重なって遅れると、数え直しになります。
        var turns = 0
        repeat {
            turns += 1
            script.clear()
            #expect(await waitUntil { displayTimes.count == turns + 2 })
            await bench.refresh(waiting: 0.1, period: 100)
        } while script.intervals.map { ($0 / 100).rounded() } != [1, 1] && turns < 200
        #expect((2..<200).contains(turns))
    }

    @Test func 更新している間にほかのスレッドから内容を替えても壊れない() async throws {
        let contents = try [PixelColor.red, .blue].map { color in
            SpaceContent([try GlassesPanel.centered(color)]) { _ in }
        }
        let bench = try SpaceBench([])
        let isOver = LockedBox(false)
        async let changing: Void = {
            await repeatConcurrently(50_000) { index in
                bench.show(contents[index % 2])
                bench.close()
                bench.open()
            }
            isOver.mutate { $0 = true }
        }()
        while !isOver.value { await bench.refresh(waiting: 0.001) }
        await changing
        bench.show(contents[0])
        await bench.refresh()
        #expect(bench.screen.color(x: 32, y: 18) == .red)
    }

    // MARK: - 板

    @Test func 物体を描き終わらない間も板の画像と場所を更新する() async throws {
        let gate = Gate()
        var started = 0
        let colors: [PixelColor] = [.red, .blue, PixelColor(red: 250, green: 250, blue: 250)]
        let pictures = try colors.map { color in
            SharedPicture(buffer: try TestPicture.painted(width: 16, height: 9) { _, _ in color })
        }
        let shown = LockedBox(0)
        let panel = try GlassesPanel.centered { _ in
            defer { shown.mutate { $0 += 1 } }
            return pictures[shown.value].buffer
        }
        let bench = try SpaceBench([panel]) { _ in
            started += 1
            await gate.wait()
        }
        for (index, color) in colors.enumerated() {
            let side: Float = index == 1 ? -0.25 : 0.25
            try panel.move(to: [side, 0, -1])
            await bench.refresh(waiting: 0.05)
            let (here, there) = index == 1 ? (12, 52) : (52, 12)
            #expect(bench.screen.color(x: here, y: 18).isClose(to: color, tolerance: 1))
            #expect(bench.screen.color(x: there, y: 18) == .black)
        }
        #expect(started == 1)
        gate.open()
    }

    @Test func 画面に出る時刻を渡し画像を返さない間は前の画像を出し続ける() async throws {
        let picture = SharedPicture(buffer: try TestPicture.split())
        let times = LockedBox<[TimeInterval]>([])
        let panel = try GlassesPanel.centered { time in
            times.mutate { $0.append(time) }
            return times.value.count == 2 ? picture.buffer : nil
        }
        let bench = try SpaceBench([panel])
        await bench.refresh()
        #expect(bench.screen.colors.allSatisfy { $0 == .black })
        for _ in 0..<2 {
            let start = CACurrentMediaTime()
            await bench.refresh(waiting: 0, period: 100)
            // 期限までの余裕と、画面に出るまでの時間を足した時刻です。
            #expect((start + 100...CACurrentMediaTime() + 100.1).contains(times.value.last ?? 0))
            #expect(bench.screen.color(x: 26, y: 18) == .red)
            #expect(bench.screen.color(x: 38, y: 18) == .blue)
        }
        #expect(times.value.count == 3)
    }

    @Test func 板と描く処理は途中で外せる() async throws {
        let gate = Gate()
        var finished = 0
        let draw: @MainActor (GlassesSpaceFrame) async -> Void = { frame in
            try? await TestTexture(frame.targets[0].texture).fill { _, _ in .blue }
            if finished == 1 { await gate.wait() }
            finished += 1
        }
        let panel = try GlassesPanel.centered(.red)
        let bench = try SpaceBench([])
        bench.show(SpaceContent([panel], draw: draw))
        await bench.refresh()
        #expect(bench.screen.color(x: 2, y: 2) == .blue)
        #expect(bench.screen.color(x: 32, y: 18) == .red)
        bench.show(SpaceContent([], draw: draw))
        await bench.refresh(waiting: 0.05)
        #expect(bench.screen.color(x: 32, y: 18) == .blue)
        // 描く処理を外すと、描き終えた画像も、描いている間だった画像も出しません。
        bench.show(SpaceContent([panel]))
        await bench.refresh()
        #expect(bench.screen.color(x: 2, y: 2) == .black)
        #expect(bench.screen.color(x: 32, y: 18) == .red)
        gate.open()
        #expect(await waitUntil { finished == 2 })
        await bench.refresh()
        #expect(bench.screen.color(x: 2, y: 2) == .black)
    }

    @Test func 画面から外れている間は描く処理を外して戻しても描かせない() async throws {
        var count = 0
        let draw: @MainActor (GlassesSpaceFrame) async -> Void = { _ in count += 1 }
        let bench = try SpaceBench([], draw: draw)
        bench.close()
        bench.show(SpaceContent([]))
        bench.show(SpaceContent([], draw: draw))
        await bench.refresh()
        #expect(count == 0)
        bench.open()
        await bench.refresh()
        #expect(count == 1)
    }

    @Test func 画像を返す処理の中で板や描く内容を変えられる() async throws {
        let picture = SharedPicture(buffer: try TestPicture.split())
        let bench = try SpaceBench([])
        let holder = LockedBox<GlassesPanel?>(nil)
        let panel = try GlassesPanel.centered { _ in
            let panel = holder.value
            if let panel { try? panel.resize(width: panel.width + 0.001) }
            bench.show(SpaceContent(panel.map { [$0] } ?? []))
            return picture.buffer
        }
        holder.mutate { $0 = panel }
        bench.show(SpaceContent([panel]))
        // 更新が止まったときも試験を終えられるよう、終わりを待たずに回数を数えます。
        let count = LockedBox(0)
        Task {
            for _ in 0..<3 {
                await bench.refresh()
                count.mutate { $0 += 1 }
            }
        }
        try #require(await waitUntil { count.value == 3 })
        #expect(abs(panel.width - 0.403) < 1e-5)
        #expect(bench.screen.color(x: 26, y: 18) == .red)
        holder.mutate { $0 = nil }
    }
}
