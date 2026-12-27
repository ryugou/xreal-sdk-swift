import CoreGraphics
import CoreVideo
import Foundation
import Network
import Observation
import simd
#if os(iOS)
import UIKit
#endif

/// 模擬のメガネが、求めに応えられなかった理由です。
public enum GlassesSimulatorError: Error, Equatable, Sendable {
    /// この機器の中で、接続を待ち受けられませんでした。値は、Networkが報告した理由です。模擬のメガネは止まっています。
    case listeningFailed(NSError)
    /// Eyeの映像を描く用意ができませんでした。値は、Metalが報告した理由です。模擬のメガネは止まっています。
    case drawingUnavailable(NSError)
    /// 長さが0のものと、有限の数でない値を含むものは、頭と画像の向きになりません。
    case invalidOrientation(simd_quatf)
    /// 画像の場所が、有限の数でない値を含みます。
    case invalidPosition(SIMD3<Float>)
    /// 画像の幅が、0より大きい有限の数ではありません。
    case invalidWidth(Float)
    /// メガネが送ることのない知らせです。何も送っていません。
    case unsupportedEvent(GlassesEvent)
}

/// アプリの中で動かす、模擬のメガネです。XREAL 1SとXREAL Eyeがなくても、アプリの動きを確かめられます。
///
/// 動かしている間に始めた ``EyeStreamClient``、``HeadTracker``、``GlassesControl`` は、実機の代わりに、このメガネとつながります。通信はこの機器の中だけで行います。
///
/// どのスレッドからでも使えます。SwiftUIの表示で値を読むと、変わるたびに描き直されます。
public final class GlassesSimulator: Observable, @unchecked Sendable {
    /// 模擬のメガネです。1つのアプリで動かせるのは、これだけです。
    public static let shared = GlassesSimulator()

    /// 頭を進めて、センサーの値を送る間隔（秒）です。
    private static let tick = 0.004
    /// 映像のコマの間隔（ナノ秒）です。Eyeと同じ、1秒に約30コマです。
    private static let frameInterval: UInt64 = 33_500_000
    /// 知らせてから受け取られるまで残しておく、コマの数です。
    private static let keptFrames = 8
    private static let log = EventLog("GlassesSimulator")

    private let registrar = ObservationRegistrar()
    private let queue = DispatchQueue(label: "glasses.simulator", qos: .userInteractive)
    private let openingTimeout: TimeInterval
    private let listen: LoopbackService.Listen
    private let makeCamera: @Sendable () throws -> SimulatedCamera

    // 以下は `queue` の中だけで使います。
    private var isRunning = false
    /// 待ち受けを始められなかった理由です。
    private var openingError: (any Error)?
    private lazy var video = LoopbackService(queue: queue, listen: listen)
    private lazy var motion = LoopbackService(queue: queue, listen: listen)
    private lazy var control = LoopbackService(queue: queue, listen: listen) { [weak self] message, connection in
        self?.answer(message, on: connection)
    }
    private lazy var ticker = EyeTicker(queue: queue, interval: Self.tick)
    private var settings = SimulatedSettings()
    private var head = SimulatedHead()
    private var clock = SimulatedClock()
    private var scene: [SimulatedPicture] = []
    private var fixedImage: CGImage?
    /// 次のコマを撮る、メガネの時計の時刻です。
    private var nextFrameAt: UInt64 = 0
    private var isDrawing = false
    private var frameCount: UInt64 = 0
    private var frames: [EyeFrame] = []

    private let drawing = DispatchQueue(label: "glasses.simulator.camera", qos: .userInitiated)
    // 以下は `drawing` の中だけで使います。
    /// 最初に動かすときに用意します。
    private var camera: SimulatedCamera?
    private var failures = FailureLog("GlassesSimulator", "draw video")

