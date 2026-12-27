import Foundation

/// 途切れた後の接続し直しです。失敗が続くほど間を延ばします。渡されたキューの中だけで使います。
final class EyeRetry {
    private let queue: DispatchQueue
    private let timing: EyeStreamTiming
    private var work: DispatchWorkItem?
    /// 続けて失敗した回数です。
    private(set) var failures = 0

    init(queue: DispatchQueue, timing: EyeStreamTiming) {
        self.queue = queue
        self.timing = timing
    }

    /// 失敗を1回数え、間を置いてから呼びます。
    func schedule(_ reconnect: @escaping @Sendable () -> Void) {
        failures += 1
        let work = DispatchWorkItem(block: reconnect)
        self.work = work
        queue.asyncAfter(deadline: .now() + timing.retryDelay(afterFailures: failures), execute: work)
    }

    /// 次に失敗したときの間を、最初の長さに戻します。
    func succeeded() {
        failures = 0
    }

    /// 待っている接続し直しをやめます。
    func cancel() {
        work?.cancel()
        failures = 0
    }
}
