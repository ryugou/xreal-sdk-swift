import Foundation
@testable import XrealEye

/// 模擬メガネと受信の組です。試験ごとに別のポートで待ち受けます。
struct EyeHarness: Sendable {
    let glasses: MockGlasses
    let recorder: EyeEventRecorder
    let client: EyeStreamClient

    /// 試験用の短い待ち時間です。
    static let timing = EyeStreamTiming(
        connectTimeout: 2, replyTimeout: 0.5, firstFrameTimeout: 2, stallTimeout: 0.6, reconnectAfterStall: 0.9,
        retryDelays: [0.1, 0.2], tick: 0.05)

    init(timing: EyeStreamTiming = Self.timing,
         behavior: @Sendable (inout MockGlasses.Behavior) -> Void = { _ in }) async throws {
        let glasses = MockGlasses(clip: try HEVCTestEncoder.make())
        glasses.setBehavior(behavior)
        try await glasses.start()
        let recorder = EyeEventRecorder()
        self.glasses = glasses
        self.recorder = recorder
        client = EyeStreamClient(endpoint: try glasses.endpoint(), timing: timing) { recorder.record($0) }
    }

    /// 受信中で、呼んだ時点からさらに `frames` 枚のコマが届くまで待ちます。
    func waitForLive(frames: Int = 3, timeout: TimeInterval = 5) async -> Bool {
        let target = recorder.frameCount + frames
        return await waitUntil(timeout: timeout) { [recorder] in recorder.phase == .live && recorder.frameCount >= target }
    }

    /// 理由が条件に合う途切れが知らされるまで待ちます。
    func waitForInterruption(timeout: TimeInterval = 5, where matches: @Sendable (EyeInterruption) -> Bool) async -> Bool {
        await waitUntil(timeout: timeout) { [recorder] in recorder.interruptions.contains(where: matches) }
    }

    /// 呼んだ時点より後に途切れが知らされるまで待ちます。
    func waitForNewInterruption(timeout: TimeInterval = 5) async -> Bool {
        let seen = recorder.interruptions.count
        return await waitUntil(timeout: timeout) { [recorder] in recorder.interruptions.count > seen }
    }
}
