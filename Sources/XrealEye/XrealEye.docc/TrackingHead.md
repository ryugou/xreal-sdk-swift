# 頭の向きを追う

1Sのセンサーから頭の向きを求め、仮想の物体を現実の方角に留めて見せます。

## 概要

| 項目 | 内容 |
| --- | --- |
| 目的 | 頭の向きを描画に使う手順と、ずれの直し方を示します。 |
| 読む人 | メガネに仮想の物体を映すアプリの開発者です。 |
| 範囲 | 頭の向きの追跡です。頭の位置は求めません。メガネの画面に出す方法は、<doc:ShowingOnGlasses> と <doc:DrawingInSpace> に記載します。 |
| 関連文書 | ``HeadTracker``、<doc:SelectingByGaze>、<doc:GettingStarted>、<doc:StatesAndLimits>、<doc:Protocol> |

``HeadTracker`` は、1Sが送り続けるセンサーの値から頭の向きを求めます。値を受け取るだけで、メガネには何も求めません。XREAL Eyeを取り付けていない1Sでも使えます。

必要な権限は、映像を受け取るときと同じ、ローカルネットワークの利用だけです。設定の方法は <doc:GettingStarted> に記載します。iPhoneのセンサーは使いません。

## メガネを設定する

1Sの表示を、頭に付いて動く「Follow」にし、「Stabilizer」を切ります。Stabilizerは、1SのXボタンを2回押して開くメニューの「Spatial Screen」にあります（[公式の説明](https://tutorials.xreal.com/docs/glasses/one-series/osd/stabilizer/)）。

ほかの設定では、メガネも頭の動きに合わせて表示を動かすため、頭の動きを二重に打ち消してしまいます（[xreal-linuxの記録](https://github.com/kevindurb/xreal-linux/blob/241b0be3dc74900d0dc52ea06cf6b013c1a49087/docs/findings.md#full-sbs-stereo-and-the-follow-mode-stabilizer-verified-by-the-wearer)）。設定の状態をアプリから確かめる方法は見つかっていません。利用者に設定を案内してください。

## 向きを描画に使う

``HeadTracker`` を1つ作り、描くたびに ``HeadTracker/pose(predicting:)`` で向きを読み取って、カメラに設定します。次の例では、RealityKitで正面の2 m先に置いた箱が、頭を動かしても同じ方角に見えます。

```swift
import Combine
import RealityKit
import SwiftUI
import XrealEye

struct HeadTrackedView: UIViewRepresentable {
    let tracker: HeadTracker

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        view.environment.background = .color(.black)

        let camera = PerspectiveCamera()
        camera.camera.fieldOfViewInDegrees = 25
        let box = ModelEntity(mesh: .generateBox(size: 0.2), materials: [UnlitMaterial(color: .green)])
        box.position = [0, 0, -2]
        let scene = AnchorEntity(world: .zero)
        scene.addChild(camera)
        scene.addChild(box)
        view.scene.addAnchor(scene)

        context.coordinator.updates = view.scene.subscribe(to: SceneEvents.Update.self) { [tracker] _ in
            if let pose = tracker.pose(predicting: 0.03) { camera.orientation = pose.orientation }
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

メガネの画面では、黒い部分が透けて見えます。上下の視野の25度は、公式のSDKが[カメラの設定](https://docs.xreal.com/Camera/Camera)で勧める値です。目の位置と視野を、つないだメガネに合わせる方法は <doc:AligningWithCamera> に、左右の目に別の画像を描いて立体で見せる方法は <doc:DrawingInSpace> に記載します。

`predicting` には、向きを読み取ってから、描いた画像が目に届くまでの秒数を渡します。この時間は、アプリの描き方で変わります。頭を左右に振ったとき、箱が頭に引きずられて見えるなら増やし、頭と反対に行き過ぎるなら減らして合わせてください。

## 始める・止める

状態の知らせは内部のキューから届くため、画面に使う値はメインスレッドで更新します。

```swift
import Observation
import SwiftUI
import XrealEye

@MainActor @Observable
final class HeadTracking {
    private(set) var phase = HeadTrackingPhase.stopped

    @ObservationIgnored private(set) lazy var tracker = HeadTracker { [weak self] phase in
        guard let self else { return }
        DispatchQueue.main.async { self.phase = phase }
    }
}

struct HeadTrackingControls: View {
    let tracking: HeadTracking

    var body: some View {
        VStack {
            Text(status)
            Button("始める") { tracking.tracker.start() }
            Button("正面にする") { tracking.tracker.recenter() }
            Button("止める") { tracking.tracker.stop() }
        }
    }

    private var status: String {
        switch tracking.phase {
        case .stopped: "停止中"
        case .connecting: "接続しています"
        case .tracking: "追跡しています"
        case .interrupted(let reason): "途切れています：\(reason)"
        }
    }
}
```

追跡を始めたときに向いている方が、正面になります。アプリが背面に移るときは止めてください。

## 正面を合わせ直す

``HeadTracker/recenter(keepsHorizon:)`` を呼ぶと、いま向いている方が正面になります。

| 呼び方 | 合わせる向き | 使う場面 |
| --- | --- | --- |
| `recenter()` | 左右だけ。水平は保ちます。 | 座る向きを変えたとき、左右にずれたとき |
| `recenter(keepsHorizon: false)` | 左右、上下、傾き | 寝転んで見るとき |

上下の向きと傾きは、重力を基準に直し続けます。左右の向きには基準がないため、時間とともに少しずつずれます。頭がほぼ止まっている間に、センサーのずれを測って打ち消しますが、完全にはなくなりません。1秒に約2度より遅く回り続けたときは、その動きもずれとみなして打ち消すことがあります。利用者がいつでも合わせ直せるようにしてください。iPhoneで指して選ぶときは、iPhoneの正面も合わせ直します（<doc:PointingWithPhone>）。

## 追い方を切り替える

``HeadTracker/mode`` は、追跡中でも切り替えられます。描く処理は変えずに済みます。

| 追い方 | 描いたものの見え方 | Unity版での名前 |
| --- | --- | --- |
| ``HeadTrackingMode/threeDoF`` | 現実の方角に留まります。 | `MODE_3DOF` |
| ``HeadTrackingMode/stabilizedZeroDoF`` | ゆっくり頭に付いて動き、細かい揺れは見えにくくなります。 | `MODE_0DOF-STAB` |
| ``HeadTrackingMode/zeroDoF`` | 画面の同じ位置に留まります。 | `MODE_0DOF` |

頭の位置も追う `MODE_6DOF` に当たるものはありません。

## 途切れたとき

接続が4秒以内に整わないとき、値が2秒間届かないとき、接続が切れたときは、``HeadTrackingPhase/interrupted(_:)`` になり、理由 ``GlassesInterruption`` が付きます。止めるまで自動で接続し直し、間隔は映像のとき（<doc:StatesAndLimits>）と同じです。

途切れている間は、``HeadTracker/pose(predicting:)`` が `nil` を返します。つながると、途切れる前と同じ正面を基準に続けます。途切れている間に左右を向いた分は分からないため、その分だけずれます。

## 座標

右がX、上がY、手前がZです。単位は、向きを表す回転（クォータニオン）です。

| 頭の動き | 回転 |
| --- | --- |
| 左を向く | Yを軸に正の向き |
| 上を向く | Xを軸に正の向き |
| 左に傾ける | Zを軸に正の向き |

SceneKitとRealityKitのカメラは、同じ座標で `-Z` の方向を見るため、値を直さずに使えます。

## 制約

- 1Sに対して使う ``HeadTracker`` は、同時に1つだけにしてください。
- 値の通信が、Eyeの映像の受信と同時に使えるかどうかは、実機で確かめていません。
