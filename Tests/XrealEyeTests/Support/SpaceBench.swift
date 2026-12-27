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
        compositor: SpaceCompositor? = nil, pose: PoseScript = PoseScript(nil), panels: [GlassesPanel] = [],
        pointer: GlassesPointer? = nil, composer: FirstPersonComposer? = nil,
        draw: (@MainActor (GlassesSpaceFrame) async -> Void)? = nil,
        capturePose: @escaping @Sendable (UInt64) -> HeadPose? = { _ in nil }
    ) throws {
        screen = try TestTexture(width: width, height: height, pixelFormat: SpaceCompositor.screenFormat)
        loop = SpaceLoop(
            SpaceContent(
                calibration: calibration, displayMode: displayMode, pose: pose.answer, capturePose: capturePose, panels: panels,
                draw: draw, pointer: pointer, composer: composer),
            compositor: try compositor ?? SpaceCompositor.shared.get())
        loop.open()
    }

    /// 代表の校正値の目で見る、64×36画素の画面です。
    convenience init(_ panels: [GlassesPanel], draw: (@MainActor (GlassesSpaceFrame) async -> Void)? = nil) throws {
        try self.init(width: 64, height: 36, displayMode: .mono, panels: panels, draw: draw)
    }

    func show(_ content: SpaceContent) { loop.show(content) }
    func open() { loop.open() }
    func close() { loop.close() }

    /// 画面を1回更新し、更新の処理とGPUが終わるのを待ちます。
    ///
    /// - Parameters:
    ///   - limit: 描き終わるのを、何秒まで待てるかです。0なら、待たずに前の画像を出します。省くと、負荷の高い環境の遅れを失敗と取り違えない長さにします。
    ///   - period: 期限から何秒後に画面に出るかです。
    ///   - blocker: 渡すと、合図が1になるまで、GPUに描き終えさせません。GPUを待たずに戻ります。
    ///   - blocked: 渡すと、期限を過ぎてから、合図を1にします。
    func refresh(
        waiting limit: TimeInterval = 30, period: TimeInterval = 1 / 60, blocker: (any MTLSharedEvent)? = nil,
        releasing blocked: (any MTLSharedEvent)? = nil
    ) async {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                let deadline = CACurrentMediaTime() + limit + SpaceLoop.composingTime
                var submitted: (any MTLCommandBuffer)?
                loop.refresh(screen.texture, deadline: deadline, displayTime: deadline + period) { commands in
                    if let blocker { commands.encodeWaitForEvent(blocker, value: 1) }
                    submitted = commands
                }
                if let blocked {
                    Thread.sleep(forTimeInterval: max(0, deadline - CACurrentMediaTime()))
                    blocked.signaledValue = 1
                }
                if blocker == nil { submitted?.waitUntilCompleted() }
                continuation.resume()
            }
        }
    }
}

extension SpaceContent {
    /// 代表の校正値の目で、追跡せずに見るものです。
    init(_ panels: [GlassesPanel], draw: (@MainActor (GlassesSpaceFrame) async -> Void)? = nil) {
        self.init(calibration: .typical, displayMode: .mono, pose: { _ in nil }, panels: panels, draw: draw)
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
