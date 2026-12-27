# 3Dの物体を立体で見せる

左右の目に別々の画像を描き、3Dの物体を、現実の空間に置いてあるように見せます。

## 概要

| 項目 | 内容 |
| --- | --- |
| 目的 | 左右の目の画像を描く手順、メガネの画面を3Dに切り替える手順、描く量の決め方を示します。 |
| 読む人 | 3Dの物体をメガネに見せるアプリの開発者です。 |
| 範囲 | ``GlassesSpaceView`` で3Dの物体を描く方法です。動画や文字を出す方法は <doc:ShowingPanels> に、物体を選ばせる方法は <doc:PointingWithPhone> に、カメラの映像から物体の場所を決める方法は <doc:AligningWithCamera> に記載します。 |
| 関連文書 | ``GlassesSpaceView``、<doc:ShowingPanels>、<doc:ShowingOnGlasses>、<doc:TrackingHead>、<doc:ControllingGlasses> |

``GlassesSpaceView`` は、メガネの画面が更新されるたびに、左右の目の視点、描く先のテクスチャ、画面に出る時刻の頭の姿勢を渡して、アプリの描く処理を呼びます。描き終えた画像は、部品が左右に並べ、描いた後に頭が動いた分を補正して画面に出します。

3Dを描く仕組みは含みません。SceneKit、RealityKit、Metalなどから選んで、アプリで描きます。

## メガネを設定する

利用者に、メガネのメニューで次の設定を案内してください。設定の状態を、アプリから確かめる方法は見つかっていません。

| 設定 | 値 | 理由 |
| --- | --- | --- |
| 表示の動き | 「Follow」 | ほかの設定では、頭の動きを二重に打ち消します（<doc:TrackingHead>）。 |
| 「Stabilizer」 | 切る | 同じです。 |
| 「Screen Size」と「Screen Distance」 | 初期値 | 変えると、描いたものの大きさと位置がずれます（<doc:AligningWithCamera>）。 |

## 描く処理を作る

### SceneKit

次の例は、受け取った視点に仮想のカメラを合わせ、左右の目の画像を続けて描きます。

```swift
import Metal
import SceneKit
import XrealEye

/// SceneKitの物体を、目ごとに描きます。
@MainActor
final class SceneDrawer {
    private let eye = SCNNode()
    private let renderer = SCNRenderer(device: nil, options: nil)

    init(_ object: SCNNode) {
        eye.camera = SCNCamera()
        let scene = SCNScene()
        scene.background.contents = UIColor.clear
        scene.rootNode.addChildNode(eye)
        scene.rootNode.addChildNode(object)
        renderer.scene = scene
        renderer.pointOfView = eye
        renderer.autoenablesDefaultLighting = true
    }

    func draw(_ frame: GlassesSpaceFrame) async {
        guard let commands = renderer.commandQueue?.makeCommandBuffer() else { return }
        for target in frame.targets {
            guard let projection = target.viewpoint.projection(near: 0.1, far: 100) else { continue }
            eye.simdTransform = target.viewpoint.transform(for: frame.pose)
            eye.camera?.projectionTransform = SCNMatrix4(projection)
            // 変えた視点を反映します。呼ばないと、前に描いたときの視点で描かれます。
            SCNTransaction.flush()
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = target.texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            pass.colorAttachments[0].storeAction = .store
            let area = CGRect(x: 0, y: 0, width: target.texture.width, height: target.texture.height)
            renderer.render(atTime: frame.displayTime, viewport: area, commandBuffer: commands, passDescriptor: pass)
        }
        // GPUが描き終わるのを待ちます。
        await withCheckedContinuation { continuation in
            commands.addCompletedHandler { _ in continuation.resume() }
            commands.commit()
        }
    }
}
```

### RealityKit

iOS 18以降では、RealityKitの `RealityRenderer` でも描けます。1回に描けるのは、1つの視点だけです。奥行きの向きが逆なので、`near` と `far` を入れ替えて投影行列を求めます。

