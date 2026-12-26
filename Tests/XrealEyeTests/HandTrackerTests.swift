import Foundation
import simd
import Testing
@testable import XrealEye

/// コマを渡すと、左右の手を知らせることを確かめます。
struct HandTrackerTests {
    private static let camera = GlassesCalibration.typical.camera!
    private static let hand = SyntheticHand()

    /// コマに写っている手を、試験から決められるものです。
    private struct Stage {
        let seen: LockedBox<[HandFinder.Sighting]>
        /// 知らせた時刻と、知らせた手です。
        let log = LockedBox<[(time: ContinuousClock.Instant, hands: TrackedHands)]>([])
        let tracker: HandTracker
        /// 調べた向きです。
        let turns = LockedBox<[HandDetector.Turn]>([])
        /// 決めている間は、手を調べる代わりに投げる誤りです。
        let failure = LockedBox<NSError?>(nil)

        init(_ hands: SyntheticHand..., head: HeadPose = .front, handLength: Float = 0.178, patience: Double = HandFinder.patience) {
            let seen = LockedBox(hands.map { $0.sighting(from: camera, for: head, guess: $0.isLeft) })
            self.seen = seen
            tracker = HandTracker(
                camera: camera, handLength: handLength, patience: patience,
                detect: { [turns, failure] _, turn in
                    turns.mutate { $0.append(turn) }
                    if let error = failure.value { throw error }
                    return seen.value
                },
                onUpdate: { [log] hands in log.mutate { $0.append((.now, hands)) } })
        }

        /// - Parameter time: 撮影した時刻です。単位は秒です。
        func show(at time: Double, for head: HeadPose = .front) throws {
            tracker.update(
                EyeFrame(
                    pixelBuffer: try TestPicture.blank(width: 16, height: 16), receivedAt: .now,
                    capturedAt: UInt64(time * 1e9), sequence: 0),
                for: head)
        }

