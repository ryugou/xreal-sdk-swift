import Foundation
import Metal
import QuartzCore

/// ``GlassesSpaceView`` に渡された、描く内容です。
struct SpaceContent: Sendable {
    let calibration: GlassesCalibration
    let displayMode: GlassesDisplayMode
    /// いまから何秒後かを渡すと、そのときの頭の姿勢の見込みを返します。追跡していなければ `nil` です。
    let pose: @Sendable (TimeInterval) -> HeadPose?
    /// カメラの映像を撮影した時刻を渡すと、そのときの頭の姿勢を返します。追跡していなければ `nil` です。
    var capturePose: @Sendable (UInt64) -> HeadPose? = { _ in nil }
    /// 画面に出す板です。奥のものから並べます。
    var panels: [GlassesPanel] = []
    /// 画像を描く処理です。板だけを出すときは `nil` です。
    let draw: (@MainActor (GlassesSpaceFrame) async -> Void)?
    /// 指した先に印を出すものです。
    var pointer: GlassesPointer?
    /// 出しているものを、カメラの映像にも重ねるものです。
    var composer: FirstPersonComposer?
    /// 計測した値を渡す処理です。`nil` なら、計測しません。
    var onMetrics: (@MainActor (GlassesSpaceMetrics) -> Void)?
}

/// 画面を更新するたびに、画像と板をいまの頭の向きに合わせて出し、次の画像を描かせます。
///
/// 描く処理はメインスレッドで動き、遅れることがあります。画面に出す処理は専用のスレッドで動かし、描く処理を待つのは期限までにします。
final class SpaceLoop: @unchecked Sendable {
    /// 画面に出す処理を、期限のどれだけ前までに始めるかです。単位は秒です。
    static let composingTime = 0.004
    /// 描くのにかかると見込む時間を、1回描くごとに短くする割合です。ときどき遅れるときに、待っては間に合わないことを繰り返さないよう、少しずつ短くします。
    private static let drawingTimeDecay = 0.9

    let compositor: SpaceCompositor
    private let condition = NSCondition()
    // 以下は `condition` で守ります。
    private var content: SpaceContent
    /// 画面に置かれている間だけあります。
    private var pool: SpacePicturePool?
    private var isDrawing = false
    /// 画像を描くのにかかると見込む時間です。単位は秒です。
    private var drawingTime = 0.0
    /// 最後に描き終えた画像です。次の画像を描き終えるまで、出し続けます。描くのにかかった時間は、一度出すまで持ちます。
    private var latest: (picture: SpacePicture, drawingTime: TimeInterval?)?
    private var meter = SpaceMeter()
    private var lastPose = HeadPose.front
    /// 描く先を用意できなかったことです。
    private var preparing = FailureLog("GlassesSpaceView", "prepare frame")
    /// 画像と板を画面に出せなかったことです。
    private var showing = FailureLog("GlassesSpaceView", "show frame")

    init(_ content: SpaceContent, compositor: SpaceCompositor) {
        self.content = content
        self.compositor = compositor
    }

    /// 次の更新から、描く内容を替えます。
    func show(_ content: SpaceContent) {
        condition.withLock {
            // 受け取る処理を付けたときから、計測を始めます。
            if self.content.onMetrics == nil { meter = SpaceMeter() }
            if self.content.pointer !== content.pointer { self.content.pointer?.clear() }
            if self.content.composer !== content.composer { self.content.composer?.clear() }
            self.content = content
            // 描かなくなったら、描き終えた画像も、描いている間の画像も捨てます。
            if content.draw == nil, pool != nil { (pool, latest) = (SpacePicturePool(device: compositor.device), nil) }
        }
    }

    /// 画面に置いたときに呼びます。呼ぶまでは、画面を更新しても描かせません。
    func open() {
        condition.withLock { (pool, meter) = (SpacePicturePool(device: compositor.device), SpaceMeter()) }
    }

    /// 画面から外れたときに呼びます。画像を捨て、使い回していたテクスチャを手放します。
    func close() {
        condition.withLock {
            (pool, latest) = (nil, nil)
            content.pointer?.clear()
            content.composer?.clear()
        }
    }