```swift
import Metal
import RealityKit
import UIKit
import XrealEye

/// RealityKitの物体を、目ごとに描きます。
@available(iOS 18, *)
@MainActor
final class RealityDrawer {
    private let eye = Entity()
    private let renderer: RealityRenderer
    private var lastTime: TimeInterval?

    init(_ object: Entity) throws {
        renderer = try RealityRenderer()
        renderer.entities.append(contentsOf: [eye, object])
        renderer.activeCamera = eye
        renderer.cameraSettings.colorBackground = .color(CGColor(gray: 0, alpha: 0))
        renderer.cameraSettings.antialiasing = .multisample4X
    }

    func draw(_ frame: GlassesSpaceFrame) async {
        // 物体の動きは、左右の目で1回だけ進めます。画面をつないだ直後は、時刻が少し戻ることがあります。
        var elapsed = max(frame.displayTime - (lastTime ?? frame.displayTime), 0)
        lastTime = frame.displayTime
        for target in frame.targets {
            guard let projection = target.viewpoint.projection(near: 100, far: 0.1) else { continue }
            eye.transform.matrix = target.viewpoint.transform(for: frame.pose)
            eye.components.set(ProjectiveTransformCameraComponent(projectionMatrix: projection))
            await render(to: target.texture, after: elapsed)
            elapsed = 0
        }
    }

    /// 1枚を描き、GPUが描き終わるのを待ちます。
    private func render(to texture: any MTLTexture, after elapsed: TimeInterval) async {
        await withCheckedContinuation { continuation in
            do {
                let output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: texture))
                try renderer.updateAndRender(
                    deltaTime: elapsed, cameraOutput: output, onComplete: { _ in continuation.resume() })
            } catch {
                assertionFailure("描けません：\(error)")
                continuation.resume()
            }
        }
    }
}
```

### 描く処理の決まり

| 項目 | 内容 |
| --- | --- |
| 呼ばれるとき | 画面が更新されるたびに、メインスレッドで呼ばれます。前の処理が終わっていない間は、呼ばれません。 |
| 描く枚数 | ``GlassesSpaceFrame/targets`` をすべて描きます。枚数は、メガネの見せ方と、カメラの映像に重ねているかどうか（<doc:RecordingFirstPersonView>）で変わります。 |
| 終わるとき | GPUが描き終わるのを待ってから戻ります。待たずに戻ると、描きかけの画像がメガネに出ます。 |
| 間に合わないとき | 前の画像を、いまの頭の向きに合わせて出し直します。遅れて描き終えた画像は、次の更新で出します。 |
| 塗りつぶし | テクスチャには前の画像が残っていることがあるため、全体を透明な黒で塗りつぶしてから描きます。何も描いていないところは、メガネでは透けて見えます。物体の奥に置いた板（<doc:ShowingPanels>）も、透明なところから見えます。 |
| 物体の動き | ``GlassesSpaceFrame/displayTime`` から求めます。左右の目で同じ時刻を使います。 |
| 場所 | 正面を基準にした座標です。右がX、上がY、手前がZで、単位はmです。 |

iPhoneの画面のための重い処理をメインスレッドで動かすと、メガネの描画も遅れます。

### 頭の動きの補正

部品は、画面に出す直前に頭の向きを求め直し、描いたときから変わった分だけ画像をずらします。この補正は、いつも働きます。描く処理では、次のことに気を付けてください。

| 項目 | 内容 |
| --- | --- |
| 描く時間 | 画面の更新の間隔に収めます。60 Hzでは約16 msです。超えると、間に合わない更新が増え、補正しきれないずれが大きくなります。 |
| 写る範囲 | 渡される視点では、画面より上下左右に1.5度ずつ広い範囲が写ります。描いた後にそれより大きく向きが変わると、画面の端が黒くなります。 |
| 頭に付いてくる表示 | 一緒に描くと、補正した分だけ揺れて見えます。頭に固定した板（<doc:ShowingPanels>）に出します。 |
| 細かい文字 | 描いた画像をずらして出すため、わずかにぼけます。板（<doc:ShowingPanels>）に出すと、はっきり見えます。 |

