import Foundation
@testable import XrealEye

/// 模擬メガネと受信の組です。試験ごとに別のポートで待ち受けます。
struct EyeHarness: Sendable {
    let glasses: MockGlasses
    let recorder: EyeEventRecorder
    let client: EyeStreamClient

    /// 試験用の待ち時間です。負荷の高い環境でコマや応答が遅れても途切れと取り違えないよう、どの期限も長くします。
    static let timing = EyeStreamTiming(
        connectTimeout: 10, replyTimeout: 10, calibrationTimeout: 10, firstFrameTimeout: 10, stallTimeout: 10,
        reconnectAfterStall: 10, idleTimeout: 60, retryDelays: [0.1, 0.2], tick: 0.05)

    /// 期限が過ぎたときの動きを確かめる試験のために、その期限だけを短くします。
    static func timing(_ shorten: (inout EyeStreamTiming) -> Void) -> EyeStreamTiming {
        var timing = Self.timing
        shorten(&timing)
        return timing
    }

    init(timing: EyeStreamTiming = Self.timing,
         behavior: @Sendable (inout MockGlasses.Behavior) -> Void = { _ in }) async throws {
        let glasses = MockGlasses(clip: try HEVCTestClip.load())
        glasses.setBehavior(behavior)
        try await glasses.start()
        let recorder = EyeEventRecorder()
        self.glasses = glasses
        self.recorder = recorder
        client = EyeStreamClient(endpoint: try glasses.endpoint(), timing: timing) { recorder.record($0) }
    }

    /// 受信中で、呼んだ時点からさらに `frames` 枚のコマが届くまで待ちます。
    func waitForLive(frames: Int = 3) async -> Bool {
        let target = recorder.frameCount + frames
        return await waitUntil { [recorder] in recorder.phase == .live && recorder.frameCount >= target }
    }

    /// 理由が条件に合う途切れが知らされるまで待ちます。
    func waitForInterruption(where matches: @Sendable (EyeInterruption) -> Bool) async -> Bool {
        await waitUntil { [recorder] in recorder.interruptions.contains(where: matches) }
    }

    /// 呼んだ時点より後に途切れが知らされるまで待ちます。
    func waitForNewInterruption() async -> Bool {
        let seen = recorder.interruptions.count
        return await waitUntil { [recorder] in recorder.interruptions.count > seen }
    }
}
