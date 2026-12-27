# 正面にあるものを選ぶ

メガネに映した部品や物体を、頭の正面で見続けて選びます。

## 概要

| 項目 | 内容 |
| --- | --- |
| 目的 | 手を使わずに、映したものを選ぶ手順を示します。 |
| 読む人 | メガネに操作できる部品を映すアプリの開発者です。 |
| 範囲 | 選ぶ処理です。頭の向きの求め方と、メガネの設定は扱いません。 |
| 関連文書 | <doc:TrackingHead>、``GazeSelector``、``HeadPose`` |

1Sには目の動きを測るセンサーがないため、頭の正面を視線の代わりに使います。Unity版の視線の入力も同じ考え方です。

選ぶ処理は、次の3つに分かれます。

1. ``HeadPose/direction`` で、頭の正面の方向を読み取ります。
2. その方向にあるものを、RealityKitなどの描画の仕組みで調べます。
3. 調べた結果を、描くたびに ``GazeSelector`` に渡します。見続けた時間が達すると、選ばれたものが返ります。

## 並べた板から選ぶ

次の例では、正面に3枚の板を並べます。見ている板は、選ばれるまで少しずつ明るくなります。中央の赤い点は、頭の正面を示す印です。

```swift
import Combine
import RealityKit
import SwiftUI
import XrealEye

struct GazeMenu: UIViewRepresentable {
    let tracker: HeadTracker
    let onSelect: (String) -> Void

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        view.environment.background = .color(.black)

        let camera = PerspectiveCamera()
        camera.camera.fieldOfViewInDegrees = 25
        let mark = ModelEntity(mesh: .generateSphere(radius: 0.005), materials: [UnlitMaterial(color: .red)])
        mark.position = [0, 0, -1.5]
        camera.addChild(mark)
        let scene = AnchorEntity(world: .zero)
        scene.addChild(camera)
        let panels = ["前へ", "再生", "次へ"].enumerated().map { index, name in
            let panel = ModelEntity(mesh: .generatePlane(width: 0.35, height: 0.25))
            panel.name = name
            panel.position = [Float(index - 1) * 0.4, 0, -2]
            panel.generateCollisionShapes(recursive: false)
            scene.addChild(panel)
            return panel
        }
        view.scene.addAnchor(scene)

        var gaze = GazeSelector<String>()
        context.coordinator.updates = view.scene.subscribe(to: SceneEvents.Update.self) { [tracker, onSelect, weak view] event in
            let pose = tracker.pose(predicting: 0.03)
            if let pose { camera.orientation = pose.orientation }
            let seen = pose.flatMap { view?.scene.raycast(origin: .zero, direction: $0.direction, query: .nearest).first }
            do {
                if let selected = try gaze.update(seen?.entity.name, elapsed: event.deltaTime) { onSelect(selected) }
            } catch {
                print("見続けた時間を数えられません：\(error)")
            }
            for panel in panels {
                let brightness = panel.name == gaze.target ? 0.3 + 0.7 * gaze.progress : 0.3
                panel.model?.materials = [UnlitMaterial(color: UIColor(white: brightness, alpha: 1))]
            }
        }
        return view
    }

    func updateUIView(_ view: ARView, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var updates: (any Cancellable)?
    }
}
```

当たる範囲は、`generateCollisionShapes(recursive:)` で決まります。頭は止めているつもりでも少し揺れるため、選ぶものは大きめにし、間を空けてください。

## 時間を調整する

``GazeSelector/init(dwell:tolerance:)`` で、時間を変えられます。0以上の有限の数でなければ、``GazeSelectorError`` を投げます。``GazeSelector/update(_:elapsed:)`` に渡す時間も同じです。

```swift
var gaze = try GazeSelector<String>(dwell: 0.7)
```

| 値 | 既定 | 変えるとどうなるか |
| --- | --- | --- |
| `dwell` | 1秒 | 短くすると速く選べますが、眺めただけで選ばれやすくなります。 |
| `tolerance` | 0.2秒 | 長くすると揺れに強くなりますが、別のものに移るのが遅れます。 |

描画が止まっていた時間は、1回につき0.1秒までしか数えません。アプリに戻った直後に、意図せず選ばれることはありません。

選ばれた後は、いったん外れるまで、同じものをもう一度選ぶことはありません。

## ほかの操作と組み合わせる

見続ける代わりに、iPhoneの画面に触れたときなどに選ぶこともできます。そのときに見ているものを ``GazeSelector/target`` で読み取ります。

メガネに出した板（<doc:ShowingPanels>）のボタンを選ぶときは、``GlassesPointer`` に頭の向きを渡します（<doc:PointingWithPhone>）。