## メガネに出す

描く処理を ``GlassesSpaceView`` に渡し、``SwiftUICore/View/glassesScreen(isEnabled:content:)`` の中に置きます。次の例では、つながったメガネの校正値を読み取り、画面を3Dに切り替えます。

```swift
import Observation
import SceneKit
import SwiftUI
import XrealEye

/// メガネとつなぎ、画面を3Dに切り替えます。
@MainActor @Observable
final class StereoGlasses {
    private(set) var calibration = GlassesCalibration.typical
    private(set) var displayMode = GlassesDisplayMode.mono
    /// メガネに求めたことができなかった理由です。
    private(set) var failure: String?
    let tracker = HeadTracker(mode: .threeDoF) { _ in }
    private var stopping: Task<Void, Never>?
    @ObservationIgnored private lazy var control = GlassesControl { [weak self] event in
        guard let self else { return }
        DispatchQueue.main.async { self.received(event) }
    }

    func start() {
        Task {
            await stopping?.value
            tracker.start()
            control.start()
        }
    }

    /// 画面を2Dに戻してから止めます。
    func stop() {
        tracker.stop()
        stopping = Task {
            await attempt { try await control.setDisplayMode(.mono) }
            control.stop()
        }
    }

    private func received(_ event: GlassesEvent) {
        switch event {
        case .phase(.connected):
            Task {
                failure = nil
                // 読み取れなければ、代表の値のまま続けます。
                await attempt { calibration = try await control.calibration() }
                await attempt { try await control.setDisplayMode(.stereo) }
                await readDisplayMode()
            }
        case .displaySignal(isPresent: true):
            // メガネが2Dに戻っていることがあるため、画面が届き始めるたびに確かめます。
            Task { await readDisplayMode() }
        default:
            break
        }
    }

    private func readDisplayMode() async {
        do {
            displayMode = try await control.displayMode()
        } catch {
            // 分からない間は、2Dとみなします。
            displayMode = .mono
            failure = "\(error)"
        }
    }

    private func attempt(_ work: @MainActor () async throws -> Void) async {
        do { try await work() } catch { failure = "\(error)" }
    }
}

struct SpaceDemo: View {
    @State private var glasses = StereoGlasses()
    @State private var drawer = SceneDrawer(Self.box())
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack {
            Button("正面にする") { glasses.tracker.recenter() }
            if let failure = glasses.failure { Text("メガネに求めたことができませんでした：\(failure)") }
        }
        .glassesScreen {
            GlassesSpaceView(
                tracker: glasses.tracker, calibration: glasses.calibration, displayMode: glasses.displayMode,
                draw: drawer.draw)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { glasses.start() }
            if phase == .background { glasses.stop() }
        }
    }

    /// 正面の2 m先で回る、30 cmの箱です。
    private static func box() -> SCNNode {
        let box = SCNNode(geometry: SCNBox(width: 0.3, height: 0.3, length: 0.3, chamferRadius: 0.02))
        box.simdPosition = [0, 0, -2]
        box.runAction(.repeatForever(.rotateBy(x: 0, y: .pi, z: 0, duration: 4)))
        return box
    }
}
```

`displayMode` には、メガネのいまの見せ方を渡します。違うものを渡すと、左右の画像が並んだまま両目に見えたり、1枚の画像が左右の目に分かれて見えたりします。