        /// 同じ時刻のコマを渡し続けて、1枚以上を調べ終えるまで待ちます。
        func watch(at time: Double, for head: HeadPose) async throws {
            // 1枚のコマは、3回まで調べます。前に渡したコマとこのコマの後に、次のコマを調べ始めるまで待ちます。
            let goal = turns.value.count + 7
            try #require(await waitUntil {
                try? show(at: time, for: head)
                return turns.value.count >= goal
            })
        }
    }

    @Test func 調べるたびに手を知らせ見失うと1回だけ知らせる() async throws {
        let head = HeadPose.turned(left: 10, up: -5)
        let left = SyntheticHand(isLeft: true, wrist: [-0.15, -0.1, -0.35])
        let stage = Stage(left, Self.hand, head: head, patience: 600)
        #expect(stage.tracker.hands.right == nil)
        try await stage.watch(at: 1, for: head)
        for hands in [try #require(stage.log.value.first).hands, stage.tracker.hands] {
            #expect(simd_distance(try #require(hands.left).position(of: .wrist), left.wrist) < 0.012)
            #expect(simd_distance(try #require(hands.right).position(of: .wrist), Self.hand.wrist) < 0.012)
        }
        // 手が写らなくなっても、少しの間は、最後の場所を知らせます。
        stage.seen.mutate { $0 = [] }
        let count = stage.log.value.count
        #expect(stage.turns.value.allSatisfy { $0 == .none })
        try await stage.watch(at: 1.2, for: head)
        #expect(Set(stage.turns.value).count == 3)
        // 見えない時間は、コマを受け取った時刻ではなく、撮影した時刻で測ります。
        try await Task.sleep(for: .milliseconds(350))
        try await stage.watch(at: 1.2, for: head)
        #expect(stage.log.value.count > count)
        #expect(stage.log.value.allSatisfy { $0.hands.left != nil && $0.hands.right != nil })
        for time in [1.5, 1.6] { try await stage.watch(at: time, for: head) }
        #expect(stage.tracker.hands.right == nil)
        #expect(stage.log.value.count { $0.hands.left == nil && $0.hands.right == nil } == 1)
    }

    @Test func 調べている間にほかのスレッドから読んでも前後の結果が混ざらない() async throws {
        let seen = [SyntheticHand(isLeft: true, wrist: [-0.15, -0.1, -0.35]), Self.hand].map {
            $0.sighting(from: Self.camera, guess: $0.isLeft)
        }
        let frame = EyeFrame(
            pixelBuffer: try TestPicture.blank(width: 16, height: 16), receivedAt: .now, capturedAt: 1_000_000_000, sequence: 0)
        let count = LockedBox(0)
        // 両手が写るのは1枚目だけです。その後は、コマを渡すたびに、両手の最後の場所を知らせ、すぐに両方を見失ったと知らせます。
        let tracker = HandTracker(
            camera: Self.camera, handLength: 0.178, patience: 0,
            detect: { _, _ in
                if count.value == 0 { return seen }
                throw NSError(domain: "試験", code: 9)
            },
            onUpdate: { _ in count.mutate { $0 += 1 } })
        tracker.update(frame)
        try #require(await waitUntil { count.value == 2 })
        let mixed = LockedBox(0)
        await repeatConcurrently(4) { _ in
            for turn in 0..<20_000 {
                if turn % 10 == 0 { tracker.update(frame) }
                let hands = tracker.hands
                if (hands.left == nil) != (hands.right == nil) { mixed.mutate { $0 += 1 } }
            }
        }
        #expect(mixed.value == 0)
    }

    @Test func コマが届かなくなったら見失ったと知らせる() async throws {
        let stage = Stage(Self.hand)
        try stage.show(at: 1)
        try #require(await waitUntil { stage.log.value.count >= 2 })
        let (first, second) = (stage.log.value[0], stage.log.value[1])
        #expect(first.hands.right != nil)
        #expect(second.hands.right == nil)
        #expect(second.time - first.time > .milliseconds(280))
        #expect(stage.tracker.hands.right == nil)
        try stage.show(at: 2)
        try #require(await waitUntil { stage.log.value.count >= 3 })
        #expect(stage.log.value[2].hands.right != nil)
    }

    @Test func 調べられない間は理由を一度だけ知らせ調べられるようになると消す() async throws {
        // コマが届かなくなったときの知らせが、渡したコマのすぐ後に出るようにします。それでも、理由は消えません。
        let stage = Stage(patience: 0)
        let errors = [1, 2].map { NSError(domain: "試験", code: $0) }
        for (time, error) in zip([1, 1.1], errors) {
            stage.failure.mutate { $0 = error }
            try await stage.watch(at: time, for: .front)
        }
        // 理由の中身が変わっても、もう一度は知らせません。読み取れるのは、いちばん新しい理由です。
        #expect(stage.log.value.map(\.hands.failure) == [errors[0]])
        #expect(stage.tracker.hands.failure == errors[1])
        stage.failure.mutate { $0 = nil }
        try await stage.watch(at: 1.2, for: .front)
        #expect(stage.log.value.map(\.hands.failure) == [errors[0], nil])
        #expect(stage.tracker.hands.failure == nil)
    }

    @Test func 手までの距離は手の長さに比例する() async throws {
        var distances: [Float] = []
        for length in [0.178, 0.1335] as [Float] {
            let stage = Stage(Self.hand, handLength: length)
            try stage.show(at: 1)
            try #require(await waitUntil { !stage.log.value.isEmpty })
            let wrist = try #require(stage.log.value[0].hands.right).position(of: .wrist)
            distances.append(simd_distance(wrist, Self.camera.position))
        }
        #expect(abs(distances[1] / distances[0] - 0.75) < 0.005)
    }

    @Test(arguments: [0.0999, 0.2501, 0, -0.178, .nan, .infinity] as [Float]) func 範囲の外の手の長さは拒む(length: Float) {
        expectError(HandTrackerError.invalidHandLength(length)) { try HandTracker(camera: Self.camera, handLength: length) }
    }

    @Test(arguments: [0.1, 0.25] as [Float]) func 範囲の両端の手の長さは使える(length: Float) {
        #expect(throws: Never.self) { try HandTracker(camera: Self.camera, handLength: length) }
    }
}
