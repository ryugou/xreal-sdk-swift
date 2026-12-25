import CoreGraphics
import CoreVideo
import Foundation
import Network
import Observation
import simd
import Testing
#if os(iOS)
import UIKit
#endif
@testable import XrealEye

/// 模擬のメガネに、受信、頭の向きの追跡、メガネの操作をつないで、通しで確かめます。
///
/// 模擬のメガネは1つだけなので、試験は1つずつ順に動かします。
@Suite(.serialized)
struct GlassesSimulatorTests {
    private static let camera = GlassesCalibration.typicalCamera
    private let simulator = GlassesSimulator.shared

    // MARK: - つなぐ

    @Test func 動かしている間は公開の作り方のままの3つの型が実機の代わりにつながる() async throws {
        try await simulator.whileConnected { app in
            #expect(app.events.phases == [.connecting, .awaitingVideo, .live])
            let frame = try #require(app.events.lastFrame)
            #expect(CVPixelBufferGetWidth(frame.pixelBuffer) == 1280)
            #expect(CVPixelBufferGetHeight(frame.pixelBuffer) == 720)
            #expect(abs(frame.receivedAt.timeIntervalSinceNow) < 5)
            #expect(try await app.control.softwareVersion() == "0.0.0.simulator")
            #expect(try await app.control.dspVersion() == "0.0.0.simulator")
            #expect(try await app.control.calibration().camera?.position == Self.camera.position)
            #expect(await app.client.stopAndConfirm() == .deviceStopConfirmed)
        }
    }

    @Test func 終えると接続が切れ次の接続先は実機に戻る() async throws {
        #expect(try simulator.endpoint() == nil)
        // 実機がつながっている環境でも、接続し直さないようにします。
        let app = GlassesApp(timing: EyeHarness.timing { $0.retryDelays = [60] })
        try await simulator.whileRunning {
            let endpoint = try simulator.endpoint()
            #expect(endpoint?.host == EyeProtocol.loopbackHost)
            app.start()
            #expect(await waitUntil { app.isConnected })
        }
        #expect(try simulator.endpoint() == nil)
        #expect(await waitUntil { app.isInterrupted })
        // 流していたコマも、持ち続けません。
        let frame = try #require(app.events.lastFrame)
        #expect(simulator.frame(capturedAt: frame.capturedAt) == nil)
        app.stop()
    }

    @Test(arguments: zip(["始める", "終える", "つなぐ相手を調べる", "コマを探す", "値を読む", "値を変える", "知らせを送る"], [
        { _ = try? $0.start() }, { $0.stop() }, { _ = try? $0.endpoint() }, { _ = $0.frame(capturedAt: 0) },
        { _ = $0.pictures }, { $0.pictures = [] }, { $0.press(.x, isPressed: true) },
    ] as [@Sendable (GlassesSimulator) -> Void]))
    func 始めている途中にほかのスレッドから使っても割り込まない(name: String, use: @escaping @Sendable (GlassesSimulator) -> Void) async {
        let probe = ExclusionProbe()
        let simulator = GlassesSimulator(listen: LoopbackService.listen(pausing: probe))
        #expect(await probe.isIntruded(during: { try? simulator.start() }, by: { use(simulator) }) == false)
        simulator.stop()
    }

    @Test func 始めている途中に待ち受け直しても始められる() throws {
        let interrupt = LockedBox<(@Sendable () -> Void)?>(nil)
        let simulator = GlassesSimulator(listen: { listener, completion in
            interrupt.value?()
            interrupt.mutate { $0 = nil }
            listener.open(completion)
        })
        interrupt.mutate { $0 = { simulator.listenAgain() } }
        try simulator.start()
        #expect(try simulator.endpoint() != nil)
        simulator.stop()
    }

    @Test func 始めている途中に終えると待ち受けを待たずに理由を投げる() {
        let interrupt = LockedBox<(@Sendable () -> Void)?>(nil)
        let simulator = GlassesSimulator(openingTimeout: 30, listen: { _, _ in interrupt.value?() })
        interrupt.mutate { $0 = { DispatchQueue.global().async { simulator.stop() } } }
        #expect(throws: GlassesSimulatorError.listeningFailed(NWError.posix(.ECANCELED) as NSError)) { try simulator.start() }
        interrupt.mutate { $0 = nil }
    }

