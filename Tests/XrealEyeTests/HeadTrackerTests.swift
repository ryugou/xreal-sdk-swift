import Foundation
import Network
import simd
import Testing
@testable import XrealEye

/// 模擬センサーとつないだ、頭の向きの追跡です。
struct HeadTrackerTests {
    /// 模擬センサーと追跡の組です。
    private struct Harness {
        let sensor: MockMotionSensor
        let tracker: HeadTracker
        let phases = LockedBox<[HeadTrackingPhase]>([])

        init(timing: EyeStreamTiming = EyeHarness.timing, head: SyntheticHead = SyntheticHead(),
             onPhase: @escaping @Sendable (HeadTrackingPhase) -> Void = { _ in }) async throws {
            sensor = MockMotionSensor(head: head)
            try await sensor.start()
            tracker = HeadTracker(endpoint: try sensor.endpoint(), timing: timing, mode: .threeDoF) { [phases] phase in
                onPhase(phase)
                phases.mutate { $0.append(phase) }
            }
        }

        var phase: HeadTrackingPhase? { phases.value.last }
        var interruptions: [GlassesInterruption] {
            phases.value.compactMap { if case .interrupted(let reason) = $0 { reason } else { nil } }
        }

        /// 正面から見た左右の向き（rad）です。左が正です。
        var heading: Double? { orientation()?.heading }
        /// 最後の値で、頭が止まっているかどうかです。その0.1秒後の見込みと比べます。
        var isStill: Bool {
            // 値がしばらく届いていなくても、最後の値の時刻と0.1秒後に抑えられる長さです。
            guard let last = orientation(predicting: -1000), let next = orientation(predicting: 1000) else { return false }
            return last.angle(to: next) < 0.01
        }

        func orientation(predicting interval: TimeInterval = 0) -> simd_quatd? {
            tracker.pose(predicting: interval).map { simd_quatd(vector: SIMD4<Double>($0.orientation.vector)) }
        }

        func startTracking() async {
            tracker.start()
            #expect(await waitUntil { phase == .tracking })
        }
    }

    @Test func 始めると接続して値が届いてから追跡中になる() async throws {
        let harness = try await Harness()
        #expect(harness.tracker.pose() == nil)
        await harness.startTracking()
        #expect(harness.phases.value == [.connecting, .tracking])
        #expect(harness.tracker.pose() != nil)
        harness.sensor.turn([0, 1, 0])
        #expect(await waitUntil { (harness.heading ?? 0) > 0.3 })
        harness.tracker.stop()
    }

    @Test func メガネには何も送らない() async throws {
        let harness = try await Harness()
        await harness.startTracking()
        harness.tracker.recenter()
        harness.tracker.mode = .zeroDoF
        harness.tracker.stop()
        #expect(await waitUntil { !harness.sensor.isConnected })
        #expect(harness.sensor.receivedByteCount == 0)
    }

    @Test func 止めると接続を閉じて姿勢を返さず始め直すと正面を決め直す() async throws {
        let harness = try await Harness()
        await harness.startTracking()
        harness.sensor.turn([0, 2, 0])
        #expect(await waitUntil { (harness.heading ?? 0) > 0.5 })
        harness.sensor.turn(.zero)
        harness.tracker.stop()
        #expect(await waitUntil { harness.phase == .stopped })
        #expect(harness.tracker.pose() == nil)
        #expect(await waitUntil { !harness.sensor.isConnected })
        await harness.startTracking()
        #expect(abs(harness.heading ?? 1) < 0.05)
        #expect(harness.phases.value == [.connecting, .tracking, .stopped, .connecting, .tracking])
    }