    /// 画面を1回更新します。
    ///
    /// 描き終わりが間に合いそうなら、描かせて待ち、描いたばかりの画像を出します。間に合いそうになければ、先に前の画像を出してから、次の更新で出す画像を描かせます。描く処理がGPUを使っている間は、出す処理が期限に遅れることがあるためです。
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
        let limit = deadline - Self.composingTime
        if canDraw(before: limit) {
            startDrawing(for: screen, displayTime: displayTime)
            waitForDrawing(until: limit)
            compose(onto: screen, deadline: deadline, displayTime: displayTime, present: present)
        } else {
            compose(onto: screen, deadline: deadline, displayTime: displayTime, present: present)
            startDrawing(for: screen, displayTime: displayTime + (displayTime - deadline))
        }
    }

    private func canDraw(before limit: TimeInterval) -> Bool {
        condition.withLock { !isDrawing && CACurrentMediaTime() + drawingTime < limit }
    }

    private func startDrawing(for screen: any MTLTexture, displayTime: TimeInterval) {
        let started = condition.withLock { () -> (@MainActor (GlassesSpaceFrame) async -> Void, SpacePicture, FirstPersonComposer?)? in
            guard !isDrawing, let draw = content.draw, let pool,
                  let picture = preparing.attempt({ try pool.picture(for: layout(for: screen), pose: pose(at: displayTime)) })
            else { return nil }
            isDrawing = true
            return (draw, picture, content.composer)
        }
        guard let (draw, picture, composer) = started else { return }
        let sight = composer?.nextPicture()
        let start = CACurrentMediaTime()
        Task { @MainActor in
            let targets = picture.targets(for: picture.pose) + (sight?.targets(for: picture.pose) ?? [])
            await draw(GlassesSpaceFrame(targets: targets, pose: picture.pose, displayTime: displayTime))
            if let sight { composer?.finish(sight) }
            finish(picture, after: CACurrentMediaTime() - start)
        }
    }

    private func finish(_ picture: SpacePicture, after time: TimeInterval) {
        condition.withLock {
            isDrawing = false
            drawingTime = max(time, drawingTime * Self.drawingTimeDecay)
            // 描いている間に画面から外れていれば、出しません。
            if picture.pool === pool { latest = (picture, time) }
            condition.signal()
        }
    }

    private func waitForDrawing(until limit: TimeInterval) {
        let limit = Date(timeIntervalSinceNow: limit - CACurrentMediaTime())
        condition.withLock { while isDrawing, condition.wait(until: limit) {} }
    }

    private func compose(
        onto screen: any MTLTexture, deadline: TimeInterval, displayTime: TimeInterval,
        present: (any MTLCommandBuffer) -> Void
    ) {
        // 板の画像と指す方向は、利用側の処理から受け取ります。処理が描く内容に触れても止まらないよう、`condition` を持たずに呼びます。
        let (sources, pointer) = condition.withLock { (content.panels, content.pointer) }
        let panels = sources.compactMap { panel in
            panel.picture(at: displayTime, device: compositor.device).map { (panel: panel, picture: $0) }
        }
        let direction = pointer?.direction(after: displayTime - CACurrentMediaTime())
        let (drawn, screens, pose, onMetrics, pictures) = condition.withLock {
            defer { latest?.drawingTime = nil }
            let pose = pose(at: displayTime)
            let mark = point(pointer, toward: direction, at: panels, for: pose)
            let pictures = panels.map(\.picture) + (mark.map { [$0] } ?? [])
            // 画面から外れた後に届いた更新では、渡しません。
            if pool != nil { content.composer?.show(content, pictures, with: compositor) }
            return (latest, layout(for: screen).screens, pose, content.onMetrics, pictures)
        }
        let update = SpaceUpdate(
            deadline: deadline, displayTime: displayTime, posedTime: CACurrentMediaTime(), drawingTime: drawn?.drawingTime)
        do {
            let commands = try compositor.compose(drawn?.picture, pictures, on: screens, for: pose, onto: screen)
            commands.addCompletedHandler { [self] in noteShown($0.error) }
            if let onMetrics { measure(update, by: commands, onMetrics) }
            present(commands)
            commands.commit()
        } catch {
            noteShown(error)
        }
    }

    /// 画面に出した結果をログに反映します。GPUの失敗は、命令を送った後に分かります。
    private func noteShown(_ error: (any Error)?) {
        condition.withLock { showing.report(error) }
    }

    /// 指しているものを調べ、印を返します。`condition` を持っている間に呼びます。
    private func point(
        _ pointer: GlassesPointer?, toward direction: SIMD3<Float>?, at panels: [(panel: GlassesPanel, picture: PanelPicture)],
        for pose: HeadPose
    ) -> PanelPicture? {
        // 画面から外れた後と、付け替えた後に届いた更新では、指しません。
        guard let pointer, pointer === content.pointer, pool != nil else { return nil }
        guard let direction else {
            pointer.clear()
            return nil
        }
        return pointer.point(toward: direction, at: panels, for: pose, device: compositor.device)
    }

    /// 画面に出す命令をGPUが終えたら、計測に加えます。
    private func measure(
        _ update: SpaceUpdate, by commands: any MTLCommandBuffer,
        _ onMetrics: @escaping @MainActor (GlassesSpaceMetrics) -> Void
    ) {
        commands.addCompletedHandler { [self] commands in
            let finishedTime = commands.status == .completed ? commands.gpuEndTime : nil
            guard let metrics = condition.withLock({ meter.add(update, finishedTime: finishedTime) }) else { return }
            DispatchQueue.main.async { onMetrics(metrics) }
        }
    }

    /// `condition` を持っている間に呼びます。
    private func layout(for screen: any MTLTexture) -> SpaceLayout {
        SpaceLayout(
            displayMode: content.displayMode, calibration: content.calibration, width: screen.width, height: screen.height)
    }

    /// この時刻の頭の姿勢の見込みです。追跡できない間は、最後の姿勢です。`condition` を持っている間に呼びます。
    private func pose(at time: TimeInterval) -> HeadPose {
        lastPose = content.pose(time - CACurrentMediaTime()) ?? lastPose
        return lastPose
    }
}
