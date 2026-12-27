import Foundation
import Metal
import QuartzCore

/// ``GlassesSpaceView`` に渡された、描く内容です。
struct SpaceContent: Sendable {
    let calibration: GlassesCalibration
    let displayMode: GlassesDisplayMode
    /// いまから何秒後かを渡すと、そのときの頭の姿勢の見込みを返します。追跡していなければ `nil` です。
    let pose: @Sendable (TimeInterval) -> HeadPose?
    let draw: @MainActor (GlassesSpaceFrame) async -> Void
}

/// 画面を更新するたびに次の画像を描かせ、描き終えた画像を画面に出します。
///
/// 描く処理はメインスレッドで動き、遅れることがあります。画面に出す処理は専用のスレッドで動かし、描く処理を待つのは期限までにします。
final class SpaceLoop: @unchecked Sendable {
    /// 画面に出す画像を、期限のどれだけ前に決めるかです。単位は秒です。
    static let composingTime = 0.004

    let compositor: SpaceCompositor
    private let condition = NSCondition()
    // 以下は `condition` で守ります。
    private var content: SpaceContent
    /// 画面に置かれている間だけあります。
    private var pool: SpacePicturePool?
    private var isDrawing = false
    /// 描き終えて、まだ画面に出していない画像です。
    private var finished: SpacePicture?
    private var lastPose = HeadPose.front
    /// 描く先を用意できなかったことです。
    private var preparing = FailureLog("GlassesSpaceView", "prepare frame")
    /// 描いた画像を画面に出せなかったことです。
    private var showing = FailureLog("GlassesSpaceView", "show frame")

    init(_ content: SpaceContent, compositor: SpaceCompositor) {
        self.content = content
        self.compositor = compositor
    }

    /// 次の画像から、描く内容を替えます。
    func show(_ content: SpaceContent) {
        condition.withLock { self.content = content }
    }

    /// 画面に置いたときに呼びます。呼ぶまでは、画面を更新しても描かせません。
    func open() {
        condition.withLock { pool = SpacePicturePool(device: compositor.device) }
    }

    /// 画面から外れたときに呼びます。画像を捨て、使い回していたテクスチャを手放します。
    func close() {
        condition.withLock { (pool, finished) = (nil, nil) }
    }

    /// 画面を1回更新します。前の画像を描き終えていれば、次の画像を描かせます。
    ///
    /// 期限までに描き終わらなければ、遅れて描き終えていた前の画像を出します。それもなければ何も出さず、画面にはいまの画像が残ります。
    ///
    /// - Parameters:
    ///   - screen: 画面に出すテクスチャです。
    ///   - deadline: 画面に出す命令を送る期限です。
    ///   - displayTime: 画面に出る見込みの時刻です。時刻はどちらも `CACurrentMediaTime()` と同じ時計の秒数です。
    ///   - present: 命令の入れ物に、画面に出す命令を加えます。
    func refresh(
        _ screen: any MTLTexture, deadline: TimeInterval, displayTime: TimeInterval,
        present: (any MTLCommandBuffer) -> Void
    ) {
        startDrawing(width: screen.width, height: screen.height, displayTime: displayTime)
        guard let picture = finishedPicture(before: deadline - Self.composingTime) else { return }
        do {
            try compositor.compose(picture, onto: screen) { commands in
                commands.addCompletedHandler { [self] in noteShown($0.error) }
                present(commands)
            }
        } catch {
            noteShown(error)
        }
    }

    /// 画面に出した結果をログに反映します。GPUの失敗は、命令を送った後に分かります。
    private func noteShown(_ error: (any Error)?) {
        condition.withLock { showing.report(error) }
    }

    private func startDrawing(width: Int, height: Int, displayTime: TimeInterval) {
        let started = condition.withLock { () -> (SpaceContent, SpaceLayout, SpacePicture, HeadPose)? in
            let layout = SpaceLayout(
                displayMode: content.displayMode, calibration: content.calibration, width: width, height: height)
            guard !isDrawing, let pool, let picture = preparing.attempt({ try pool.picture(for: layout) }) else { return nil }
            isDrawing = true
            lastPose = content.pose(displayTime - CACurrentMediaTime()) ?? lastPose
            return (content, layout, picture, lastPose)
        }
        guard let (content, layout, picture, pose) = started else { return }
        Task { @MainActor in
            let targets = zip(layout.viewpoints, picture.textures).map { GlassesSpaceFrame.Target(viewpoint: $0, texture: $1) }
            await content.draw(GlassesSpaceFrame(targets: targets, pose: pose, displayTime: displayTime))
            finish(picture)
        }
    }

    private func finish(_ picture: SpacePicture) {
        condition.withLock {
            isDrawing = false
            // 描いている間に画面から外れていれば、出しません。
            if picture.pool === pool { finished = picture }
            condition.signal()
        }
    }

    private func finishedPicture(before deadline: TimeInterval) -> SpacePicture? {
        let limit = Date(timeIntervalSinceNow: deadline - CACurrentMediaTime())
        return condition.withLock {
            while isDrawing, condition.wait(until: limit) {}
            defer { finished = nil }
            return finished
        }
    }
}
