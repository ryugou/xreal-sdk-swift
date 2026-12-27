import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import Testing
@testable import XrealEye

/// メガネに出しているものを、カメラの映像の同じ場所に重ねることを確かめます。
///
/// メインスレッドから重ねるときは、物体を描き終えるのを待ちません。待つことを確かめる試験だけ、ほかのスレッドから重ねます。
@MainActor
struct FirstPersonComposerTests {
    nonisolated private static let camera = GlassesCalibration.uneven.camera!

    /// 遅れて動く環境でも同じ順に進むよう、間が空いても重ね始めとはみなしません。
    private let composer = FirstPersonComposer(longestWait: 30, longestPause: .infinity)
    /// コマを撮影した時刻と、そのときの頭の姿勢です。
    private let heads = LockedBox<[UInt64: HeadPose]>([:])

    private func bench(
        _ panels: [GlassesPanel] = [], displayMode: GlassesDisplayMode = .mono, calibration: GlassesCalibration = .uneven,
        compositor: SpaceCompositor? = nil, pose: HeadPose = .front, pointer: GlassesPointer? = nil,
        composer: FirstPersonComposer? = nil, draw: (@MainActor (GlassesSpaceFrame) async -> Void)? = nil
    ) throws -> SpaceBench {
        try SpaceBench(
            width: displayMode == .stereo ? 128 : 64, height: 36, displayMode: displayMode, calibration: calibration,
            compositor: compositor, pose: PoseScript(pose), panels: panels, pointer: pointer, composer: composer ?? self.composer,
            draw: draw, capturePose: { [heads] in heads.value[$0] })
    }

    /// カメラだけを替えた校正値です。
    private static func calibration(camera: GlassesViewpoint?) -> GlassesCalibration {
        GlassesCalibration(leftEye: GlassesCalibration.uneven.leftEye, rightEye: GlassesCalibration.uneven.rightEye, camera: camera)
    }

    /// 一色の映像に重ねた結果です。
    private func shot(
        over color: PixelColor = .black, width: Int = 160, height: Int = 90, capturedAt: UInt64 = 0
    ) throws -> TestTexture {
        let picture = try TestPicture.painted(width: width, height: height) { _, _ in color }
        return try TestTexture(
            drawing: try composer.compose(CIImage(cvPixelBuffer: picture), EyeFrame(picture, capturedAt: capturedAt)))
    }

    // MARK: - 場所

    /// 遠くの景色の色です。方向の少しの違いが、色の違いになります。
    nonisolated private static func sky(toward direction: SIMD3<Float>) -> PixelColor {
        func level(_ angle: Float) -> UInt8 { UInt8(128 + 80 * sin(angle * 12)) }
        return PixelColor(red: level(atan2(direction.x, -direction.z)), green: level(asin(direction.y)), blue: 60)
    }

    private static func drawSky(_ frame: GlassesSpaceFrame) async {
        for target in frame.targets {
            let size = SIMD2(Double(target.texture.width), Double(target.texture.height))
            let (viewpoint, pose) = (target.viewpoint, frame.pose)
            try? await TestTexture(target.texture).fill { x, y in
                let place = (SIMD2(Double(x), Double(y)) + 0.5) / size
                return sky(toward: viewpoint.direction(toward: (place - viewpoint.lens.center) / viewpoint.lens.focalLength, for: pose))
            }
        }
    }

