import CoreVideo
import Foundation
import Testing
@testable import XrealEye

/// 模擬メガネ（127.0.0.1だけで待ち受けます）を相手に、Eyeの受信を接続から停止まで通しで確かめます。
/// 実機で動くことの代わりにはなりません。
@Suite(.serialized)
struct EyeStreamClientTests {
    static let start = EyeCommand.startStream.kind
    static let stop = EyeCommand.stopStream.kind

    // MARK: - 受信中にする条件

    @Test func 開始を受け付けられただけでは受信中にせず復号できたコマが届いて初めて受信中にする() async throws {
        let harness = try await EyeHarness { $0.firstFrameDelay = 0.4 }
        let startedAt = Date()
        harness.client.start()
        #expect(await harness.waitForLive())

        #expect(Array(harness.recorder.entries.prefix(4)) == [
            .phase(.connecting), .phase(.awaitingVideo), .phase(.live), .frame,
        ])
        let frame = try #require(harness.recorder.lastFrame)
        #expect(CVPixelBufferGetWidth(frame.pixelBuffer) == 640 && CVPixelBufferGetHeight(frame.pixelBuffer) == 360)
        #expect(frame.sequence >= 3)
        #expect(frame.receivedAt > startedAt && frame.receivedAt <= Date())
        #expect(PixelProbe.matches(frame.pixelBuffer, left: .red, right: .blue))
    }

    @Test func 最初の開始の前に一度停止を送り要求には取引番号と空の設定を付ける() async throws {
        let harness = try await EyeHarness()
        harness.client.start()
        #expect(await harness.waitForLive())
        let commands = harness.glasses.commands
        #expect(commands.map(\.kind) == [Self.stop, Self.start])
        for command in commands {
            #expect(command.transaction & EyeProtocol.transactionFlag != 0)
            #expect(command.body == [0x1A, 0x00])
        }
        #expect(Set(commands.map(\.transaction)).count == commands.count)
        #expect(await harness.client.stopAndConfirm() == .deviceStopConfirmed)
        #expect(harness.glasses.commandKinds == [Self.stop, Self.start, Self.stop])
        #expect(!harness.glasses.isStreaming)
        #expect(harness.recorder.phase == .stopped)
    }

    @Test(arguments: [MockGlasses.Delivery.split(5), .split(64), .coalesced(3)])
    func 分割されても連結されても同じコマを復号する(delivery: MockGlasses.Delivery) async throws {
        let harness = try await EyeHarness { $0.delivery = delivery }
        harness.client.start()
        #expect(await harness.waitForLive(frames: 10))
        let frame = try #require(harness.recorder.lastFrame)
        #expect(PixelProbe.matches(frame.pixelBuffer, left: .red, right: .blue))
        #expect(frame.capturedAt == frame.sequence * MockGlasses.captureInterval)
        #expect(harness.recorder.interruptions.isEmpty)
        _ = await harness.client.stopAndConfirm()
    }

    @Test func 自発の通知と古い取引番号の応答が連なっていても開始の応答だけを読む() async throws {
        let harness = try await EyeHarness {
            $0.startReply = .acceptAfterNoise
            $0.firstFrameDelay = 0.3
        }
        harness.client.start()
        #expect(await harness.waitForLive())
        // 応答を読めていなければ、受け付けの段階を経ずに受信中になるか、途切れます。
        #expect(harness.recorder.phases == [.connecting, .awaitingVideo, .live])
        _ = await harness.client.stopAndConfirm()
    }

    @Test func 開始の応答が届かなくても復号できたコマが届けば受信中にする() async throws {
        let timing = EyeHarness.timing { $0.replyTimeout = 5 }
        let harness = try await EyeHarness(timing: timing) { $0.startReply = .silentButStream }
        harness.client.start()
        #expect(await harness.waitForLive())
        // 混み合う環境では、最初のコマより先に期限が過ぎて、接続し直していることがあります。
        let phases = harness.recorder.phases
        #expect(!phases.contains(.awaitingVideo))
        #expect(harness.recorder.interruptions.allSatisfy { $0 == .startReplyTimedOut })
        // 応答を待つ期限が過ぎても受信を続けます。
        try await Task.sleep(for: .seconds(timing.replyTimeout + 0.5))
        #expect(await harness.waitForLive())
        #expect(harness.recorder.phases == phases)
        _ = await harness.client.stopAndConfirm()
    }

    // MARK: - 開始できないとき

    @Test func 開始を拒まれたら理由を知らせて接続し直し受け付けられたら受信する() async throws {
        let harness = try await EyeHarness { $0.startReply = .reject(status: 5) }
        harness.client.start()
        #expect(await harness.waitForInterruption { $0 == .startRejected(status: 5) })
        #expect(harness.recorder.frameCount == 0)
        harness.glasses.setBehavior {
            $0.startReply = .accept
            $0.firstFrameDelay = 0.2
        }
        #expect(await harness.waitForLive())
        #expect(harness.recorder.phases.suffix(2) == [.awaitingVideo, .live])
        #expect(Array(harness.glasses.commandKinds.suffix(3)) == [Self.start, Self.stop, Self.start])
        _ = await harness.client.stopAndConfirm()
    }

    @Test func 開始の応答も映像も来なければ受信中にしない() async throws {
        let harness = try await EyeHarness(timing: EyeHarness.timing { $0.replyTimeout = 0.5 }) { $0.startReply = .silent }
        harness.client.start()
        #expect(await harness.waitForInterruption { $0 == .startReplyTimedOut })
        #expect(!harness.recorder.phases.contains(.live))
        #expect(harness.recorder.frameCount == 0)
        _ = await harness.client.stopAndConfirm()
    }

    @Test func 接続を受け付けなければ理由を知らせ止めた後はつながるようになっても始めない() async throws {
        let harness = try await EyeHarness(timing: EyeHarness.timing { $0.connectTimeout = 2 })
        harness.glasses.suspend()
        try await Task.sleep(for: .milliseconds(100))
        harness.client.start()
        #expect(await harness.waitForInterruption {
            $0 == .connectionFailed(.video, .ncm, .system(.posix(.ECONNREFUSED)))
        })
        #expect(await harness.client.stopAndConfirm() == .notStartedOnDevice)
        try await harness.glasses.start()
        try await Task.sleep(for: .milliseconds(800))
        #expect(harness.glasses.videoConnectionCount == 0)
        #expect(harness.glasses.commands.isEmpty)
        #expect(harness.recorder.phase == .stopped)
    }

    @Test func 映像はつながっても制御がつながらなければ理由を知らせてつながるまで繰り返す() async throws {
        let harness = try await EyeHarness(timing: EyeHarness.timing { $0.connectTimeout = 1 })
        harness.glasses.suspendControl()
        harness.client.start()
        #expect(await harness.waitForInterruption {
            $0 == .connectionFailed(.control, .ncm, .system(.posix(.ECONNREFUSED)))
        })
        #expect(harness.glasses.commands.isEmpty)
        try await harness.glasses.resumeControl()
        #expect(await harness.waitForLive())
        #expect(await harness.client.stopAndConfirm() == .deviceStopConfirmed)
    }

    // MARK: - 途切れと接続し直し

    @Test func 映像が止まったら途切れを知らせ止まったままなら接続し直して受信を戻す() async throws {
        let timing = EyeHarness.timing {
            $0.stallTimeout = 0.6
            $0.reconnectAfterStall = 0.9
        }
        let harness = try await EyeHarness(timing: timing) { $0.pauseAfterFrames = 10 }
        harness.client.start()
        #expect(await harness.waitForInterruption { $0 == .stalled(nil) })
        #expect(await harness.waitForInterruption { $0 == .stalledReconnecting(nil) })
        #expect(await harness.waitForLive())
        #expect(harness.glasses.videoConnectionCount >= 2)
        _ = await harness.client.stopAndConfirm()
    }

    @Test func 短い止まりは途切れとして知らせるが接続し直さずに受信へ戻る() async throws {
        let harness = try await EyeHarness(timing: EyeHarness.timing { $0.stallTimeout = 0.6 }) { $0.pauseAfterFrames = 10 }
        harness.client.start()
        #expect(await harness.waitForInterruption { $0 == .stalled(nil) })
        harness.glasses.resumeVideo()
        #expect(await harness.waitForLive())
        #expect(harness.glasses.videoConnectionCount == 1)
        _ = await harness.client.stopAndConfirm()
    }

    @Test func 映像の接続が閉じられたら知らせて接続し直す() async throws {
        let harness = try await EyeHarness { $0.closeVideoAfterFrames = 10 }
        harness.client.start()
        #expect(await harness.waitForInterruption {
            if case .disconnected(.video, _) = $0 { true } else { false }
        })
        #expect(await harness.waitForLive())
        #expect(harness.glasses.videoConnectionCount >= 2)
        _ = await harness.client.stopAndConfirm()
    }

    @Test func 上限を超える長さが届いたら区切りが壊れたとして知らせ接続し直す() async throws {
        let harness = try await EyeHarness { $0.corruptAfterFrames = 10 }
        harness.client.start()
        #expect(await harness.waitForInterruption {
            $0 == .messageTooLong(.video, kind: 0x2785, length: 0xFFFF_FFF0, limit: 4 * 1024 * 1024)
        })
        #expect(await harness.waitForLive())
        #expect(harness.glasses.videoConnectionCount >= 2)
        _ = await harness.client.stopAndConfirm()
    }

    @Test func ケーブルが抜けたように切れても止めるまで接続し直しつながったら受信を戻す() async throws {
        let harness = try await EyeHarness(timing: EyeHarness.timing { $0.connectTimeout = 2 })
        harness.client.start()
        #expect(await harness.waitForLive())
        harness.glasses.suspend()
        #expect(await harness.waitForNewInterruption())
        try await Task.sleep(for: .milliseconds(500))
        try await harness.glasses.start()
        #expect(await harness.waitForLive())
        // 前の接続で撮影したままかもしれないため、開始の前に停止を送ります。
        #expect(Array(harness.glasses.commandKinds.suffix(2)) == [Self.stop, Self.start])
        #expect(await harness.client.stopAndConfirm() == .deviceStopConfirmed)
    }

    @Test func 受信中に制御の接続だけが切れても映像は続け止めるときは接続し直して停止を確かめる() async throws {
        let harness = try await EyeHarness()
        harness.client.start()
        #expect(await harness.waitForLive())
        harness.glasses.dropControlConnections()
        try await Task.sleep(for: .milliseconds(300))
        #expect(await harness.waitForLive(frames: 10))
        #expect(harness.recorder.interruptions.isEmpty)
        #expect(await harness.client.stopAndConfirm() == .deviceStopConfirmed)
        #expect(harness.glasses.controlConnectionCount == 2)
        #expect(!harness.glasses.isStreaming)
    }

    // MARK: - 停止

    /// 停止に応答しないことを確かめる試験の待ち時間です。
    static let shortReply = EyeHarness.timing { $0.replyTimeout = 1 }

    struct StopCase: Sendable, CustomTestStringConvertible {
        let reply: MockGlasses.StopReply
        var timing = EyeHarness.timing
        let expected: EyeStopResult
        let testDescription: String
    }

    static let stopCases = [
        StopCase(reply: .accept, expected: .deviceStopConfirmed, testDescription: "受け付けた"),
        StopCase(
            reply: .silent, timing: shortReply, expected: .receiveStoppedOnly(.replyTimedOut),
            testDescription: "止めたが応答しない"),
        StopCase(reply: .reject(status: 1), expected: .receiveStoppedOnly(.rejected(status: 1)), testDescription: "拒んだ"),
        StopCase(
            reply: .ignore, timing: shortReply, expected: .receiveStoppedOnly(.replyTimedOut),
            testDescription: "止めず応答もしない"),
    ]

    @Test(arguments: stopCases)
    func メガネ側の停止は受け付けの応答を読めたときだけ確かめたとし止めた後はコマを知らせない(_ stopCase: StopCase) async throws {
        let harness = try await EyeHarness(timing: stopCase.timing) { $0.stopReply = stopCase.reply }
        harness.client.start()
        #expect(await harness.waitForLive())
        #expect(await harness.client.stopAndConfirm() == stopCase.expected)
        let frames = harness.recorder.frameCount
        let connections = harness.glasses.videoConnectionCount
        try await Task.sleep(for: .milliseconds(600))
        #expect(harness.recorder.frameCount == frames)
        #expect(harness.glasses.videoConnectionCount == connections)
        #expect(harness.recorder.phase == .stopped)
    }

    @Test func 停止の応答を待つ間に接続を失うと失い方を結果に返す() async throws {
        let harness = try await EyeHarness()
        harness.client.start()
        #expect(await harness.waitForLive())
        harness.glasses.setBehavior { $0.stopReply = .ignore }
        let breaks: [(@Sendable () -> Void, EyeStopFailure)] = [
            ({ harness.glasses.dropControlConnections() }, .disconnected),
            ({ harness.glasses.corruptControl() }, .replyUnreadable),
        ]
        for (lose, expected) in breaks {
            let sent = harness.glasses.commands.count
            async let result = harness.client.stopAndConfirm()
            #expect(await waitUntil { harness.glasses.commands.count == sent + 1 })
            lose()
            #expect(await result == .receiveStoppedOnly(expected))
        }
    }

    @Test func 停止を求めるための接続ができなければそのことを結果に返す() async throws {
        let harness = try await EyeHarness(timing: EyeHarness.timing { $0.connectTimeout = 1 })
        harness.client.start()
        #expect(await harness.waitForLive())
        harness.glasses.suspendControl()
        try await Task.sleep(for: .milliseconds(300))
        #expect(await harness.client.stopAndConfirm() == .receiveStoppedOnly(.connectionFailed))
    }

    @Test func 停止を確かめられなかった後にもう一度止めるとメガネに停止を求め直す() async throws {
        let harness = try await EyeHarness(timing: EyeHarness.timing { $0.replyTimeout = 3 }) { $0.stopReply = .ignore }
        harness.client.start()
        #expect(await harness.waitForLive())
        #expect(await harness.client.stopAndConfirm() == .receiveStoppedOnly(.replyTimedOut))
        #expect(harness.glasses.isStreaming)
        harness.glasses.setBehavior { $0.stopReply = .accept }
        #expect(await harness.client.stopAndConfirm() == .deviceStopConfirmed)
        #expect(!harness.glasses.isStreaming)
    }

    @Test func 止めた直後に参照を手放しても停止の結果を返してから解放される() async throws {
        let harness = try await EyeHarness()
        var client: EyeStreamClient? = EyeStreamClient(
            endpoint: try harness.glasses.endpoint(), timing: EyeHarness.timing) { _ in }
        let isReleased = { @Sendable [weak client] in client == nil }
        client?.start()
        #expect(await waitUntil { harness.glasses.isStreaming })
        let result = LockedBox<EyeStopResult?>(nil)
        client?.stop { stopped in result.mutate { $0 = stopped } }
        client = nil
        #expect(await waitUntil { result.value == .deviceStopConfirmed })
        #expect(!harness.glasses.isStreaming)
        #expect(await waitUntil { isReleased() })
    }

    @Test func 停止の結果は止めた状態を知らせた後に返す() async throws {
        let harness = try await EyeHarness()
        let phase = LockedBox<EyeStreamPhase?>(nil)
        harness.client.start()
        harness.client.stop { [recorder = harness.recorder] _ in phase.mutate { $0 = recorder.phase } }
        #expect(await waitUntil { phase.value == .stopped })
    }

    @Test func 開始の応答を待つ間に止めてもメガネに停止を求めコマを知らせない() async throws {
        // 開始には応答せず、撮影だけを始めます。最初のコマを送る前に止めます。
        let harness = try await EyeHarness {
            $0.startReply = .silentButStream
            $0.firstFrameDelay = 5
        }
        harness.client.start()
        #expect(await waitUntil { harness.glasses.isStreaming })
        #expect(await harness.client.stopAndConfirm() == .deviceStopConfirmed)
        try await Task.sleep(for: .milliseconds(800))
        #expect(harness.recorder.frameCount == 0)
        #expect(!harness.glasses.isStreaming)
        #expect(harness.glasses.commandKinds == [Self.stop, Self.start, Self.stop])
    }

    @Test func 止めてすぐ始めてもメガネの停止の結果が出てから開始を送る() async throws {
        let harness = try await EyeHarness()
        harness.client.start()
        #expect(await harness.waitForLive())
        harness.client.stop()
        harness.client.start()
        #expect(await waitUntil { harness.glasses.commandKinds.count == 4 })
        #expect(await harness.waitForLive())
        #expect(harness.glasses.commandKinds == [Self.stop, Self.start, Self.stop, Self.start])
        #expect(await harness.client.stopAndConfirm() == .deviceStopConfirmed)
    }

    /// 停止の結果の受け取りを待たせ、次の受信を始める処理の後ろに、切断の知らせを並べます。
    @Test func 停止に使った接続の切断が後から届いても次の受信は途切れない() async throws {
        let harness = try await EyeHarness()
        harness.client.start()
        #expect(await harness.waitForLive())
        let answered = LockedBox(false)
        let gate = DispatchSemaphore(value: 0)
        harness.client.stop { _ in
            answered.mutate { $0 = true }
            gate.wait()
        }
        harness.client.start()
        #expect(await waitUntil { answered.value })
        harness.glasses.dropControlConnections()
        try await Task.sleep(for: .milliseconds(200))
        gate.signal()
        #expect(await harness.waitForLive())
        #expect(harness.recorder.interruptions.isEmpty)
        #expect(await harness.client.stopAndConfirm() == .deviceStopConfirmed)
    }

    @Test func 始めると止めるを続けても最後に止めた後は撮影も受信も接続も残らない() async throws {
        let harness = try await EyeHarness()
        for round in 0..<20 {
            harness.client.start()
            try await Task.sleep(for: .milliseconds(round % 4 * 15))
            harness.client.stop()
        }
        harness.client.start()
        #expect(await harness.waitForLive())
        #expect(await harness.client.stopAndConfirm() == .deviceStopConfirmed)
        let frames = harness.recorder.frameCount
        let commands = harness.glasses.commandKinds
        let connections = (harness.glasses.videoConnectionCount, harness.glasses.controlConnectionCount)
        try await Task.sleep(for: .milliseconds(800))
        #expect(harness.recorder.frameCount == frames)
        #expect(harness.glasses.commandKinds == commands)
        #expect(harness.glasses.videoConnectionCount == connections.0)
        #expect(harness.glasses.controlConnectionCount == connections.1)
        #expect(commands.last == Self.stop)
        #expect(!harness.glasses.isStreaming)
        #expect(harness.recorder.phase == .stopped)
    }

    // MARK: - ログ

    @Test func つながり方と経路と停止の結果と制御の接続だけが切れたことをログに出す() async throws {
        let log = PackageLog("EyeStreamClient")
        let harness = try await EyeHarness {
            $0.startReply = .reject(status: 77)
            $0.stopReply = .reject(status: 78)
        }
        harness.client.start()
        #expect(await harness.waitForInterruption { $0 == .startRejected(status: 77) })
        harness.glasses.setBehavior { $0.startReply = .accept }
        #expect(await harness.waitForLive())
        harness.glasses.dropControlConnections()
        #expect(await harness.waitForLive(frames: 10))
        #expect(await harness.client.stopAndConfirm() == .receiveStoppedOnly(.rejected(status: 78)))
        harness.glasses.setBehavior { $0.stopReply = .accept }
        #expect(await harness.client.stopAndConfirm() == .deviceStopConfirmed)
        let expected = [
            LoggedEvent(.notice, "phase changed phase=connecting"),
            LoggedEvent(.notice, "connecting link=ncm failures=0"),
            LoggedEvent(.error, "failed to receive video: startRejected(status: 77)"),
            LoggedEvent(.notice, "connecting link=ncm failures=1"),
            LoggedEvent(.notice, "phase changed phase=live"),
            LoggedEvent(.error, "failed to keep control connection: disconnected(EyeChannel.control, nil)"),
            LoggedEvent(.notice, "phase changed phase=stopped"),
            LoggedEvent(.error, "failed to stop glasses: rejected(status: 78)"),
            LoggedEvent(.notice, "stopped result=deviceStopConfirmed"),
        ]
        try await log.expect(expected)
    }

    // MARK: - 復号の世代と待ち時間

    struct Seen: Equatable, Sendable {
        let generation: Int
        let sequence: UInt64
    }

    @Test func 古い世代として渡したコマは知らせず新しい世代は通し番号を一から数える() async throws {
        let clip = try HEVCTestClip.load()
        let units = clip.frames.prefix(4).map { HEVCAccessUnit(nalUnits: HEVCNAL.split(annexB: $0)) }
        let loop = EyeDecodeLoop()
        let seen = LockedBox<[Seen]>([])
        loop.setOutput { event in
            guard case let .frame(frame, generation) = event else { return }
            seen.mutate { $0.append(Seen(generation: generation, sequence: frame.sequence)) }
        }
        func submit(_ generation: Int) {
            let tag = EyeDecodeLoop.Tag(
                generation: generation, parameterSets: clip.parameterSets, receivedAt: Date(), capturedAt: 0)
            for unit in units { loop.submit(unit, tag: tag) }
        }
        let stale = loop.reset()
        let current = loop.reset()
        submit(stale)
        submit(current)
        #expect(await waitUntil { seen.value.count == 4 })
        #expect(seen.value == (1...4).map { Seen(generation: current, sequence: UInt64($0)) })

        let next = loop.reset()
        submit(next)
        #expect(await waitUntil { seen.value.count == 8 })
        #expect(Array(seen.value.suffix(4)) == (1...4).map { Seen(generation: next, sequence: UInt64($0)) })
    }

    @Test func 接続し直す間隔は失敗が続くほど延ばし最後の値を繰り返す() {
        let timing = EyeStreamTiming.standard
        #expect([0, 1, 2, 3, 4, 5, 9].map { timing.retryDelay(afterFailures: $0) } == [1, 1, 2, 4, 8, 8, 8])
    }
}
