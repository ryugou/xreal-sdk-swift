import Dispatch

/// 処理の途中に、ほかのスレッドから割り込めるかどうかを調べます。
final class ExclusionProbe: Sendable {
    private let pauses = LockedBox(0)
    private let hasPaused = DispatchSemaphore(value: 0)
    private let hasIntruded = DispatchSemaphore(value: 0)
    private let result = LockedBox<Bool?>(nil)

    /// 調べる処理の途中で呼びます。1回目だけ、割り込む処理が終わるのを0.2秒まで待ちます。
    func pause() {
        var count = 0
        pauses.mutate { $0 += 1; count = $0 }
        guard count == 1 else { return }
        hasPaused.signal()
        let isIntruded = hasIntruded.wait(timeout: .now() + 0.2) == .success
        result.mutate { $0 = isIntruded }
    }

    /// `work` が途中で待っている間に、ほかのスレッドから `other` を呼びます。
    ///
    /// - Returns: `other` が、`work` を待たずに終われば `true` です。`work` が途中で待たなければ `nil` です。
    func isIntruded(
        during work: @escaping @Sendable () -> Void, by other: @escaping @Sendable () -> Void
    ) async -> Bool? {
        await repeatConcurrently(2) { [self] index in
            if index == 0 {
                work()
            } else if hasPaused.wait(timeout: .now() + 30) == .success {
                other()
                hasIntruded.signal()
            }
        }
        return result.value
    }
}