    /// - Parameter time: 姿勢が分かっている時刻です。0は1枚目のコマ、33,500,000は、次に届くと見込むコマです。
    @Test(arguments: [GlassesDisplayMode.mono, .stereo], [0, 33_500_000] as [UInt64])
    func 物体を撮影したときの頭の向きとレンズのゆがみに合わせて重ねる(displayMode: GlassesDisplayMode, time: UInt64) async throws {
        // 次のコマの姿勢を見込んで描かせます。まだ分からなければ、いまのコマの姿勢で描かせます。届いたコマの姿勢は、少し違います。
        let pose = HeadPose.turned(left: 12.5, up: 6.4, tilted: 4.6)
        heads.mutate { $0 = [time: .turned(left: 12, up: 6, tilted: 5), 33_600_000: pose] }
        let bench = try bench(displayMode: displayMode, pose: .turned(left: 9, up: -4, tilted: 6), draw: Self.drawSky)
        await bench.refresh()
        _ = try shot()
        await bench.refresh()
        let size = SIMD2(160.0, 90)
        await (try shot(capturedAt: 33_600_000)).compare(tolerance: 3) { x, y in
            // 計算に時間がかかるため、縦と横に3つおきに比べます。
            guard x % 3 == 0, y % 3 == 0 else { return nil }
            let seen = Self.camera.lens.direction(at: (SIMD2(Double(x), Double(y)) + 0.5) / size)
            return Self.sky(toward: Self.camera.direction(toward: seen, for: pose))
        }
    }

    @Test func 板を空間か頭に合わせて重ねる() async throws {
        func panel(at position: SIMD3<Float>, _ color: PixelColor) throws -> GlassesPanel {
            // 近い側が大きく写るため、大きい板では、写った形の中心が板の中心からずれます。
            try GlassesPanel(position: position, width: 0.03, picture: TestPicture.painted(width: 16, height: 9) { _, _ in color })
        }
        let (still, following) = (try panel(at: [0.55, 0.3, -1], .red), try panel(at: [-0.5, -0.25, -1], .blue))
        following.isFixedToHead = true
        let bench = try bench([still, following])
        let turned = HeadPose.turned(left: 12, up: 6, tilted: 10)
        // 追跡していない間は、最後の姿勢で重ねます。
        for (pose, isTracked) in [(HeadPose.front, true), (turned, true), (turned, false)] {
            heads.mutate { $0 = isTracked ? [0: pose] : [:] }
            await bench.refresh()
            let shot = try shot(width: 320, height: 180)
            for (panel, pose, weights) in [(still, pose, SIMD3(1.0, 0, -1)), (following, HeadPose.front, SIMD3(-1.0, 0, 1))] {
                let expected = try #require(Self.camera.point(of: panel.position, for: pose))
                let error = await shot.offset(from: expected, weights: weights)
                #expect(error < 0.2, "ずれ\(error)画素")
            }
        }
    }

    @Test func 指した先の印も重ねる() async throws {
        let direction = HeadPose.turned(left: -14, up: 8).direction
        let pose = HeadPose.turned(left: 5, up: 3, tilted: 4)
        heads.mutate { $0 = [0: pose] }
        await (try bench(pointer: GlassesPointer { _ in direction })).refresh()
        // 何にも当たっていない間は、2 m先に出します。
        let expected = try #require(Self.camera.point(of: direction * 2, for: pose))
        let error = await (try shot(width: 640, height: 360)).offset(from: expected, weights: [1, 0, 0])
        #expect(error < 0.2, "ずれ\(error)画素")
    }

    @Test func 映像の一部だけを写した画像でもその場所に重ねる() async throws {
        let bench = try bench([try GlassesPanel(position: [0, 0, -1], width: 8, picture: TestPicture.split(left: .red, right: .red))])
        await bench.refresh()
        let picture = try TestPicture.painted(width: 64, height: 36) { _, _ in .blue }
        let moved = CIImage(cvPixelBuffer: picture).transformed(by: CGAffineTransform(translationX: 100, y: -50))
        let image = try composer.compose(moved, EyeFrame(picture))
        #expect(image.extent == moved.extent)
        await (try TestTexture(drawing: image)).compare(tolerance: 2) { _, _ in .red }
    }

    @Test func カメラか映像の大きさが変わってもその場所に重ねる() async throws {
        let panel = try GlassesPanel(position: [0.3, 0.2, -1], width: 0.03, picture: TestPicture.split(left: .red, right: .red))
        let other = GlassesViewpoint(
            position: .zero, orientation: HeadPose.front.orientation, lens: LensModel(focalLength: [0.6, 1.1], center: [0.5, 0.5]))
        for (camera, width, height) in [(Self.camera, 160, 90), (Self.camera, 320, 180), (other, 320, 180)] {
            await (try bench([panel], calibration: Self.calibration(camera: camera))).refresh()
            let expected = try #require(camera.point(of: panel.position))
            let error = await (try shot(width: width, height: height)).offset(from: expected, weights: [1, 0, -1])
            #expect(error < 0.2, "ずれ\(error)画素")
        }
    }

