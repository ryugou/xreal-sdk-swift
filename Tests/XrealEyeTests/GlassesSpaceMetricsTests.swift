import Foundation
import Metal
import Testing
@testable import XrealEye

/// 画面への出し方を計測し、約1秒ごとに知らせることを確かめます。
@MainActor
struct GlassesSpaceMetricsTests {
    /// 0.1秒ごとに更新される画面の、`turn` 回目の更新です。
    ///
    /// - Parameters:
    ///   - drawingTime: 新しい画像を出すときの、描くのにかかった時間です。
    ///   - ahead: 画面に出る何秒前に、頭の姿勢を求めたかです。
    private static func update(_ turn: Int, drawingTime: TimeInterval? = nil, ahead: TimeInterval = 0.15) -> SpaceUpdate {
        let displayTime = 1000 + Double(turn) / 10
        return SpaceUpdate(
            deadline: displayTime - 0.1, displayTime: displayTime, posedTime: displayTime - ahead, drawingTime: drawingTime)
    }

    @Test func 間に合わなかった更新と飛ばした更新を数える() throws {
        var meter = SpaceMeter()
        var results: [GlassesSpaceMetrics?] = []
        // 0回目は、計測を始める時刻だけに使います。4回目と5回目は知らせが届かず、7回目は期限を過ぎ、8回目は命令を終えられません。
        for turn in [0, 1, 2, 3, 6, 7, 8, 9, 10] {
            let update = Self.update(turn)
            let late: TimeInterval = [0: 1, 7: 0.001][turn] ?? 0
            results.append(meter.add(update, finishedTime: turn == 8 ? nil : update.deadline + late))
        }
        #expect(results.dropLast().allSatisfy { $0 == nil })
        let metrics = try #require(results.last ?? nil)
        #expect((metrics.refreshCount, metrics.missedRefreshCount) == (10, 4))
        #expect(abs(metrics.duration - 1) < 1e-6)
    }

    @Test func 一秒を過ぎた更新でまとめ次はそこから数える() throws {
        var meter = SpaceMeter()
        var results: [GlassesSpaceMetrics] = []
        for turn in [0, 5, 12] + Array(13...22) {
            let update = Self.update(turn, drawingTime: turn <= 12 ? 0.02 : nil)
            meter.add(update, finishedTime: update.deadline).map { results.append($0) }
        }
        #expect(results.map(\.refreshCount) == [12, 10])
        #expect(results.map(\.missedRefreshCount) == [10, 0])
        #expect(results.map(\.frameCount) == [2, 0])
        #expect(results.map { ($0.duration * 10).rounded() } == [12, 10])
        #expect(results.map { ($0.averagePredictionTime * 100).rounded() } == [15, 15])
    }

    @Test func 描く時間は新しい画像だけから求める() throws {
        var meter = SpaceMeter()
        var results: [GlassesSpaceMetrics] = []
        for turn in 0...20 {
            let update = Self.update(turn, drawingTime: [0: 5, 2: 0.02, 3: 0.07, 7: 0.03][turn], ahead: turn <= 10 ? 0.12 : 0.16)
            meter.add(update, finishedTime: update.deadline).map { results.append($0) }
        }
        try #require(results.count == 2)
        #expect(results[0].frameCount == 3)
        #expect(abs(results[0].averageDrawingTime - 0.04) < 1e-6)
        #expect(results[0].longestDrawingTime == 0.07)
        #expect((results[1].frameCount, results[1].averageDrawingTime, results[1].longestDrawingTime) == (0, 0, 0))
        #expect(results.map { ($0.averagePredictionTime * 100).rounded() } == [12, 16])
    }

    @Test func 更新の間隔が分からなくても数える() throws {
        var meter = SpaceMeter()
        var last: GlassesSpaceMetrics?
        for turn in 0...4 {
            let displayTime = Double(turn) / 4
            last = meter.add(
                SpaceUpdate(deadline: displayTime, displayTime: displayTime, posedTime: displayTime, drawingTime: nil),
                finishedTime: displayTime)
        }
        #expect(last?.refreshCount == 4)
        #expect(last?.missedRefreshCount == 0)
    }

    /// 計測した値を受け取る内容です。
    private nonisolated static func content(
        draw: (@MainActor (GlassesSpaceFrame) async -> Void)? = nil, onMetrics: (@MainActor (GlassesSpaceMetrics) -> Void)?
    ) -> SpaceContent {
        SpaceContent(calibration: .typical, displayMode: .mono, pose: { _ in nil }, draw: draw, onMetrics: onMetrics)
    }

