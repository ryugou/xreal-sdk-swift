import Foundation
import Network
import Testing
@testable import XrealEye

/// 模擬メガネを相手に、情報の読み取り、設定の変更、知らせの受け取りを通しで確かめます。
/// 実機で動くことの代わりにはなりません。
struct GlassesControlTests {
    /// 模擬メガネと操作の組です。
    private struct Harness {
        let glasses: MockGlasses
        let control: GlassesControl
        let events = LockedBox<[GlassesEvent]>([])

        init(timing: EyeStreamTiming = EyeHarness.timing,
             behavior: @Sendable (inout MockGlasses.Behavior) -> Void = { _ in },
             onEvent: @escaping @Sendable (GlassesEvent) -> Void = { _ in }) async throws {
            glasses = MockGlasses(clip: try HEVCTestClip.load())
            glasses.setBehavior(behavior)
            try await glasses.start()
            control = GlassesControl(endpoint: try glasses.endpoint(), timing: timing) { [events] event in
                onEvent(event)
                events.mutate { $0.append(event) }
            }
        }

        var phases: [GlassesControlPhase] {
            events.value.compactMap { if case .phase(let phase) = $0 { phase } else { nil } }
        }
        var interruptions: [GlassesInterruption] {
            phases.compactMap { if case .interrupted(let reason) = $0 { reason } else { nil } }
        }
        /// 状態の変化を除いた知らせです。
        var notices: [GlassesEvent] {
            events.value.filter { if case .phase = $0 { false } else { true } }
        }

        func waitForConnection() async -> Bool {
            await waitUntil { phases.last == .connected }
        }

        func connect() async {
            control.start()
            #expect(await waitForConnection())
        }

        /// 応答しなくなったメガネに、明るさを変えるよう求めます。要求が届いてから戻ります。
        func askWithoutReply() async -> Task<Void, any Error> {
            glasses.setBehavior { $0.settingReply = .silent }
            let sent = Task { try await control.setBrightness(3) }
            #expect(await waitUntil { glasses.commands.contains { $0.kind == 0x271C } })
            return sent
        }
    }

    // MARK: - 接続

    @Test func 接続できただけではつながったとせずメガネが応答して初めてつながったと知らせる() async throws {
        // 混み合う環境でも、応答する前の状態を確かめられる長さです。
        let harness = try await Harness { $0.settingDelay = 2 }
        harness.control.start()
        #expect(await waitUntil { harness.glasses.openControlConnectionCount == 1 })
        #expect(harness.phases == [.connecting])
        #expect(await harness.waitForConnection())
        #expect(harness.phases == [.connecting, .connected])
        #expect(harness.glasses.commands.map(\.kind) == [0x271D])
        #expect(harness.glasses.videoConnectionCount == 0)
    }

    @Test func つながった後は接続の期限が過ぎても切らない() async throws {
        let harness = try await Harness(timing: EyeHarness.timing { $0.connectTimeout = 2 })
        await harness.connect()
        // 混み合う環境では、つながるまでに期限が過ぎて、つなぎ直していることがあります。
        let (phases, connections) = (harness.phases, harness.glasses.controlConnectionCount)
        try await Task.sleep(for: .seconds(2.5))
        try await harness.control.setBrightness(1)
        #expect(harness.phases == phases)
        #expect(harness.glasses.controlConnectionCount == connections)
    }

    @Test func 続けて始めても接続は1本で知らせも一度だけ() async throws {
        let harness = try await Harness()
        harness.control.start()
        await harness.connect()
        harness.control.start()
        _ = try await harness.control.softwareVersion()
        #expect(harness.phases == [.connecting, .connected])
        #expect(harness.glasses.controlConnectionCount == 1)
    }

    @Test func 止めると接続を閉じて何も知らせず始め直せる() async throws {
        let harness = try await Harness()
        await harness.connect()
        harness.control.stop()
        #expect(await waitUntil { harness.phases.last == .stopped })
        #expect(await waitUntil { harness.glasses.openControlConnectionCount == 0 })
        try await Task.sleep(for: .milliseconds(400))
        #expect(harness.phases == [.connecting, .connected, .stopped])
        await harness.connect()
        #expect(harness.glasses.controlConnectionCount == 2)
    }