    // MARK: - 重なり

    @Test(arguments: [true, false])
    func 前後の重なりと濃さは映像が奥にあるときのメガネの画面と同じになる(hasPanelBehind: Bool) async throws {
        let view = PixelColor(red: 200, green: 120, blue: 40)
        // 奥の板、物体、手前の板は、どれも半透明です。色には、濃さを掛けてあります。
        let (front, back) = (
            try GlassesPanel.centered(PixelColor(red: 90, green: 90, blue: 0), alpha: 153),
            try GlassesPanel.centered(PixelColor(red: 0, green: 60, blue: 100), alpha: 120))
        back.isBehindObjects = true
        let panels = hasPanelBehind ? [back, front] : [front]
        let draw: @MainActor (GlassesSpaceFrame) async -> Void = { frame in
            for target in frame.targets {
                try? await TestTexture(target.texture).fill(alpha: { _, _ in 128 }) { _, _ in PixelColor(red: 89, green: 50, blue: 89) }
            }
        }
        let scene = try GlassesPanel(position: [0, 0, -1], width: 8, picture: TestPicture.painted(width: 16, height: 9) { _, _ in view })
        scene.isBehindObjects = true
        let glasses = try bench([scene] + panels, draw: draw)
        await glasses.refresh()
        let recorded = try bench(panels, draw: draw)
        await recorded.refresh()
        _ = try shot()
        await recorded.refresh()
        let shot = try shot(over: view)
        // 板の真ん中と、物体だけが重なるところです。
        for (place, corner) in [(SIMD3<Float>(0, 0, -1), 0), ([0, 0, -1], 2)] {
            let eye = try #require(GlassesCalibration.uneven.centerEye.point(of: place))
            let lens = try #require(Self.camera.point(of: place))
            let expected = corner == 0
                ? glasses.screen.color(x: Int(eye.x * 64), y: Int((1 - eye.y) * 36)) : glasses.screen.color(x: corner, y: corner)
            let color = corner == 0 ? shot.color(x: Int(lens.x * 160), y: Int((1 - lens.y) * 90)) : shot.color(x: corner, y: corner)
            #expect(color.isClose(to: expected, tolerance: 2), "\(color)、メガネでは\(expected)")
        }
        #expect(shot.isOpaque)
    }

    // MARK: - 描かせる量

    @Test(arguments: [
        (.mono, [GlassesCalibration.uneven.centerEye]),
        (.stereo, [GlassesCalibration.uneven.leftEye, GlassesCalibration.uneven.rightEye]),
    ] as [(GlassesDisplayMode, [GlassesViewpoint])])
    func 重ねたコマごとに1枚だけカメラの視点の描く先を最後に加える(displayMode: GlassesDisplayMode, eyes: [GlassesViewpoint]) async throws {
        var places: [[SIMD3<Float>]] = []
        let bench = try bench(displayMode: displayMode) { places.append($0.targets.map(\.viewpoint.position)) }
        for _ in 0..<2 { await bench.refresh() }
        for _ in 0..<2 {
            _ = try shot()
            for _ in 0..<2 { await bench.refresh() }
        }
        let glasses = eyes.map(\.position)
        let both = glasses + [Self.camera.position]
        #expect(places == [glasses, glasses, both, glasses, both, glasses])
    }

    // MARK: - 重ねないとき

    /// 渡した画像をそのまま返すかどうかです。
    private func isUntouched(by composer: FirstPersonComposer? = nil) throws -> Bool {
        let picture = try TestPicture.split()
        let image = CIImage(cvPixelBuffer: picture)
        return try (composer ?? self.composer).compose(image, EyeFrame(picture)) === image
    }