    @Test func 途切れた知らせを受けた処理の中で止めて始め直しても順に行い余分につながない() async throws {
        let target = LockedBox<HeadTracker?>(nil)
        let harness = try await Harness(onPhase: { phase in
            guard case .interrupted = phase else { return }
            target.value?.stop()
            target.value?.start()
        })
        target.mutate { $0 = harness.tracker }
        defer { target.mutate { $0 = nil } }
        await harness.startTracking()
        harness.sensor.sendCorruptHeader()
        #expect(await waitUntil { harness.phases.value.count == 6 })
        let reason = GlassesInterruption.messageTooLong(kind: 0x2836, length: 0xFFFF_FFF0, limit: 64 * 1024)
        #expect(harness.phases.value == [.connecting, .tracking, .interrupted(reason), .stopped, .connecting, .tracking])
        #expect(harness.sensor.connectionCount == 2)
    }

    @Test func 続けて始めても接続は1本だけ() async throws {
        let harness = try await Harness()
        harness.tracker.start()
        await harness.startTracking()
        harness.tracker.start()
        #expect(await waitUntil { (harness.heading ?? 1) < 1 })
        #expect(harness.sensor.connectionCount == 1)
    }

    @Test func 接続が切れると理由を知らせつながると同じ正面から続ける() async throws {
        let harness = try await Harness(timing: EyeHarness.timing { $0.connectTimeout = 1 })
        await harness.startTracking()
        harness.sensor.turn([0, 2, 0])
        #expect(await waitUntil { (harness.heading ?? 0) > 0.5 })
        harness.sensor.turn(.zero)
        #expect(await waitUntil { harness.isStill })
        let before = try #require(harness.orientation())
        // 混み合っていると、つながるまでにも、接続の期限を過ぎて途切れることがあります。ここから後の途切れを待ちます。
        let count = harness.interruptions.count
        harness.sensor.suspend()
        #expect(await waitUntil { harness.interruptions.dropFirst(count).first == .disconnected(nil) })
        #expect(harness.tracker.pose() == nil)
        // 待ち受けていない間は、接続を拒まれた理由に変わります。
        #expect(await waitUntil {
            harness.interruptions.contains(.connectionFailed(.ncm, .system(.posix(.ECONNREFUSED))))
        })
        try await harness.sensor.start()
        #expect(await waitUntil { harness.phase == .tracking })
        #expect(try #require(harness.orientation()).angle(to: before) < 0.05)
    }

    @Test func 値が届かなくなると理由を知らせて接続し直す() async throws {
        let harness = try await Harness(timing: EyeHarness.timing { $0.stallTimeout = 1; $0.retryDelays = [1] })
        await harness.startTracking()
        harness.sensor.setSilent(true)
        #expect(await waitUntil { harness.phase == .interrupted(.noData) })
        #expect(harness.tracker.pose() == nil)
        harness.sensor.setSilent(false)
        #expect(await waitUntil { harness.phase == .tracking })
        #expect(harness.sensor.connectionCount >= 2)
    }

    @Test func 上限を超える長さが届くと接続し直す() async throws {
        let harness = try await Harness()
        await harness.startTracking()
        harness.sensor.sendCorruptHeader()
        let expected = GlassesInterruption.messageTooLong(kind: 0x2836, length: 0xFFFF_FFF0, limit: 64 * 1024)
        #expect(await waitUntil { harness.interruptions == [expected] && harness.phase == .tracking })
        #expect(harness.sensor.connectionCount == 2)
    }

    @Test func OSの報告がないまま接続の期限が切れたときも理由を知らせて止められる() async throws {
        // OSが結果を報告する前に期限が切れるまで、接続し直させます。
        let harness = try await Harness(timing: EyeHarness.timing { $0.connectTimeout = 0; $0.tick = 0.0001; $0.retryDelays = [0.01] })
        harness.sensor.suspend()
        harness.tracker.start()
        #expect(await waitUntil { harness.interruptions.contains(.connectionFailed(.ncm, .timedOut)) })
        harness.tracker.stop()
        #expect(await waitUntil { harness.phase == .stopped })
        #expect(harness.phases.value.filter { $0 == .tracking }.isEmpty)
    }

    @Test func 解放すると接続を閉じる() async throws {
        let sensor = MockMotionSensor()
        try await sensor.start()
        let phase = LockedBox(HeadTrackingPhase.stopped)
        var tracker: HeadTracker? = HeadTracker(
            endpoint: try sensor.endpoint(), timing: EyeHarness.timing, mode: .threeDoF
        ) { new in phase.mutate { $0 = new } }
        tracker?.start()
        #expect(await waitUntil { phase.value == .tracking })
        tracker = nil
        #expect(await waitUntil { !sensor.isConnected })
    }

    @Test func 先の姿勢は渡した時間の分だけ進み長すぎる時間は抑え有限の数でない時間では求めない() async throws {
        let harness = try await Harness()
        await harness.startTracking()
        harness.sensor.turn([0, 2, 0])
        #expect(await waitUntil { (harness.heading ?? 0) > 0.2 })
        // 値が遅れて届いている間は、上限までの残りが短くなるため、遅れがなくなるまで待ちます。
        func leads(_ interval: TimeInterval, by range: ClosedRange<Double>) async -> Bool {
            await waitUntil {
                guard let now = harness.tracker.pose()?.orientation,
                      let ahead = harness.tracker.pose(predicting: interval)?.orientation else { return false }
                return range.contains(Double((now.inverse * ahead).angle))
            }
        }
        // 2 rad/sで回っているので、0.05秒先は0.1 rad、上限の0.1秒先は0.2 rad進みます。
        #expect(await leads(0.05, by: 0.07...0.13))
        #expect(await leads(10, by: 0.07...0.21))
        #expect(await leads(-10, by: 0...0.03))
        for interval in [TimeInterval.nan, .infinity, -.infinity] {
            #expect(harness.tracker.pose(predicting: interval) == nil)
        }
        #expect(harness.tracker.pose() != nil)
    }

    @Test func コマを撮影したときの姿勢を後から求める() async throws {
        let harness = try await Harness()
        await harness.startTracking()
        harness.sensor.turn([0, 1, 0])
        #expect(await waitUntil { (harness.heading ?? 0) > 0.2 })
        let (capturedAt, orientation) = harness.sensor.current
        #expect(await waitUntil { (harness.heading ?? 0) > orientation.heading + 0.3 })
        let frame = EyeFrame(
            pixelBuffer: try TestPicture.split(), receivedAt: Date(), capturedAt: capturedAt, sequence: 1)
        let pose = try #require(harness.tracker.pose(for: frame))
        #expect(simd_quatd(vector: SIMD4<Double>(pose.orientation.vector)).angle(to: orientation) < 0.01)
        harness.tracker.stop()
        #expect(await waitUntil { harness.phase == .stopped })
        #expect(harness.tracker.pose(for: frame) == nil)
    }

    @Test func 値が届いている間にいくつものスレッドから使っても姿勢が壊れない() async throws {
        let harness = try await Harness()
        await harness.startTracking()
        // 上を向いているので、水平を保つかどうかで、正面とする向きが変わります。
        harness.sensor.turn([1, 0, 0])
        #expect(await waitUntil { (harness.orientation()?.elevation ?? 0) > 0.5 })
        harness.sensor.turn(.zero)
        let broken = LockedBox(0)
        await repeatConcurrently(100_000) { [tracker = harness.tracker] index in
            if index % 4 == 0 {
                tracker.recenter(keepsHorizon: index % 8 == 0)
            } else if let pose = tracker.pose(), abs(pose.orientation.length - 1) > 0.001 {
                broken.mutate { $0 += 1 }
            }
        }
        #expect(broken.value == 0)
    }

    @Test func つながり方と経路と途切れた理由をログに出す() async throws {
        let log = PackageLog("HeadTracker")
        let harness = try await Harness()
        await harness.startTracking()
        harness.sensor.sendCorruptHeader()
        #expect(await waitUntil { !harness.interruptions.isEmpty && harness.phase == .tracking })
        harness.tracker.stop()
        let expected = [
            LoggedEvent(.notice, "connecting link=ncm failures=0"),
            LoggedEvent(.notice, "phase changed phase=tracking"),
            LoggedEvent(.error, "failed to track head: messageTooLong(kind: 10294, length: 4294967280, limit: 65536)"),
        ]
        try await log.expect(expected)
    }
}