    @Test func 途切れた知らせを受けた処理の中で止めて始め直しても順に行い余分につながない() async throws {
        let target = LockedBox<GlassesControl?>(nil)
        let harness = try await Harness(onEvent: { event in
            guard case .phase(.interrupted) = event else { return }
            target.value?.stop()
            target.value?.start()
        })
        target.mutate { $0 = harness.control }
        defer { target.mutate { $0 = nil } }
        await harness.connect()
        harness.glasses.corruptControl()
        #expect(await waitUntil { harness.phases.count == 6 })
        let reason = GlassesInterruption.messageTooLong(kind: 0x278A, length: 0xFFFF_FFF0, limit: 1024 * 1024)
        #expect(harness.phases == [.connecting, .connected, .interrupted(reason), .stopped, .connecting, .connected])
        #expect(harness.glasses.controlConnectionCount == 2)
    }

    @Test func 解放すると接続を閉じる() async throws {
        let glasses = MockGlasses(clip: try HEVCTestClip.load())
        try await glasses.start()
        let phase = LockedBox(GlassesControlPhase.stopped)
        var control: GlassesControl? = GlassesControl(endpoint: try glasses.endpoint(), timing: EyeHarness.timing) { event in
            if case .phase(let new) = event { phase.mutate { $0 = new } }
        }
        control?.start()
        #expect(await waitUntil { phase.value == .connected })
        control = nil
        #expect(await waitUntil { glasses.openControlConnectionCount == 0 })
    }

    // MARK: - 読み取りと変更

    @Test func メガネの版と画面の見せ方を読み取る() async throws {
        let harness = try await Harness()
        await harness.connect()
        #expect(try await harness.control.softwareVersion() == harness.glasses.settings.softwareVersion)
        #expect(try await harness.control.dspVersion() == harness.glasses.settings.dspVersion)
        #expect(try await harness.control.displayMode() == .mono)
        harness.glasses.settings.displayMode = .stereo
        #expect(try await harness.control.displayMode() == .stereo)
        // 知らない見せ方です。
        harness.glasses.setBehavior { $0.settingReply = .number(2) }
        await #expect(throws: GlassesControlError.replyUnreadable) { try await harness.control.displayMode() }
    }

    @Test func 約220KBの校正値を読み取る() async throws {
        let harness = try await Harness()
        harness.glasses.settings.calibration = try TestCalibration.fullSize()
        #expect(harness.glasses.settings.calibration.utf8.count > 215_000)
        await harness.connect()
        let calibration = try await harness.control.calibration()
        #expect(calibration.camera != nil)
        #expect(try calibration == GlassesCalibration(factoryRecord: TestCalibration.record))
        harness.glasses.settings.calibration = "{}"
        await #expect(throws: GlassesControlError.calibrationUnreadable(field: "display")) { try await harness.control.calibration() }
        harness.glasses.setBehavior { $0.settingReply = .unreadable }
        await #expect(throws: GlassesControlError.replyUnreadable) { try await harness.control.calibration() }
        #expect(harness.phases == [.connecting, .connected])
    }

    @Test func 明るさと調光と画面の見せ方を変える() async throws {
        let harness = try await Harness()
        await harness.connect()
        for level in GlassesControl.brightnessLevels {
            try await harness.control.setBrightness(level)
            #expect(Int(harness.glasses.settings.brightness) == level)
        }
        for dimming in [GlassesDimming.dark, .clear, .medium] {
            try await harness.control.setDimming(dimming)
            #expect(harness.glasses.settings.dimming == dimming)
        }
        for mode in [GlassesDisplayMode.stereo, .mono] {
            try await harness.control.setDisplayMode(mode)
            #expect(harness.glasses.settings.displayMode == mode)
        }
    }

