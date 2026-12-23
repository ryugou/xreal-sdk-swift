import Foundation
import Testing
@testable import XrealEye

/// 映像の受信とメガネの操作が、1本の制御の接続を分け合うことを確かめます。
struct ControlConnectionTests {
    /// 同じ模擬メガネを相手にする、映像の受信とメガネの操作の組です。
    private struct Harness {
        let eye: EyeHarness
        let control: GlassesControl
        let phases = LockedBox<[GlassesControlPhase]>([])

        init(controlTiming: EyeStreamTiming = EyeHarness.timing,
             behavior: @Sendable (inout MockGlasses.Behavior) -> Void = { _ in }) async throws {
            eye = try await EyeHarness(behavior: behavior)
            control = GlassesControl(endpoint: try eye.glasses.endpoint(), timing: controlTiming) { [phases] event in
                if case .phase(let phase) = event { phases.mutate { $0.append(phase) } }
            }
        }

        var glasses: MockGlasses { eye.glasses }

        func waitForConnection() async -> Bool {
            await waitUntil { phases.value.last == .connected }
        }
    }

    @Test func 操作を先に始めても接続は1本で映像を止めた後も操作を続けられる() async throws {
        let harness = try await Harness()
        harness.control.start()
        #expect(await harness.waitForConnection())
        harness.eye.client.start()
        #expect(await harness.eye.waitForLive())
        try await harness.control.setBrightness(7)
        #expect(await harness.eye.client.stopAndConfirm() == .deviceStopConfirmed)
        try await harness.control.setBrightness(2)
        #expect(harness.glasses.settings.brightness == 2)
        #expect(harness.phases.value == [.connecting, .connected])
        #expect(harness.glasses.controlConnectionCount == 1)
        #expect(harness.glasses.openControlConnectionCount == 1)
        harness.control.stop()
        #expect(await waitUntil { harness.glasses.openControlConnectionCount == 0 })
    }

    @Test func 映像を先に始めても接続は1本で操作を止めた後も映像が続く() async throws {
        let harness = try await Harness()
        harness.eye.client.start()
        #expect(await harness.eye.waitForLive())
        harness.control.start()
        #expect(await harness.waitForConnection())
        harness.control.stop()
        #expect(await waitUntil { harness.phases.value.last == .stopped })
        #expect(await harness.eye.waitForLive(frames: 10))
        #expect(harness.eye.recorder.interruptions.isEmpty)
        #expect(await harness.eye.client.stopAndConfirm() == .deviceStopConfirmed)
        #expect(harness.glasses.controlConnectionCount == 1)
        #expect(await waitUntil { harness.glasses.openControlConnectionCount == 0 })
    }

    @Test func 受信中に応答のない接続を捨てても映像は続き止めるときは新しい接続を分け合う() async throws {
        let harness = try await Harness(controlTiming: EyeHarness.timing { $0.replyTimeout = 0.3 })
        harness.eye.client.start()
        #expect(await harness.eye.waitForLive())
        harness.control.start()
        #expect(await harness.waitForConnection())
        // 混み合っていると、つながるまでにも、応答の期限を過ぎて途切れることがあります。ここから後の途切れを待ちます。
        let count = harness.phases.value.count
        harness.glasses.setBehavior { $0.settingReply = .silent }
        await #expect(throws: GlassesControlError.replyTimedOut) { try await harness.control.setBrightness(3) }
        #expect(await waitUntil { harness.phases.value.dropFirst(count).contains(.interrupted(.noData)) })
        harness.glasses.setBehavior { $0.settingReply = .answer }
        #expect(await harness.waitForConnection())
        let connections = harness.glasses.controlConnectionCount
        #expect(await harness.eye.waitForLive(frames: 10))
        #expect(harness.eye.recorder.interruptions.isEmpty)
        #expect(await harness.eye.client.stopAndConfirm() == .deviceStopConfirmed)
        #expect(harness.glasses.controlConnectionCount == connections)
        #expect(await waitUntil { harness.glasses.openControlConnectionCount == 1 })
    }

    @Test func 開始を待つ間に応答のない接続を捨てると映像も理由を知らせてつなぎ直す() async throws {
        let harness = try await Harness(controlTiming: EyeHarness.timing { $0.replyTimeout = 0.3 }) {
            $0.stopReply = .ignore
            $0.settingReply = .silent
        }
        harness.eye.client.start()
        #expect(await waitUntil { harness.glasses.commandKinds == [EyeStreamClientTests.stop] })
        harness.control.start()
        #expect(await harness.eye.waitForInterruption { $0 == .disconnected(.control, nil) })
        harness.glasses.setBehavior {
            $0.stopReply = .accept
            $0.settingReply = .answer
        }
        #expect(await harness.eye.waitForLive())
        #expect(await harness.waitForConnection())
        #expect(await waitUntil { harness.glasses.openControlConnectionCount == 1 })
        #expect(await harness.eye.client.stopAndConfirm() == .deviceStopConfirmed)
    }

    @Test func いくつもの操作を同時に始めても接続は1本() async throws {
        let glasses = MockGlasses(clip: try HEVCTestClip.load())
        try await glasses.start()
        let endpoint = try glasses.endpoint()
        for round in 1...10 {
            let connected = LockedBox(0)
            let controls = (0..<8).map { _ in
                GlassesControl(endpoint: endpoint, timing: EyeHarness.timing) { event in
                    if event == .phase(.connected) { connected.mutate { $0 += 1 } }
                }
            }
            await repeatConcurrently(controls.count) { controls[$0].start() }
            #expect(await waitUntil { connected.value == controls.count })
            #expect(glasses.controlConnectionCount == round)
            controls.forEach { $0.stop() }
            #expect(await waitUntil { glasses.openControlConnectionCount == 0 })
        }
    }

    @Test func 始めると止めるを互いに繰り返しても最後は接続が残らない() async throws {
        let harness = try await Harness()
        for round in 0..<20 {
            harness.control.start()
            harness.eye.client.start()
            try await Task.sleep(for: .milliseconds(round % 5 * 7))
            harness.control.stop()
            try await Task.sleep(for: .milliseconds(round % 3 * 7))
            harness.eye.client.stop()
        }
        _ = await harness.eye.client.stopAndConfirm()
        #expect(await waitUntil { harness.glasses.openControlConnectionCount == 0 })
        #expect(!harness.glasses.isStreaming)
        harness.control.start()
        #expect(await harness.waitForConnection())
        #expect(harness.glasses.openControlConnectionCount == 1)
    }
}
