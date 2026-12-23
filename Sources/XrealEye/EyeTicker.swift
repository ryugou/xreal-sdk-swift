import Foundation

/// 期限を確かめるために、必要な間だけ一定の間隔で呼びます。渡されたキューの中だけで使います。
final class EyeTicker {
    private let queue: DispatchQueue
    private let interval: TimeInterval
    private var timer: DispatchSourceTimer?

    init(queue: DispatchQueue, interval: TimeInterval) {
        self.queue = queue
        self.interval = interval
    }

    deinit {
        timer?.cancel()
    }

    /// 動かすか止めます。すでにその状態のときは何もしません。
    func run(_ needed: Bool, onTick: @escaping @Sendable () -> Void) {
        guard needed != (timer != nil) else { return }
        timer?.cancel()
        timer = nil
        guard needed else { return }
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now() + interval, repeating: interval)
        source.setEventHandler(handler: onTick)
        source.resume()
        timer = source
    }
}