    @Test(arguments: [-1, 10, 256, Int.max])
    func 範囲の外の明るさは送らずに断る(level: Int) async throws {
        let harness = try await Harness()
        await harness.connect()
        await #expect(throws: GlassesControlError.invalidBrightness(level)) {
            try await harness.control.setBrightness(level)
        }
        _ = try await harness.control.softwareVersion()
        #expect(!harness.glasses.commands.map(\.kind).contains(0x271C))
    }

    @Test func メガネが応答するまでと止めた後は送らずに断る() async throws {
        let harness = try await Harness { $0.settingDelay = 2 }
        await #expect(throws: GlassesControlError.notConnected) { try await harness.control.setBrightness(3) }
        harness.control.start()
        #expect(await waitUntil { harness.glasses.commands.count == 1 })
        await #expect(throws: GlassesControlError.notConnected) { try await harness.control.setBrightness(3) }
        #expect(await harness.waitForConnection())
        harness.control.stop()
        await #expect(throws: GlassesControlError.notConnected) { try await harness.control.setDimming(.dark) }
        #expect(harness.glasses.commands.map(\.kind) == [0x271D])
    }

    @Test func 続けて求めても1つずつ順に送る() async throws {
        let harness = try await Harness { $0.settingDelay = 0.02 }
        await harness.connect()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for level in GlassesControl.brightnessLevels {
                group.addTask { try await harness.control.setBrightness(level) }
            }
            try await group.waitForAll()
        }
        #expect(harness.glasses.maxUnansweredSettings == 1)
        #expect(harness.glasses.commands.filter { $0.kind == 0x271C }.count == 10)
    }

    // MARK: - 応答がないとき

    @Test func 拒まれたときと読めない応答は理由を知らせてつながったままにする() async throws {
        let harness = try await Harness()
        await harness.connect()
        harness.glasses.setBehavior { $0.settingReply = .reject(status: 5) }
        await #expect(throws: GlassesControlError.rejected(status: 5)) { try await harness.control.setBrightness(3) }
        harness.glasses.setBehavior { $0.settingReply = .unreadable }
        await #expect(throws: GlassesControlError.replyUnreadable) { try await harness.control.setBrightness(3) }
        await #expect(throws: GlassesControlError.replyUnreadable) { try await harness.control.softwareVersion() }
        harness.glasses.setBehavior { $0.settingReply = .answer }
        try await harness.control.setBrightness(3)
        #expect(harness.phases == [.connecting, .connected])
    }

    @Test func ある要求にだけ応答がなければ理由を知らせてつながったままにする() async throws {
        let harness = try await Harness(timing: EyeHarness.timing { $0.replyTimeout = 5 })
        await harness.connect()
        let (phases, connections) = (harness.phases, harness.glasses.controlConnectionCount)
        harness.glasses.setBehavior { $0.unansweredKinds = [0x271C] }
        await #expect(throws: GlassesControlError.replyTimedOut) { try await harness.control.setBrightness(3) }
        #expect(try await harness.control.softwareVersion() == harness.glasses.settings.softwareVersion)
        #expect(harness.phases == phases)
        #expect(harness.glasses.controlConnectionCount == connections)
    }

    @Test func 校正値だけは長く待ち期限が過ぎたら理由を知らせる() async throws {
        let timing = EyeHarness.timing {
            $0.replyTimeout = 5
            $0.calibrationTimeout = 12
        }
        let harness = try await Harness(timing: timing)
        harness.glasses.settings.calibration = TestCalibration.record
        await harness.connect()
        let phases = harness.phases
        harness.glasses.setBehavior { $0.settingDelay = 6 }
        #expect(try await harness.control.calibration().camera != nil)
        harness.glasses.setBehavior {
            $0.settingDelay = 0
            $0.unansweredKinds = [0x271F, 0x272D]
        }
        let start = ContinuousClock.now
        await #expect(throws: GlassesControlError.replyTimedOut) { try await harness.control.calibration() }
        let middle = ContinuousClock.now
        await #expect(throws: GlassesControlError.replyTimedOut) { try await harness.control.dspVersion() }
        #expect(middle - start >= .seconds(timing.calibrationTimeout))
        #expect(ContinuousClock.now - middle < .seconds(timing.calibrationTimeout))
        #expect(harness.phases == phases)
    }

    @Test func 差した直後のように応答がない間はつなぎ直し続け応答するとつながる() async throws {
        let harness = try await Harness(timing: EyeHarness.timing { $0.replyTimeout = 0.3 }) { $0.settingReply = .silent }
        harness.control.start()
        #expect(await waitUntil { harness.glasses.controlConnectionCount >= 3 })
        #expect(harness.phases == [.connecting, .interrupted(.noData)])
        #expect(await waitUntil { harness.glasses.openControlConnectionCount <= 1 })
        harness.glasses.setBehavior { $0.settingReply = .answer }
        #expect(await harness.waitForConnection())
    }

    @Test func 応答がなくなると待っていた要求に理由を返してつなぎ直す() async throws {
        let harness = try await Harness(timing: EyeHarness.timing { $0.replyTimeout = 5 })
        await harness.connect()
        let phases = harness.phases
        harness.glasses.setBehavior { $0.settingReply = .silent }
        await #expect(throws: GlassesControlError.replyTimedOut) { try await harness.control.setBrightness(3) }
        #expect(await waitUntil { harness.phases == phases + [.interrupted(.noData)] })
        harness.glasses.setBehavior { $0.settingReply = .answer }
        #expect(await harness.waitForConnection())
    }

    @Test func 何も届かなくなると応答を確かめ応答がなければつなぎ直す() async throws {
        let timing = EyeHarness.timing {
            $0.replyTimeout = 5
            $0.idleTimeout = 0.2
        }
        let harness = try await Harness(timing: timing)
        await harness.connect()
        let (phases, sent) = (harness.phases, harness.glasses.commands.count)
        #expect(await waitUntil { harness.glasses.commands.count >= sent + 3 })
        #expect(harness.phases == phases)
        #expect(Set(harness.glasses.commands.map(\.kind)) == [0x271D])
        harness.glasses.setBehavior { $0.settingReply = .silent }
        #expect(await waitUntil { harness.phases == phases + [.interrupted(.noData)] })
    }

    @Test func 知らせが届いている間は応答を確かめない() async throws {
        let harness = try await Harness(timing: EyeHarness.timing { $0.idleTimeout = 5 })
        await harness.connect()
        for _ in 0..<60 {
            harness.glasses.notify(0x278A, [0x1A, 0x05, 0x15, 0, 0, 0x20, 0x42])
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(harness.glasses.commands.count == 1)
    }

    // MARK: - 途切れと接続し直し

    /// 状態の知らせを受け取るのに時間をかけ、理由がその後に返ることも確かめます。
    @Test func 接続が切れると途切れたことを知らせてから待っていた要求に理由を返しつなぎ直す() async throws {
        let harness = try await Harness(onEvent: { if case .phase(.interrupted) = $0 { Thread.sleep(forTimeInterval: 0.2) } })
        await harness.connect()
        let sent = await harness.askWithoutReply()
        let unsent = Task { try await harness.control.setDimming(.dark) }
        try await Task.sleep(for: .milliseconds(200))
        harness.glasses.setBehavior { $0.settingReply = .answer }
        harness.glasses.dropControlConnections()
        await #expect(throws: GlassesControlError.disconnected) { try await sent.value }
        #expect(harness.interruptions.count == 1)
        await #expect(throws: GlassesControlError.notConnected) { try await unsent.value }
        #expect(await harness.waitForConnection())
        #expect(harness.interruptions.count == 1)
        #expect(harness.interruptions.allSatisfy { if case .disconnected = $0 { true } else { false } })
        #expect(!harness.glasses.commands.contains { $0.kind == 0x2727 })
    }

    @Test func 止めると止めたことを知らせてから待っていた要求に理由を返す() async throws {
        let harness = try await Harness(onEvent: { if case .phase(.stopped) = $0 { Thread.sleep(forTimeInterval: 0.2) } })
        await harness.connect()
        let sent = await harness.askWithoutReply()
        harness.control.stop()
        await #expect(throws: GlassesControlError.disconnected) { try await sent.value }
        #expect(harness.phases.last == .stopped)
    }

    @Test func ケーブルが抜けたように切れても止めるまでつなぎ直す() async throws {
        let harness = try await Harness(timing: EyeHarness.timing { $0.connectTimeout = 1 })
        await harness.connect()
        harness.glasses.suspend()
        #expect(await waitUntil {
            harness.interruptions.last == .connectionFailed(.ncm, .system(.posix(.ECONNREFUSED)))
        })
        try await harness.glasses.start()
        #expect(await harness.waitForConnection())
        try await harness.control.setBrightness(2)
        #expect(harness.glasses.settings.brightness == 2)
    }

    @Test func つながった後に途切れたときは最初の間隔でつなぎ直す() async throws {
        let harness = try await Harness(timing: EyeHarness.timing { $0.retryDelays = [0.05, 600] })
        await harness.connect()
        for count in 2...4 {
            harness.glasses.dropControlConnections()
            #expect(await waitUntil { harness.glasses.controlConnectionCount == count && harness.phases.last == .connected })
        }
    }

    @Test func 途切れている間に止めるとつなぎ直さない() async throws {
        let harness = try await Harness(timing: EyeHarness.timing { $0.retryDelays = [5] })
        await harness.connect()
        harness.glasses.dropControlConnections()
        #expect(await waitUntil { harness.interruptions.count == 1 })
        harness.control.stop()
        try await Task.sleep(for: .seconds(5.5))
        #expect(harness.phases.last == .stopped)
        #expect(harness.glasses.controlConnectionCount == 1)
    }

    /// 知らせの受け取りを待たせ、止める処理の後ろに、切断の知らせを並べます。
    @Test func 止めた後に古い接続の切断が届いてもつなぎ直さない() async throws {
        let held = LockedBox(false)
        let gate = DispatchSemaphore(value: 0)
        let harness = try await Harness(onEvent: { event in
            guard case .displaySignal = event else { return }
            held.mutate { $0 = true }
            gate.wait()
        })
        await harness.connect()
        harness.glasses.notify(0x2766, [0x18, 0x01])
        #expect(await waitUntil { held.value })
        harness.control.stop()
        harness.glasses.dropControlConnections()
        try await Task.sleep(for: .milliseconds(200))
        gate.signal()
        #expect(await waitUntil { harness.phases.last == .stopped })
        try await Task.sleep(for: .milliseconds(400))
        #expect(harness.phases == [.connecting, .connected, .stopped])
        #expect(harness.glasses.controlConnectionCount == 1)
    }

    @Test func 上限を超える長さが届くと理由を知らせてつなぎ直す() async throws {
        let harness = try await Harness()
        await harness.connect()
        harness.glasses.corruptControl()
        let expected = GlassesInterruption.messageTooLong(kind: 0x278A, length: 0xFFFF_FFF0, limit: 1024 * 1024)
        #expect(await waitUntil { harness.interruptions == [expected] })
        #expect(await harness.waitForConnection())
    }

    // MARK: - メガネからの知らせ

    @Test func ボタンと温度と画面の信号の知らせを届いた順に渡す() async throws {
        let harness = try await Harness()
        await harness.connect()
        harness.glasses.notify(0x272E, GlassesEventTests.button(1, state: 1))
        harness.glasses.notify(0x273D, [0x18, 0x01])
        harness.glasses.notify(0x272E, GlassesEventTests.button(1, state: 2))
        harness.glasses.notify(0x278A, [0x1A, 0x07, 0x08, 0x01, 0x15, 0, 0, 0x48, 0x42])
        harness.glasses.notify(0x2766, [0x18, 0x02])
        harness.glasses.notify(0x2766, [0x18, 0x01])
        #expect(await waitUntil { harness.notices.count == 5 })
        #expect(harness.notices == [
            .button(.x, isPressed: true), .button(.x, isPressed: false), .temperature(50, sensor: 1),
            .displaySignal(isPresent: false), .displaySignal(isPresent: true),
        ])
    }

    // MARK: - ログ

    @Test func メガネの版と求めた結果と知らせをログに出し校正値は出さない() async throws {
        let log = PackageLog("GlassesControl")
        let (version, serialNumber) = (UUID().uuidString, UUID().uuidString)
        let harness = try await Harness(timing: EyeHarness.timing { $0.retryDelays = [60] })
        harness.glasses.settings.softwareVersion = version
        harness.glasses.settings.calibration = try TestCalibration.record(replacing: "TEST-0000", with: serialNumber)
        await harness.connect()
        try await harness.control.setBrightness(4)
        let calibration = try await harness.control.calibration()
        harness.glasses.setBehavior { $0.settingReply = .reject(status: 79) }
        await #expect(throws: GlassesControlError.rejected(status: 79)) { try await harness.control.setDimming(.dark) }
        // 読めない応答の中身も出しません。
        harness.glasses.setBehavior { $0.settingReply = .answer }
        harness.glasses.settings.calibration = serialNumber
        await #expect(throws: GlassesControlError.calibrationUnreadable(field: "")) { try await harness.control.calibration() }
        harness.glasses.notify(0x278A, [0x1A, 0x07, 0x08, 0x03, 0x15, 0, 0, 0x3D, 0x42])
        #expect(await waitUntil { harness.notices == [.temperature(47.25, sensor: 3)] })
        harness.glasses.corruptControl()
        #expect(await waitUntil { harness.phases.last != .connected })
        harness.control.stop()
        #expect(await waitUntil { harness.phases.last == .stopped })
        let expected = [
            LoggedEvent(.notice, "connecting link=ncm failures=0"),
            LoggedEvent(.notice, "phase changed phase=connected"),
            LoggedEvent(.notice, "answered command=setBrightness(4)"),
            LoggedEvent(.notice, "answered command=calibration"),
            LoggedEvent(.error, "failed to request setDimming(GlassesDimming.dark): rejected(status: 79)"),
            LoggedEvent(.error, "failed to request calibration: calibrationUnreadable(field: \"\")"),
            LoggedEvent(.notice, "received event=\"temperature(47.25, sensor: 3)\""),
            LoggedEvent(.error, "failed to reach glasses: messageTooLong(kind: 10122, length: 4294967280, limit: 1048576)"),
        ]
        let events = try await log.expect(expected)
        // 版は、つながるときに一度だけ出します。
        #expect(events.filter { $0.message.contains(version) } == [LoggedEvent(.notice, "connected version=\(version)")])
        for secret in [serialNumber, "\(calibration.leftEye.position)"] {
            #expect(!events.contains { $0.message.contains(secret) })
        }
    }
}