    @Test func 画面に出していない間は映像のまま返す() async throws {
        #expect(try isUntouched())
        let bench = try bench([try GlassesPanel.centered(.red)])
        #expect(try isUntouched())
        await bench.refresh()
        #expect(try !isUntouched())
        bench.close()
        #expect(try isUntouched())
        // 外した後に、更新が1回届くことがあります。
        await bench.refresh()
        #expect(try isUntouched())
        bench.open()
        await bench.refresh()
        #expect(try !isUntouched())
    }

    @Test func ほかのものに付け替えると重ねるのをやめる() async throws {
        let bench = try bench([try GlassesPanel.centered(.red)])
        await bench.refresh()
        #expect(try !isUntouched())
        let other = FirstPersonComposer()
        var content = SpaceContent([try GlassesPanel.centered(.red)])
        content.composer = other
        bench.show(content)
        await bench.refresh()
        #expect(try isUntouched())
        #expect(try !isUntouched(by: other))
    }

    @Test func 描く処理を外すと物体を重ねない() async throws {
        let bench = try bench { frame in
            for target in frame.targets { try? await TestTexture(target.texture).fill { _, _ in .red } }
        }
        await bench.refresh()
        _ = try shot()
        await bench.refresh()
        #expect(try shot().color(x: 80, y: 45).isClose(to: .red, tolerance: 2))
        var content = SpaceContent([])
        content.composer = composer
        bench.show(content)
        await bench.refresh()
        #expect(try shot().color(x: 80, y: 45) == .black)
    }

    @Test(arguments: [false, true])
    func 描いている間に画面を更新しても使い画面から外れたものは置き直しても使わない(isClosed: Bool) async throws {
        let compositor = try SpaceCompositor.shared.get()
        let content = SpaceContent([]) { _ in }
        composer.show(content, [], with: compositor)
        _ = try shot()
        let picture = try #require(composer.nextPicture())
        try await TestTexture(picture.textures[0]).fill { _, _ in .red }
        if isClosed { composer.clear() }
        composer.show(content, [], with: compositor)
        composer.finish(picture)
        #expect(try shot().color(x: 80, y: 45).isClose(to: isClosed ? .black : .red, tolerance: 2))
    }

    @Test func 撮影の時刻が上限に近くても重ねられる() async throws {
        await (try bench([try GlassesPanel(position: [0, 0, -1], width: 8, picture: TestPicture.split(right: .red))])).refresh()
        #expect(try shot(capturedAt: .max).color(x: 80, y: 45).isClose(to: .red, tolerance: 2))
    }

    // MARK: - 重ねられないとき

    /// この大きさの、黒い画像です。
    nonisolated private static func black(_ size: CGSize) -> CIImage { CIImage.black.cropped(to: CGRect(origin: .zero, size: size)) }

    @Test func 使えない大きさの画像なら理由を投げる() async throws {
        let frame = EyeFrame(try TestPicture.blank(width: 160, height: 90))
        let compositor = try SpaceCompositor.shared.get()
        // 画面に出していない間も、範囲の決まっていない画像、空の画像、整数に直せない大きさの画像は断ります。
        var images = [CIImage.black, .empty(), Self.black(CGSize(width: 1e10, height: 90)), Self.black(CGSize(width: 160, height: 1e10))]
        for isShown in [false, true] {
            if isShown {
                await (try bench([try GlassesPanel.centered(.red)])).refresh()
                let longest = compositor.device.longestTextureSide
                images += [Self.black(CGSize(width: longest + 1, height: 90)), Self.black(CGSize(width: 160, height: longest + 1))]
            }
            for image in images {
                #expect(throws: FirstPersonComposerError.invalidImageSize(image.extent.size)) { try composer.compose(image, frame) }
            }
        }
    }

    @Test func カメラのない校正値なら理由を投げる() async throws {
        await (try bench([try GlassesPanel.centered(.red)], calibration: Self.calibration(camera: nil))).refresh()
        #expect(throws: FirstPersonComposerError.cameraMissing) { try shot() }
    }