    /// - Parameters:
    ///   - openingTimeout: 待ち受けが整うのを待つ時間（秒）の上限です。この機器の中だけなので、ふつうは数ミリ秒で整います。
    ///   - listen: 1つのポートの待ち受けを始めます。
    ///   - makeCamera: 映像を描く用意をします。
    init(
        openingTimeout: TimeInterval = 2, listen: @escaping LoopbackService.Listen = { $0.open($1) },
        makeCamera: @escaping @Sendable () throws -> SimulatedCamera = { try SimulatedCamera(GlassesCalibration.typicalCamera) }
    ) {
        self.openingTimeout = openingTimeout
        self.listen = listen
        self.makeCamera = makeCamera
        #if os(iOS)
        // iOSは、アプリを止めている間に、待ち受けているポートを使えなくすることがあります。
        NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil
        ) { [weak self] _ in self?.listenAgain() }
        #endif
    }

    // MARK: - 始めると終える

    /// 模擬のメガネを動かします。すでに動いているときは何もしません。
    ///
    /// 待ち受けと映像の用意が整うまで、短い間だけ待ちます。``EyeStreamClient`` などを始める前に、アプリの起動のときに呼んでください。すでに実機とつながっている接続は、切り替わりません。
    ///
    /// サンドボックスの中で動くmacOSのアプリでは、接続を受け付ける権限（`com.apple.security.network.server`）と、接続する権限（`com.apple.security.network.client`）が要ります。
    public func start() throws(GlassesSimulatorError) {
        let opened = DispatchSemaphore(value: 0)
        let isNew = queue.sync {
            guard !isRunning else { return false }
            isRunning = true
            open([control, video, motion]) { [weak self] error in
                self?.openingError = error
                opened.signal()
            }
            head.settle()
            ticker.run(true) { [weak self] in self?.advance() }
            return true
        }
        guard isNew else { return }
        do throws(GlassesSimulatorError) {
            // 待ち受けが整うのを待つ間に、映像を描く用意をします。
            try prepareCamera()
            try waitForListening(opened)
        } catch {
            stop()
            throw error
        }
        Self.log.notice("started")
    }

    private func prepareCamera() throws(GlassesSimulatorError) {
        do {
            try drawing.sync { if camera == nil { camera = try makeCamera() } }
        } catch {
            Self.log.failed(to: "prepare drawing", error)
            throw .drawingUnavailable(error as NSError)
        }
    }

    private func waitForListening(_ opened: DispatchSemaphore) throws(GlassesSimulatorError) {
        let isInTime = opened.wait(timeout: .now() + openingTimeout) == .success
        let error = isInTime ? queue.sync { openingError } : NWError.posix(.ETIMEDOUT)
        guard let error else { return }
        Self.log.failed(to: "listen", error)
        throw .listeningFailed(error as NSError)
    }

    /// 模擬のメガネを終えます。接続はすべて切れ、次の接続から実機とつながります。
    ///
    /// 頭の向き、置いた画像、メガネの設定、ケーブルの抜き差しは、次に始めるときまで残ります。
    public func stop() {
        queue.sync {
            guard isRunning else { return }
            Self.log.notice("stopped")
            isRunning = false
            ticker.run(false) {}
            for service in [control, video, motion] { service.close() }
            settings.isStreaming = false
            frames = []
        }
    }

    /// 1つずつ、順に待ち受けを始めます。
    private func open(_ services: [LoopbackService], _ completion: @escaping @Sendable ((any Error)?) -> Void) {
        guard let first = services.first else { return completion(nil) }
        first.open { [weak self] error in
            if let error { completion(error) } else { self?.open(Array(services.dropFirst()), completion) }
        }
    }

    /// 待ち受け直せなければ、理由をログに出し、いまの待ち受けのまま続けます。
    func listenAgain() {
        queue.async { [self] in
            guard isRunning else { return }
            for service in [control, video, motion] {
                service.open { [weak self] error in
                    // 整う前に終えたときは、失敗ではありません。
                    guard let error, let self, isRunning else { return }
                    Self.log.failed(to: "listen again", error)
                }
            }
        }
    }

    // MARK: - 頭と、まわりのもの

    /// 頭を向ける先です。はじめは正面です。``turnHead(to:)`` で変わります。
    ///
    /// 座標は、正面を向いているときの右がX、上がY、手前がZです。
    public var headOrientation: simd_quatf { read(\.headOrientation) { simd_quatf(head.target) } }

    /// 頭を向けます。
    ///
    /// 人の頭のように滑らかに回ります。向き直るまでの時間は、30度で約0.3秒、180度で約0.6秒です。模擬のメガネを動かす前に向けると、その向きから始まります。
    ///
    /// - Parameter orientation: 頭の向きです。座標は ``headOrientation`` と同じです。長さは使わないため、1でなくてもかまいません。
    public func turnHead(to orientation: simd_quatf) throws(GlassesSimulatorError) {
        guard let target = orientation.unit else { throw .invalidOrientation(orientation) }
        turnHead(toward: target)
    }

    /// - Parameter target: 長さが1の向きです。
    func turnHead(toward target: simd_quatf) {
        write(\.headOrientation) { head.target = simd_quatd(target).normalized }
    }

    /// まわりに置く画像です。頭の向きに合わせて、Eyeの映像に写ります。
    public var pictures: [SimulatedPicture] {
        get { read(\.pictures) { scene } }
        set { write(\.pictures) { scene = newValue } }
    }

    /// Eyeの映像として、そのまま流す画像です。
    ///
    /// 頭の向きに関係なく流し、``pictures`` は写りません。縦横の比が映像と違うときは、全体を収め、余白を黒にします。`nil` にすると、``pictures`` の写る映像に戻ります。
    public var cameraImage: CGImage? {
        get { read(\.cameraImage) { fixedImage } }
        set { write(\.cameraImage) { fixedImage = newValue } }
    }

    // MARK: - メガネ

    /// メガネがケーブルでつながっているかどうかです。
    ///
    /// `false` にすると、接続がすべて切れ、``GlassesInterruption/glassesNotFound`` になります。1Sと同じく、画面の見せ方は2Dに戻ります。`true` に戻すと、自動の接続し直しで、またつながります。
    public var isPluggedIn: Bool {
        get { read(\.isPluggedIn) { control.isReachable } }
        set {
            write(\.isPluggedIn) {
                for service in [control, video, motion] { service.isReachable = newValue }
            }
            if !newValue { write(\.settings) { settings.unplug() } }
        }
    }

    /// 画面の明るさです。``GlassesControl/setBrightness(_:)`` で変わります。
    public var brightness: Int { read(\.settings) { Int(settings.brightness) } }

    /// レンズの調光の段階です。``GlassesControl/setDimming(_:)`` で変わります。
    public var dimming: GlassesDimming { read(\.settings) { settings.dimming } }

    /// 画面の見せ方です。``GlassesControl/setDisplayMode(_:)`` で変わります。
    ///
    /// 変えても、この機器につながっている画面の大きさは変わりません。
    public var displayMode: GlassesDisplayMode { read(\.settings) { settings.displayMode } }

    /// メガネからの知らせを起こします。つながっている ``GlassesControl`` に届きます。
    ///
    /// - Parameter event: ボタン、温度、画面の映像の有無のどれかです。``GlassesEvent/phase(_:)`` と、0より小さいセンサーの番号と、数でないか `Float` で表せない温度は、メガネが送ることはないため拒みます。
    public func send(_ event: GlassesEvent) throws(GlassesSimulatorError) {
        guard let message = event.message else { throw .unsupportedEvent(event) }
        send(message)
    }

    func press(_ button: GlassesButton, isPressed: Bool) {
        send(button.message(isPressed: isPressed))
    }

    private func send(_ message: EyeMessage) {
        queue.sync { control.send([message]) }
    }

    private func read<Member, Value>(_ property: KeyPath<GlassesSimulator, Member>, _ value: () -> Value) -> Value {
        registrar.access(self, keyPath: property)
        return queue.sync(execute: value)
    }

    private func write(_ property: KeyPath<GlassesSimulator, some Any>, _ change: () -> Void) {
        registrar.withMutation(of: self, keyPath: property) { queue.sync(execute: change) }
    }

    // MARK: - 接続してきた相手への応答

    /// 実機の代わりにつなぐ相手です。動かしていなければ `nil` です。
    func endpoint() throws(GlassesInterruption) -> EyeEndpoint? {
        let ports: [UInt16?]? = queue.sync { isRunning ? [video, control, motion].map { $0.isReachable ? $0.port : nil } : nil }
        guard let ports else { return nil }
        // ケーブルを抜いている間と、待ち受けが整うまでは、つながる相手がいません。
        guard let videoPort = ports[0], let controlPort = ports[1], let motionPort = ports[2] else { throw .glassesNotFound }
        return .simulator(videoPort: videoPort, controlPort: controlPort, motionPort: motionPort)
    }

    private func answer(_ message: EyeMessage, on connection: NWConnection) {
        let previous = settings
        guard let request = SimulatedRequest(message), let answer = settings.answer(to: request) else { return }
        connection.send(content: request.reply(answer), completion: .idempotent)
        guard settings != previous else { return }
        // 知らせた先で値を読めるよう、このキューの外から知らせます。
        DispatchQueue.main.async { [registrar] in registrar.withMutation(of: self, keyPath: \.settings) {} }
    }

    // MARK: - センサーと映像

    /// 前に呼ばれてから過ぎた分だけ頭を進め、センサーの値を送ります。撮る時刻になったら、映像のコマを描きます。
    private func advance() {
        var messages: [EyeMessage] = []
        for _ in 0..<clock.samples(until: DispatchTime.now().uptimeNanoseconds) {
            messages.append(head.turnTowardTarget().message)
            if head.timestamp >= nextFrameAt { drawFrame() }
        }
        motion.send(messages)
    }

    /// いまの頭の向きで、コマを描きます。前のコマを描き終えていなければ、1つ飛ばします。
    private func drawFrame() {
        nextFrameAt = head.timestamp + Self.frameInterval
        guard settings.isStreaming, !video.connections.isEmpty, !isDrawing else { return }
        isDrawing = true
        frameCount += 1
        let pose = HeadPose(orientation: simd_quatf(head.orientation))
        drawing.async { [self, scene, fixedImage, frameCount, capturedAt = head.timestamp] in
            // カメラの用意が終わるまでは、描きません。
            let picture = camera.flatMap { camera in
                failures.attempt { try fixedImage.map { try camera.frame(fitting: $0) } ?? camera.frame(of: scene, for: pose) }
            }
            let frame = picture.map {
                EyeFrame(pixelBuffer: $0, receivedAt: Date(), capturedAt: capturedAt, sequence: frameCount)
            }
            queue.async { [self] in
                isDrawing = false
                if let frame { deliver(frame) }
            }
        }
    }

    /// 画像を受け取れるようにしてから、撮影した時刻を知らせます。
    private func deliver(_ frame: EyeFrame) {
        frames.append(frame)
        if frames.count > Self.keptFrames { frames.removeFirst() }
        video.send([EyeVideoPacket.message(capturedAt: frame.capturedAt)])
    }

    /// 映像のメッセージで知らせた時刻のコマです。
    func frame(capturedAt: UInt64) -> EyeFrame? {
        queue.sync { frames.first { $0.capturedAt == capturedAt } }
    }
}