    @Test func 続けて始めても接続は切れず終えてすぐに始め直せる() async throws {
        try await simulator.whileConnected { app in
            let endpoint = try simulator.endpoint()
            try simulator.start()
            #expect(try simulator.endpoint() == endpoint)
            #expect(!app.isInterrupted)
            app.stop()
            for _ in 0..<20 {
                simulator.stop()
                try simulator.start()
            }
            let next = GlassesApp()
            next.start()
            #expect(await waitUntil { next.isConnected })
            next.stop()
        }
    }

    /// 待ち受けられないとき、待ち受けが整わないとき、映像を描く用意ができないときです。
    @Test(arguments: [
        (GlassesSimulator(listen: { $1(NWError.portInUse) }), .listeningFailed(NWError.portInUse as NSError)),
        (GlassesSimulator(openingTimeout: 0.05, listen: { _, _ in }), .listeningFailed(NWError.posix(.ETIMEDOUT) as NSError)),
        (GlassesSimulator(makeCamera: { throw MetalUnavailable() }), .drawingUnavailable(MetalUnavailable() as NSError)),
    ] as [(GlassesSimulator, GlassesSimulatorError)])
    func 始められなければ理由を投げて止まる(simulator: GlassesSimulator, reason: GlassesSimulatorError) throws {
        #expect(throws: reason) { try simulator.start() }
        #expect(try simulator.endpoint() == nil)
    }

    @Test func 始まりと終わりを一度ずつログに出す() async throws {
        let log = PackageLog("GlassesSimulator")
        for _ in 0..<2 { try simulator.start() }
        for _ in 0..<2 { simulator.stop() }
        let expected = [LoggedEvent(.notice, "started"), LoggedEvent(.notice, "stopped")]
        #expect(try await log.events(including: expected) == expected)
    }

    @Test func 待ち受けの失敗から立ち直り失敗の理由をログに出す() async throws {
        let log = PackageLog("GlassesSimulator")
        #expect(throws: GlassesSimulatorError.self) { try GlassesSimulator(makeCamera: { throw MetalUnavailable() }).start() }
        let isBroken = LockedBox(true)
        let simulator = GlassesSimulator(listen: LoopbackService.listen(failingWhile: isBroken))
        #expect(throws: GlassesSimulatorError.self) { try simulator.start() }
        isBroken.mutate { $0 = false }
        try simulator.start()
        // 待ち受け直しが整う前に終えたときは、失敗ではないので、ログに出しません。
        simulator.listenAgain()
        simulator.stop()
        try simulator.start()
        let endpoint = try #require(try simulator.endpoint())
        isBroken.mutate { $0 = true }
        simulator.listenAgain()
        #expect(try simulator.endpoint() == endpoint)
        simulator.stop()
        let (started, stopped) = (LoggedEvent(.notice, "started"), LoggedEvent(.notice, "stopped"))
        let again = LoggedEvent(.error, "failed to listen again: Network.NWError 48")
        let expected = [
            LoggedEvent(.error, "failed to prepare drawing: MetalUnavailable()"), stopped,
            LoggedEvent(.error, "failed to listen: Network.NWError 48"), stopped,
            started, stopped, started, again, again, again, stopped,
        ]
        #expect(try await log.events(including: expected) == expected)
    }