    @Test func 描く命令を作れなければ理由を投げ作れれば重ねる() async throws {
        let compositor = try SpaceCompositor()
        let bench = try bench([try GlassesPanel.centered(.red)], compositor: compositor)
        await bench.refresh()
        let exhausted = ExhaustedQueue(compositor.context.queue)
        #expect(throws: FirstPersonComposerError.drawingUnavailable(MetalUnavailable() as NSError)) { try shot() }
        exhausted.recover()
        #expect(try !isUntouched())
    }

    @Test func 物体を描く先を用意できなければ待つのをやめて理由を投げる() async throws {
        // 物体は、頭が動いた分をずらせるよう、映像より広く描きます。その画像だけが、GPUで扱える大きさを超えます。
        let camera = GlassesViewpoint(
            position: .zero, orientation: HeadPose.front.orientation, lens: LensModel(focalLength: [0.475, 100], center: [0.5, 0.5]))
        let composer = FirstPersonComposer(longestWait: 600, longestPause: 0.5)
        let bench = try bench(calibration: Self.calibration(camera: camera), composer: composer) { _ in }
        await bench.refresh()
        let longest = try SpaceCompositor.shared.get().device.longestTextureSide
        let size = CGSize(width: longest * 49 / 50, height: 1)
        let result = try shotInBackground(by: composer, over: Self.black(size))
        for _ in 0..<1000 where result.value == nil { await bench.refresh() }
        #expect(result.value == .failure(.invalidImageSize(size)))
    }

    // MARK: - 重ね始め

    /// 録画と同じように、メインスレッドでないスレッドから重ねます。
    private func shotInBackground(
        by composer: FirstPersonComposer, over image: CIImage = black(CGSize(width: 160, height: 90))
    ) throws -> LockedBox<Result<CIImage, FirstPersonComposerError>?> {
        let frame = EyeFrame(try TestPicture.blank(width: 160, height: 90))
        let result = LockedBox<Result<CIImage, FirstPersonComposerError>?>(nil)
        DispatchQueue.global(qos: .userInitiated).async {
            let shot = Result { () throws(FirstPersonComposerError) in try composer.compose(image, frame) }
            result.mutate { $0 = shot }
        }
        return result
    }

    @Test func 重ね始めは描き終えるのを待ち前に描いた物体を使わない() async throws {
        let composer = FirstPersonComposer(longestWait: 600, longestPause: 0.1)
        heads.mutate { $0 = [0: .turned(left: 12, up: 6, tilted: 5)] }
        let color = LockedBox(PixelColor.red)
        let bench = try bench(composer: composer) { frame in
            let color = color.value
            for target in frame.targets { try? await TestTexture(target.texture).fill { _, _ in color } }
        }
        await bench.refresh()
        for expected in [PixelColor.red, .blue] {
            color.mutate { $0 = expected }
            let result = try shotInBackground(by: composer)
            // 重ね始めてから、描かせます。
            try await Task.sleep(for: .milliseconds(50))
            #expect(result.value == nil)
            for _ in 0..<1000 where result.value == nil { await bench.refresh() }
            let image = try #require(result.value).get()
            await (try TestTexture(drawing: image)).compare(tolerance: 2) { _, _ in expected }
            // 続けて重ねていないとみなすまで、間を空けます。
            try await Task.sleep(for: .milliseconds(200))
        }
    }

    @Test func 描き終えなければ待つのをやめ板だけを重ねる() async throws {
        let composer = FirstPersonComposer(longestWait: 0.05, longestPause: 0.5)
        let panel = try GlassesPanel(position: [0, 0, -1], width: 8, picture: TestPicture.split(right: .red))
        let bench = try bench([panel], composer: composer) { _ in }
        await bench.refresh()
        // 画面を更新しないので、物体は描かれません。
        let result = try shotInBackground(by: composer)
        try #require(await waitUntil { result.value != nil })
        let image = try #require(result.value).get()
        #expect(try TestTexture(drawing: image).color(x: 80, y: 45).isClose(to: .red, tolerance: 2))
    }