| 見せ方 | 描く画像 | 見え方 |
| --- | --- | --- |
| ``GlassesDisplayMode/stereo`` | 左目と右目の2枚。1Sの画面では、1枚が約2070×1230です。 | 物体が、置いた距離にあるように見えます。 |
| ``GlassesDisplayMode/mono`` | 両目の真ん中から見た1枚 | 現実の方角には留まりますが、距離は画面までの約4 mに見えます。 |

3Dに切り替えるときと、2Dに戻るときの注意は、<doc:ControllingGlasses> に記載します。

## 描く量を決める

``GlassesSpaceView/onMetrics(_:)`` を付けると、描くのにかかった時間や、画面の更新に間に合わなかった回数が、約1秒ごとに届きます。物体の数や細かさは、実機で値を見ながら決めます。

次の例では、値を視界の下に出します。`glasses` と `drawer` は、前の例で作るものです。`gauge` は、画面を出す前に `try Gauge()` で作ります。

```swift
/// 板に映す、計測した値です。
@MainActor @Observable
final class Reading {
    var text = "計測中"
}

/// 計測した値を、板に映します。
@MainActor
final class Gauge {
    let board: GlassesPanel
    private let reading = Reading()

    init() throws {
        board = try GlassesPanel(position: [0, -0.3, -2], width: 1) { [reading] in
            Text(reading.text).font(.system(size: 36)).monospacedDigit()
        }
        board.isFixedToHead = true
    }

    func show(_ metrics: GlassesSpaceMetrics) {
        reading.text = """
            描いた画像：\(metrics.frameCount)枚
            描く時間：平均\(Int(metrics.averageDrawingTime * 1000)) ms、最長\(Int(metrics.longestDrawingTime * 1000)) ms
            間に合わない更新：\(metrics.refreshCount)回のうち\(metrics.missedRefreshCount)回
            """
    }
}
```

```swift
GlassesSpaceView(
    tracker: glasses.tracker, calibration: glasses.calibration, displayMode: glasses.displayMode,
    panels: [gauge.board], draw: drawer.draw
)
.onMetrics(gauge.show)
```

| 値 | 読み方 |
| --- | --- |
| ``GlassesSpaceMetrics/frameCount`` | 画面が更新された回数（``GlassesSpaceMetrics/refreshCount``）より少ないと、動く物体がなめらかに見えません。 |
| ``GlassesSpaceMetrics/averageDrawingTime`` | 画面の更新の間隔より長ければ、描く量を減らします。メインスレッドの空きを待つ時間も入るため、ほかの重い処理をメインスレッドから外すと、短くなることがあります。 |
| ``GlassesSpaceMetrics/longestDrawingTime`` | 平均より大幅に長ければ、ときどき動きが止まって見えます。 |
| ``GlassesSpaceMetrics/missedRefreshCount`` | 頭の動きの補正も間に合わなかった回数です。多いと、頭を動かしたときに、物体も板も揺れて見えます。GPUの使いすぎで増えるため、描く量を減らします。 |
| ``GlassesSpaceMetrics/averagePredictionTime`` | 頭の動きを見込みで補っている長さです。長いほど、急に動かしたときのずれが大きくなります。 |

## シミュレータで試す

<doc:ShowingOnGlasses> の手順で外部の画面をつなぐと、左右に並んだ画像を確かめられます。3840×1080は選べないため、1920×1080の画面に、横を半分に縮めて出ます。模擬のメガネ（<doc:SimulatingGlasses>）を一緒に動かすと、3Dへの切り替えと、頭の向きを変えたときの見え方も試せます。

計測した値は、実機の目安になりません。シミュレータでは、画面の更新の知らせが一部しか届かないため、軽い描画でも、約3割が間に合わない更新になります。

## 制約

- 頭の位置は追いません。頭を動かして物体を横や後ろから見ることはできません。
- 補正してから目に届くまでの頭の動きは、見込みで補います。急に動かしたときや止めたときは、見込みとの差だけずれて見えます。
- 1Sが3Dのときに、iPhoneが3840×1080で出力するかどうかは、実機で確かめていません。