    @Test func 開始を求められている間だけ映像を送る() async throws {
        let clients = (0..<2).map { _ in
            EyeStreamClient(endpoint: .glasses, timing: EyeHarness.timing { $0.retryDelays = [60] }) { _ in }
        }
        for (round, client) in clients.enumerated() {
            try await simulator.whileRunning {
                let viewer = try RawConnection(port: try #require(try simulator.endpoint()).videoPort)
                try await Task.sleep(for: .milliseconds(200))
                #expect(viewer.count.value == 0)
                client.start()
                #expect(await waitUntil { viewer.count.value >= 3 })
                // 1回目は、止めずに終えます。
                guard round == 1 else { return }
                #expect(await client.stopAndConfirm() == .deviceStopConfirmed)
                // 描き終えたコマが、1枚だけ遅れて届くことがあります。
                let count = viewer.count.value
                try await Task.sleep(for: .milliseconds(200))
                #expect(viewer.count.value <= count + 1)
            }
        }
        // 途切れた受信は、止めるときに、接続し直して停止を求めます。
        for client in clients { client.stop() }
    }

    @Test(arguments: [true, false]) func 抜くか終えるとどのポートの接続も切れる(unplugs: Bool) async throws {
        let client = EyeStreamClient(endpoint: .glasses, timing: EyeHarness.timing { $0.retryDelays = [60] }) { _ in }
        try await simulator.whileRunning {
            let endpoint = try #require(try simulator.endpoint())
            let connections = try [endpoint.videoPort, endpoint.controlPort, endpoint.motionPort].map(RawConnection.init)
            client.start()
            #expect(await waitUntil {
                simulator.press(.x, isPressed: true)
                return connections.allSatisfy { $0.count.value > 0 }
            })
            #expect(connections.allSatisfy { !$0.hasEnded.value })
            if unplugs { simulator.isPluggedIn = false } else { simulator.stop() }
            #expect(await waitUntil { connections.allSatisfy(\.hasEnded.value) })
        }
        client.stop()
    }

    @Test func ケーブルを抜くと見つからなくなり差し直すとつながる() async throws {
        try await simulator.whileConnected(GlassesApp(timing: EyeHarness.timing)) { app in
            try await app.control.setBrightness(3)
            try await app.control.setDisplayMode(.stereo)
            simulator.isPluggedIn = false
            #expect(throws: GlassesInterruption.glassesNotFound) { try simulator.endpoint() }
            #expect(await waitUntil { app.isMissing })
            #expect(!simulator.isPluggedIn)
            simulator.isPluggedIn = true
            #expect(await waitUntil { app.isConnected })
            // 1Sと同じく、画面だけが2Dに戻ります。
            #expect(try await app.control.displayMode() == .mono)
            #expect(simulator.brightness == 3)
        }
    }

    #if os(iOS)
    @Test func 前面に戻ると待ち受け直しつながっている接続は切らない() async throws {
        @MainActor func returnToForeground() {
            NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        }
        let next = GlassesApp()
        try await simulator.whileConnected { app in
            let before = try #require(try simulator.endpoint())
            await returnToForeground()
            #expect(await waitUntil {
                guard let after = try? simulator.endpoint() else { return false }
                return after.videoPort != before.videoPort && after.controlPort != before.controlPort && after.motionPort != before.motionPort
            })
            let frames = app.events.frameCount
            #expect(await waitUntil { app.events.frameCount > frames + 5 })
            #expect(app.isConnected && !app.isInterrupted)
            next.start()
            #expect(await waitUntil { next.isConnected })
            next.stop()
        }
        // 終えた後は、待ち受けません。
        await returnToForeground()
        try await Task.sleep(for: .milliseconds(200))
        #expect(try simulator.endpoint() == nil)
    }
    #endif

    // MARK: - 頭の向き

    @Test func 頭の向きを変えると追跡する向きが滑らかに追い付く() async throws {
        try await simulator.whileConnected { app in
            for head in [HeadPose.turned(left: 30, up: 10, tilted: -15), .turned(left: -70, up: -20)] {
                try simulator.turnHead(to: head.orientation)
                #expect(simulator.headOrientation.angle(to: head.orientation) < 0.05)
                let turning = try #require(app.tracker.pose())
                #expect(turning.orientation.angle(to: head.orientation) > 5)
                #expect(await waitUntil { (app.tracker.pose()?.orientation.angle(to: head.orientation) ?? 180) < 1 })
            }
        }
    }

    @Test func 動かす前に決めた向きから始まる() async throws {
        let head = HeadPose.turned(left: 60, up: -10)
        try simulator.turnHead(to: head.orientation)
        let place = try #require(Self.camera.place(at: CGPoint(x: 0.5, y: 0.5), distance: 1, for: head))
        simulator.pictures = [try SimulatedPicture.sheet(at: place)]
        let colors = LockedBox<[PixelColor]>([])
        let client = EyeStreamClient.receivingFrames { frame in
            colors.mutate { $0 += PixelProbe.color(in: frame.pixelBuffer, x: 640, y: 360).map { [$0] } ?? [] }
        }
        try await simulator.whileRunning {
            client.start()
            #expect(await waitUntil { colors.value.count >= 3 })
            #expect(colors.value.allSatisfy { $0.isClose(to: SimulatedPicture.sheetColor, tolerance: 2) }, "\(colors.value)")
            client.stop()
        }
    }

    @Test func 向きにならない値は拒み長さが1でない向きは受け付ける() throws {
        defer { simulator.reset() }
        let turned = HeadPose.turned(left: 50, up: 10).orientation
        try simulator.turnHead(to: simd_quatf(vector: turned.vector * 3))
        #expect(simulator.headOrientation.angle(to: turned) < 0.05)
        #expect(abs(simulator.headOrientation.length - 1) < 0.001)
        for orientation in UnusableValues.orientations {
            expectError(GlassesSimulatorError.invalidOrientation(orientation)) { try simulator.turnHead(to: orientation) }
        }
        #expect(simulator.headOrientation.angle(to: turned) < 0.05)
    }

    // MARK: - 映像

    @Test func 置いた画像は頭の向きに合わせて映像の中を動く() async throws {
        let place = SIMD3<Float>(0.3, 0.1, -1)
        let sheet = try SimulatedPicture.sheet(at: place)
        simulator.pictures = [sheet]
        try await simulator.whileConnected { app in
            for head in [HeadPose.front, .turned(left: -15, up: 5, tilted: 10), .turned(left: 5, up: -10)] {
                try simulator.turnHead(to: head.orientation)
                try #require(await waitUntil { app.events.lastFrame.map { sheet.isShown(in: $0, for: head) } ?? false })
            }
            // 追跡した向きも、同じコマの絵に合います。
            let frame = try #require(app.events.lastFrame)
            #expect(await waitUntil { app.tracker.pose(for: frame) != nil })
            let pose = try #require(app.tracker.pose(for: frame))
            #expect(sheet.isShown(in: frame, for: pose))
            simulator.pictures = []
            #expect(await waitUntil { app.events.lastFrame.map { !sheet.isShown(in: $0, for: pose) } ?? false })
        }
    }

    @Test func 回っている途中のコマも撮影したときの頭の向きに合う() async throws {
        let frames = LockedBox<[EyeFrame]>([])
        let tracker = HeadTracker { _ in }
        let client = EyeStreamClient.receivingFrames { frame in frames.mutate { $0.append(frame) } }
        let sheet = try SimulatedPicture.sheet(at: [-0.35, 0, -1])
        simulator.pictures = [sheet]
        try await simulator.whileRunning {
            tracker.start()
            client.start()
            #expect(await waitUntil { !frames.value.isEmpty && tracker.pose() != nil })
            try simulator.turnHead(to: HeadPose.turned(left: 40).orientation)
            #expect(await waitUntil { (tracker.pose()?.orientation.angle(to: simulator.headOrientation) ?? 180) < 1 })
            let turning = frames.value.compactMap { frame in tracker.pose(for: frame).map { (frame, $0) } }
                .filter { (2...38).contains($0.1.orientation.angle(to: HeadPose.front.orientation)) }
            #expect(turning.count >= 3)
            #expect(turning.allSatisfy { sheet.isShown(in: $0.0, for: $0.1) })
            client.stop()
            tracker.stop()
        }
    }

    @Test func 決めた画像を頭の向きに関係なく流す() async throws {
        let image = try Poster.image(width: 640, height: 0.5625) { context in
            for (color, x) in [(PixelColor.red, 0.0), (.blue, 0.5)] {
                context.setFillColor(color.cgColor)
                context.fill(CGRect(x: x, y: 0, width: 0.5, height: 1))
            }
        }
        try await simulator.whileConnected { app in
            func showsImage() -> Bool {
                app.events.lastFrame.map { PixelProbe.matches($0.pixelBuffer, left: .red, right: .blue, tolerance: 2) } ?? false
            }
            #expect(!showsImage())
            simulator.cameraImage = image
            simulator.pictures = [try SimulatedPicture.sheet(at: [0, 0, -0.3])]
            try simulator.turnHead(to: HeadPose.turned(left: 90).orientation)
            #expect(await waitUntil { showsImage() })
            #expect(simulator.cameraImage === image)
            simulator.cameraImage = nil
            #expect(await waitUntil { !showsImage() })
        }
    }

    @Test func コマは1秒に約30枚で撮影した時刻は頭の動きと同じ時計で進む() async throws {
        let frames = LockedBox<[(time: UInt64, sequence: UInt64)]>([])
        let client = EyeStreamClient.receivingFrames { frame in frames.mutate { $0.append((frame.capturedAt, frame.sequence)) } }
        try await simulator.whileRunning {
            client.start()
            #expect(await waitUntil { frames.value.count >= 20 })
            #expect(simulator.frame(capturedAt: frames.value[0].time) == nil)
            client.stop()
        }
        let gaps = zip(frames.value.dropFirst(), frames.value).map { $0.time - $1.time }
        #expect(gaps.allSatisfy { $0 >= 33_500_000 })
        // 描くのが間に合わないコマは飛ばすことがありますが、ほとんどは続けて届きます。
        #expect(gaps.sorted()[gaps.count / 2] == 34_000_000)
        #expect(zip(frames.value.dropFirst(), frames.value).allSatisfy { $0.sequence > $1.sequence })
    }

    @Test func 描き終えたコマはほかの処理が終わるのを待って送る() async throws {
        let (probe, isPausing, canDraw) = (ExclusionProbe(), LockedBox(false), DispatchSemaphore(value: 0))
        // 1枚目のコマは、カメラの用意が終わるまで、描かずに待ちます。
        let simulator = GlassesSimulator(listen: LoopbackService.listen(pausing: probe, while: isPausing), makeCamera: {
            let camera = try SimulatedCamera(Self.camera)
            canDraw.wait()
            return camera
        })
        async let starting: Void = repeatConcurrently(1) { _ in try? simulator.start() }
        defer { canDraw.signal() }
        #expect(await waitUntil { (try? simulator.endpoint()) != nil })
        let viewer = try await simulator.watch()
        try await Task.sleep(for: .milliseconds(100))
        isPausing.mutate { $0 = true }
        #expect(await probe.isIntruded(during: { simulator.listenAgain() }, by: {
            canDraw.signal()
            for _ in 0..<10_000 where viewer.count.value == 0 { usleep(1000) }
        }) == false)
        #expect(viewer.count.value > 0)
        await starting
        simulator.stop()
    }

    @Test func 映像を描けない間は理由を1回だけログに出し描ければ送る() async throws {
        let log = PackageLog("GlassesSimulator")
        let exhausted = LockedBox<ExhaustedQueue?>(nil)
        let simulator = GlassesSimulator(makeCamera: {
            let camera = try SimulatedCamera(Self.camera)
            exhausted.mutate { $0 = ExhaustedQueue(camera.context.queue) }
            return camera
        })
        try simulator.start()
        let viewer = try await simulator.watch()
        // 約6コマ分です。
        try await Task.sleep(for: .milliseconds(200))
        #expect(viewer.count.value == 0)
        exhausted.value?.recover()
        #expect(await waitUntil { viewer.count.value > 0 })
        simulator.stop()
        #expect(try await log.count(of: LoggedEvent(.error, "failed to draw video: MetalUnavailable()")) == 1)
    }

    @Test func 画像の追跡を模擬の映像と頭の動きで試せる() async throws {
        let poster = Poster(seed: 3)
        let image = try poster.image(width: 1000)
        let sheet = try SimulatedPicture(
            position: [0.15, -0.05, -0.7], orientation: simd_quatf(angle: -0.3, axis: simd_normalize([0.2, 1, 0.1])), width: 0.3,
            image: image)
        let found = LockedBox<TrackedImage?>(nil)
        let images = ImageTracker(images: [try ReferenceImage(name: "表紙", image: image, width: 0.3)], camera: Self.camera) { result in
            found.mutate { $0 = result.image }
        }
        let tracker = HeadTracker { _ in }
        let client = EyeStreamClient.receivingFrames { frame in
            if let pose = tracker.pose(for: frame) { images.update(frame, for: pose) }
        }
        func isRight() -> Bool {
            guard let found = found.value else { return false }
            return simd_distance(found.position, sheet.position) < 0.01 && found.orientation.angle(to: sheet.orientation!) < 2
        }
        simulator.pictures = [sheet]
        try await simulator.whileRunning {
            tracker.start()
            client.start()
            #expect(await waitUntil { isRight() })
            try simulator.turnHead(to: HeadPose.turned(left: -20, up: -5, tilted: 10).orientation)
            #expect(await waitUntil { (tracker.pose()?.orientation.angle(to: simulator.headOrientation) ?? 180) < 1 })
            #expect(await waitUntil { isRight() })
            client.stop()
            tracker.stop()
        }
    }

    // MARK: - メガネの知らせと設定

    @Test func ボタンと温度と画面の信号の知らせが届きメガネが送らない知らせは拒む() async throws {
        let sent: [GlassesEvent] = [
            .button(.quick, isPressed: true), .button(.quick, isPressed: false), .temperature(36.5, sensor: 2),
            .displaySignal(isPresent: false),
        ]
        let refused: [GlassesEvent] = [
            .temperature(36.5, sensor: -1), .temperature(.nan, sensor: 2), .temperature(1e300, sensor: 2),
        ]
        try await simulator.whileConnected { app in
            #expect(throws: GlassesSimulatorError.unsupportedEvent(.phase(.stopped))) { try simulator.send(.phase(.stopped)) }
            for event in refused { #expect(throws: GlassesSimulatorError.self) { try simulator.send(event) } }
            for event in sent { try simulator.send(event) }
            #expect(await waitUntil { app.notices.count >= sent.count })
            #expect(app.notices == sent)
            #expect(app.controlPhase == .connected)
        }
    }

    @Test func 設定を変えるとその値になり終えても残る() async throws {
        try await simulator.whileConnected { app in
            for (brightness, dimming, mode) in [(9, .dark, .stereo), (0, .clear, .mono), (5, .medium, .mono)] as [(Int, GlassesDimming, GlassesDisplayMode)] {
                try await app.control.setBrightness(brightness)
                try await app.control.setDimming(dimming)
                try await app.control.setDisplayMode(mode)
                #expect(simulator.brightness == brightness)
                #expect(simulator.dimming == dimming)
                #expect(simulator.displayMode == mode)
                #expect(try await app.control.displayMode() == mode)
            }
            try await app.control.setBrightness(7)
            simulator.stop()
            #expect(simulator.brightness == 7)
        }
    }

    // MARK: - 表示への知らせ

    @Test func 値を変えると読んでいる表示に知らせる() throws {
        defer { simulator.reset() }
        let picture = try SimulatedPicture.sheet(at: [0, 0, -1])
        try expectChange(of: { _ = simulator.headOrientation }) { try simulator.turnHead(to: HeadPose.turned(left: 1).orientation) }
        expectChange(of: { _ = simulator.pictures }) { simulator.pictures = [picture] }
        expectChange(of: { _ = simulator.cameraImage }) { simulator.cameraImage = picture.image }
        expectChange(of: { _ = simulator.isPluggedIn }) { simulator.isPluggedIn = false }
        #expect(simulator.pictures.map(\.position) == [[0, 0, -1]])
    }

    @Test func メガネの設定が変わったときだけ読んでいる表示に知らせる() async throws {
        let changes = LockedBox(0)
        try await simulator.whileConnected { app in
            // つながるまでに変わった設定の知らせは、メインスレッドに遅れて届くことがあります。
            await MainActor.run {}
            let brightness = simulator.brightness
            withObservationTracking {
                _ = (simulator.brightness, simulator.dimming, simulator.displayMode)
            } onChange: { changes.mutate { $0 += 1 } }
            try await app.control.setBrightness(brightness)
            _ = try await app.control.displayMode()
            await MainActor.run {}
            #expect(changes.value == 0)
            try await app.control.setBrightness(brightness == 0 ? 1 : 0)
            #expect(await waitUntil { changes.value == 1 })
        }
    }
}