    @Test func 待っても描き終わらないときは待たない() async throws {
        let composer = FirstPersonComposer(longestWait: 60, longestPause: 0)
        // 物体がないときです。
        await (try bench([try GlassesPanel.centered(.red)], composer: composer)).refresh()
        let result = try shotInBackground(by: composer)
        #expect(await waitUntil { result.value != nil })
        // メインスレッドから重ねるときです。待つと、描く処理も止まります。
        await (try bench(composer: composer) { _ in }).refresh()
        let start = ContinuousClock.now
        _ = try composer.compose(Self.black(CGSize(width: 160, height: 90)), EyeFrame(TestPicture.blank(width: 160, height: 90)))
        #expect(ContinuousClock.now - start < .seconds(60))
    }

    @Test func 待っている間に画面から外れると待つのをやめる() async throws {
        let composer = FirstPersonComposer(longestWait: 600, longestPause: 0.5)
        let bench = try bench(composer: composer) { _ in }
        await bench.refresh()
        let result = try shotInBackground(by: composer)
        try await Task.sleep(for: .milliseconds(50))
        #expect(result.value == nil)
        bench.close()
        #expect(await waitUntil { result.value != nil })
    }

    // MARK: - 同時に使うとき

    @Test func 同時に重ねても1つずつ行う() async throws {
        let composer = FirstPersonComposer(longestWait: 600, longestPause: 0)
        let begun = LockedBox(0)
        var content = SpaceContent([]) { _ in }
        content.capturePose = { _ in
            begun.mutate { $0 += 1 }
            return nil
        }
        composer.show(content, [], with: try SpaceCompositor.shared.get())
        // 1つ目は、物体を描き終えるのを待ち続けます。その間は、2つ目が重ね始めません。
        let first = try shotInBackground(by: composer)
        try #require(await waitUntil { begun.value == 1 })
        let second = try shotInBackground(by: composer)
        try await Task.sleep(for: .milliseconds(200))
        #expect(begun.value == 1)
        composer.clear()
        #expect(await waitUntil { first.value != nil && second.value != nil })
    }

    @Test(arguments: ["出しているものを替える", "画面から外れる", "次に描く画像を取り出す", "描き終えた画像を受け取る"])
    func 重ねるものを選んでいる途中にほかのスレッドから使っても割り込まない(name: String) async throws {
        let probe = ExclusionProbe()
        let compositor = try SpaceCompositor.shared.get()
        var content = SpaceContent([]) { _ in }
        content.capturePose = { _ in
            probe.pause()
            return nil
        }
        composer.show(content, [], with: compositor)
        let drawn = try SpacePicturePool(device: compositor.device).picture(
            for: SpaceLayout(displayMode: .mono, calibration: .typical, width: 16, height: 9), pose: .front)
        let frame = EyeFrame(try TestPicture.blank(width: 16, height: 9))
        let isIntruded = await probe.isIntruded(during: { [composer] in
            _ = try? composer.compose(Self.black(CGSize(width: 16, height: 9)), frame)
        }, by: { [composer, content] in
            switch name {
            case "出しているものを替える": composer.show(content, [], with: compositor)
            case "画面から外れる": composer.clear()
            case "次に描く画像を取り出す": _ = composer.nextPicture()
            default: composer.finish(drawn)
            }
        })
        #expect(isIntruded == false)
    }

    // MARK: - 録画

    @Test func 録画した動画に重なる() async throws {
        let panel = try GlassesPanel.centered(PixelColor(red: 30, green: 200, blue: 30))
        await (try bench([panel])).refresh()
        let file = TemporaryFile()
        let recorder = try EyeRecorder(to: file.url, resolution: .low, compose: composer.compose)
        await recorder.appendAndWait(try TestPicture.split(width: 640, height: 360), at: CMTime(value: 1, timescale: 1))
        try await recorder.finish()
        let picture = try #require(try await Movie(file.url).frames.first?.picture)
        let place = try #require(Self.camera.point(of: panel.position))
        for (x, y, expected) in [
            (Int(place.x * 640), Int((1 - place.y) * 360), PixelColor(red: 30, green: 200, blue: 30)), (20, 20, .red), (620, 20, .blue),
        ] {
            #expect(try #require(PixelProbe.color(in: picture, x: x, y: y)).isClose(to: expected, tolerance: 24))
        }
    }
}