    @Test func 新しく描いた画像の枚数と描く時間を渡す() async throws {
        let gate = Gate()
        var (started, received) = (0, [GlassesSpaceMetrics]())
        let bench = try SpaceBench(width: 16, height: 9, displayMode: .mono)
        bench.show(Self.content { _ in
            started += 1
            try? await Task.sleep(for: .milliseconds(started == 3 ? 100 : 50))
            if started == 4 { await gate.wait() }
        } onMetrics: { received.append($0) })
        // 画面の更新の間隔を100秒とみなし、どの呼び出しも1回分の更新にします。1回目は、計測を始める時刻だけに使います。
        for _ in 0..<3 { await bench.refresh(period: 100) }
        // 4枚目は描き終わらないので、前の画像を出し直します。
        await bench.refresh(waiting: 0.05, period: 130)
        await bench.refresh(waiting: 32, period: 100)
        gate.open()
        // 試験が遅れて1秒を過ぎれば、2回に分けて届きます。
        #expect(await waitUntil { received.map(\.refreshCount).reduce(0, +) == 4 })
        #expect(received.map(\.frameCount).reduce(0, +) == 2)
        #expect(received.map(\.missedRefreshCount).reduce(0, +) == 0)
        #expect((0.1..<10).contains(received.map(\.longestDrawingTime).max() ?? 0))
        #expect(received.allSatisfy { (100..<132.1).contains($0.averagePredictionTime) })
    }

    /// GPUは、合図を約5秒しか待ちません。メインスレッドがふさがっていても間に合うように、その外で動かします。
    @Test nonisolated func GPUが期限に遅れた更新を数える() async throws {
        let received = LockedBox<[GlassesSpaceMetrics]>([])
        let bench = try SpaceBench(width: 16, height: 9, displayMode: .mono)
        bench.show(Self.content { metrics in received.mutate { $0.append(metrics) } })
        let blocker = try #require(bench.screen.texture.device.makeSharedEvent())
        for _ in 0..<2 { await bench.refresh(period: 100) }
        // GPUは、合図があるまで、次の画面を描き始められません。次の画面の期限を過ぎてから、合図を出します。
        await bench.refresh(period: 100, blocker: blocker)
        await bench.refresh(waiting: 0.05, period: 130, releasing: blocker)
        await bench.refresh(waiting: 32, period: 100)
        #expect(await waitUntil { received.value.map(\.refreshCount).reduce(0, +) == 4 })
        #expect(received.value.map(\.missedRefreshCount).reduce(0, +) == 1)
        #expect(received.value.allSatisfy { ($0.frameCount, $0.longestDrawingTime) == (0, 0) })
    }

    @Test(arguments: [false, true])
    func 受け取る処理を付け直したときと画面に置き直したときは計測をやり直す(isReplaced: Bool) async throws {
        var received: [GlassesSpaceMetrics] = []
        let measuring = Self.content { received.append($0) }
        let bench = try SpaceBench(width: 16, height: 9, displayMode: .mono)
        bench.show(measuring)
        for limit in [10.0, 20] { await bench.refresh(waiting: limit, period: 1000) }
        if isReplaced {
            bench.close()
            bench.open()
        } else {
            bench.show(Self.content(onMetrics: nil))
            await bench.refresh(waiting: 30, period: 1000)
            bench.show(measuring)
        }
        await bench.refresh(waiting: 50, period: 1000)
        // 続けて受け取っていれば、処理が替わっても、計測をやり直しません。
        bench.show(measuring)
        await bench.refresh(waiting: 90, period: 1000)
        #expect(await waitUntil { received.count >= 2 })
        // やり直さないと、20秒後の更新から数えるので、30秒台の値が届きます。
        #expect(received.map { ($0.duration / 10).rounded(.down) } == [1, 4])
        #expect(received.map(\.refreshCount) == [1, 1])
    }

    @Test func 部品に付けた処理へ渡す() {
        var count = 0
        let view = GlassesSpaceView(tracker: HeadTracker { _ in }).onMetrics { count += $0.refreshCount }
        view.content.onMetrics?(GlassesSpaceMetrics(
            duration: 1, refreshCount: 60, missedRefreshCount: 0, frameCount: 0, averageDrawingTime: 0, longestDrawingTime: 0,
            averagePredictionTime: 0))
        #expect(count == 60)
    }
}
