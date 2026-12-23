import Foundation
import Metal
import QuartzCore
import Testing
@testable import XrealEye

/// 画面の代わりのテクスチャを、1回ずつ更新します。
final class SpaceBench: @unchecked Sendable {
    let screen: TestTexture
    private let loop: SpaceLoop
    private let queue = DispatchQueue(label: "bench.refresh")

    init(
        width: Int, height: Int, displayMode: GlassesDisplayMode, calibration: GlassesCalibration = .typical,
        compositor: SpaceCompositor? = nil, pose: PoseScript = PoseScript(nil),
        draw: @escaping @MainActor (GlassesSpaceFrame) async -> Void
    ) throws {
        screen = try TestTexture(width: width, height: height)
        loop = SpaceLoop(
            SpaceContent(calibration: calibration, displayMode: displayMode, pose: pose.answer, draw: draw),
            compositor: try compositor ?? SpaceCompositor.shared.get())
        loop.open()
    }

    func show(_ content: SpaceContent) { loop.show(content) }
    func open() { loop.open() }
    func close() { loop.close() }

    /// 画面を1回更新します。画像を出したら、GPUが描き終わるのを待って `true` を返します。
    ///
    /// - Parameters:
    ///   - limit: 描き終わるのを、何秒まで待てるかです。0なら、待たずに前の画像を出します。省くと、負荷の高い環境の遅れを失敗と取り違えない長さにします。
    ///   - period: 期限から何秒後に画面に出るかです。
    ///   - blocker: 渡すと、合図が1になるまで、GPUに描き終えさせません。描き終わりを待たずに戻ります。
    @discardableResult
    func refresh(
        waiting limit: TimeInterval = 30, period: TimeInterval = 1 / 60, blocker: (any MTLSharedEvent)? = nil
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                var isPresented = false
                let deadline = CACurrentMediaTime() + limit + SpaceLoop.composingTime
                loop.refresh(screen.texture, deadline: deadline, displayTime: deadline + period) { commands in
                    isPresented = true
                    if let blocker {
                        commands.encodeWaitForEvent(blocker, value: 1)
                        continuation.resume(returning: true)
                    } else {
                        commands.addCompletedHandler { _ in continuation.resume(returning: true) }
                    }
                }
                if !isPresented { continuation.resume(returning: false) }
            }
        }
    }
}

/// 開くまで待たせます。
@MainActor
final class Gate {
    private var isOpen = false
    private var waiter: CheckedContinuation<Void, Never>?

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiter = $0 }
    }

    func open() {
        isOpen = true
        waiter?.resume()
        waiter = nil
    }
}
