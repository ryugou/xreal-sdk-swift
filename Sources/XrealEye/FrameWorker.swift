import Foundation

/// 受け取ったコマを、別のスレッドで1枚ずつ調べます。
///
/// 調べている間に渡されたコマは捨てます。調べる処理に時間がかかっても、古いコマはたまりません。
final class FrameWorker: @unchecked Sendable {
    private let queue: DispatchQueue
    private let lock = NSLock()
    /// 調べている間かどうかです。`lock` で守ります。
    private var isBusy = false
    /// コマが届かなくなったときの処理です。`queue` の中だけで使います。
    private var silence: DispatchWorkItem?

    init(label: String) { queue = DispatchQueue(label: label, qos: .userInitiated) }

    /// 前のコマを調べ終えていれば、`work` を実行します。終わるのを待たずに戻ります。どのスレッドからでも呼べます。
    func perform(_ work: @escaping @Sendable () -> Void) {
        let starts = lock.withLock {
            defer { isBusy = true }
            return !isBusy
        }
        guard starts else { return }
        queue.async { [self] in
            defer { lock.withLock { isBusy = false } }
            work()
        }
    }

    /// 次にこのメソッドが呼ばれないまま `interval` 秒がたったら、`action` を1回実行します。``perform(_:)`` に渡した処理の中から呼びます。
    func expectNext(within interval: TimeInterval, otherwise action: @escaping @Sendable () -> Void) {
        silence?.cancel()
        let silence = DispatchWorkItem(block: action)
        self.silence = silence
        queue.asyncAfter(deadline: .now() + interval, execute: silence)
    }
}
