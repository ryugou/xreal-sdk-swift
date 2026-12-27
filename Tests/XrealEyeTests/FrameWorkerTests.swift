import Foundation
import Testing
@testable import XrealEye

/// コマを1枚ずつ調べる仕組みを、いくつものスレッドから使えることを確かめます。
struct FrameWorkerTests {
    @Test func いくつものスレッドから同時に渡しても調べるのは1枚だけ() async throws {
        let (workers, callers) = (10, 10)
        var counts: [LockedBox<[Int]>] = []
        for _ in 0..<300 {
            let targets = (0..<workers).map { _ in FrameWorker(label: "test.worker") }
            let (count, gate) = (LockedBox([Int](repeating: 0, count: workers)), DispatchSemaphore(value: 0))
            // すべて渡し終えるまで、どれも1枚目を調べている途中のままにします。
            await repeatConcurrently(workers * callers) { index in
                targets[index / callers].perform {
                    count.mutate { $0[index / callers] += 1 }
                    gate.wait()
                }
            }
            for _ in 0..<workers * callers { gate.signal() }
            counts.append(count)
        }
        #expect(await waitUntil { counts.allSatisfy { $0.value.allSatisfy { $0 > 0 } } })
        // 2枚目を受け付けていれば、続けて調べます。
        try await Task.sleep(for: .milliseconds(100))
        #expect(counts.allSatisfy { $0.value.allSatisfy { $0 == 1 } })
    }
}
