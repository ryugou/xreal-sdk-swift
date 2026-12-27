import Foundation
import QuartzCore

/// 層を出している画面の更新に合わせて、専用のスレッドから `onRefresh` を呼びます。
final class SpaceRefresher: NSObject, CAMetalDisplayLinkDelegate, @unchecked Sendable {
    let layer: CAMetalLayer
    private let onRefresh: (CAMetalDisplayLink.Update) -> Void
    private let lock = NSLock()
    // 以下は `lock` で守ります。
    private var runLoop: RunLoop?
    private var isStopped = false

    init(layer: CAMetalLayer, onRefresh: @escaping (CAMetalDisplayLink.Update) -> Void) {
        self.layer = layer
        self.onRefresh = onRefresh
    }

    func start() {
        let thread = Thread { [self] in run() }
        thread.name = "glasses.space"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// 呼んだ後に、更新が1回だけ届くことがあります。
    func stop() {
        let runLoop = lock.withLock {
            isStopped = true
            return self.runLoop
        }
        // 待っているスレッドを起こし、`run()` の繰り返しを抜けさせます。
        runLoop?.perform { CFRunLoopStop(CFRunLoopGetCurrent()) }
    }

    private func run() {
        let link = CAMetalDisplayLink(metalLayer: layer)
        link.delegate = self
        link.preferredFrameLatency = 1
        link.add(to: .current, forMode: .default)
        lock.withLock { runLoop = .current }
        while lock.withLock({ !isStopped }) { RunLoop.current.run(mode: .default, before: .distantFuture) }
        link.invalidate()
    }

    func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        onRefresh(update)
    }
}
