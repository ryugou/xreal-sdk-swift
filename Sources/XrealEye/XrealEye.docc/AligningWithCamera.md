# 景色に位置を合わせて重ねる

カメラの映像とメガネの画面に、印や3Dの物体を、現実の場所に合わせて重ねます。

## 概要

| 項目 | 内容 |
| --- | --- |
| 目的 | 重ねる位置の求め方と、ずれを小さくする方法を示します。 |
| 読む人 | 現実のものに表示を合わせるアプリの開発者です。 |
| 範囲 | 位置の計算と描き方です。頭が動いた距離は扱いません。登録した画像を見つけて重ねる方法は <doc:TrackingImages> に、メガネの画面に出す方法は <doc:ShowingOnGlasses> と <doc:DrawingInSpace> に記載します。 |
| 関連文書 | ``GlassesCalibration``、``GlassesViewpoint``、<doc:TrackingHead>、<doc:RecordingVideo>、<doc:ControllingGlasses> |

カメラと左右の目は、位置も向きも視野も違います。1Sには、その値をメガネごとに工場で測ったもの（校正値）が入っています。``GlassesControl/calibration()`` で読み取ると、カメラと目の ``GlassesViewpoint`` が得られ、次のことができます。

| できること | 使うもの |
| --- | --- |
| 場所が、映像や画面のどこに写るかを求めます。 | ``GlassesViewpoint/point(of:for:)`` |
| 映像に写っているものの場所を求めます。 | ``GlassesViewpoint/place(at:distance:for:)`` |
| 3Dの物体を、その場所にあるように描きます。 | ``GlassesViewpoint/transform(for:)``、``GlassesViewpoint/projection(near:far:)`` |

何に重ねるかによって、使う視点と、頭の姿勢の時刻が違います。映像は撮影から遅れて届くため、いまの姿勢で重ねると、頭を動かしたときにずれます。

| 重ねる先 | 視点 | 頭の姿勢 |
| --- | --- | --- |
| カメラの映像 | ``GlassesCalibration/camera`` | 撮影したとき。``HeadTracker/pose(for:)`` で求めます。 |
| メガネの画面（両目に同じ画像） | ``GlassesCalibration/centerEye`` | 目に届くとき。``HeadTracker/pose(predicting:)`` で求めます。 |
| メガネの画面（左右の目に別の画像） | ``GlassesCalibration/leftEye``、``GlassesCalibration/rightEye`` | 同じく、目に届くとき |

## 準備する

1. ``HeadTracker`` を ``HeadTrackingMode/threeDoF`` で始めます（<doc:TrackingHead>）。ほかの追い方では、描いたものが現実の場所に留まりません。
2. ``GlassesControl`` をつなぎ、校正値を読み取ります（<doc:ControllingGlasses>）。約220 KBあり、届くまで最長で10秒待ちます。その間は、映像の開始や停止の応答が遅れるおそれがあります。映像の受信を始める前に読み取ってください。
3. メガネの画面に重ねるときは、<doc:TrackingHead> の設定に加え、メガネのメニューの「Screen Size」と「Screen Distance」を[初期値](https://tutorials.xreal.com/docs/glasses/one-series/osd/dispaly-adjust/)（1Sは154インチと4 m）にします。アプリの表示は、メガネの画面いっぱいに、縦横の比を16:9にして出します。

Eyeを取り付けていないと、``GlassesCalibration/camera`` は `nil` です。知らない形の校正値は読めず、``GlassesControlError/calibrationUnreadable(field:)`` を投げます。読めなかった欄（<doc:Protocol#校正値>）の名前が付きます。

メガネをつながずに試すときは、模擬のメガネ（<doc:SimulatingGlasses>）か、代表の値 ``GlassesCalibration/typical`` を使えます。

## 録画に3Dの物体を重ねる

``GlassesSpaceView`` に出しているものは、``FirstPersonComposer`` で重ねます（<doc:RecordingFirstPersonView>）。

メガネに出していないものは、利用側で描いて重ねます。次の例では、SceneKitの物体を、現実の場所に置いてあるように録画に重ねます。録画の処理には、映像の画像と一緒に、そのコマが渡されます。

```swift
import CoreImage
import SceneKit
import XrealEye

/// 現実の場所に置いた物体を、カメラの映像に重ねます。
final class ObjectOverlay: @unchecked Sendable {
    private let camera: GlassesViewpoint
    private let tracker: HeadTracker
    private let viewer = SCNNode()
    private let renderer = SCNRenderer(device: nil, options: nil)

    init(_ object: SCNNode, camera: GlassesViewpoint, tracker: HeadTracker) {
        self.camera = camera
        self.tracker = tracker
        viewer.camera = SCNCamera()
        if let projection = camera.projection(near: 0.1, far: 100) {
            viewer.camera?.projectionTransform = SCNMatrix4(projection)
        }
        let scene = SCNScene()
        scene.background.contents = UIColor.clear
        scene.rootNode.addChildNode(viewer)
        scene.rootNode.addChildNode(object)
        renderer.scene = scene
        renderer.pointOfView = viewer
        renderer.autoenablesDefaultLighting = true
    }

    /// 録画のためのキューから、コマごとに順に呼びます。
    func draw(over image: CIImage, _ frame: EyeFrame) -> CIImage {
        guard let pose = tracker.pose(for: frame) else { return image }
        viewer.simdTransform = camera.transform(for: pose)
        let picture = renderer.snapshot(atTime: 0, with: image.extent.size, antialiasingMode: .multisampling4X)
        return CIImage(image: picture)?.composited(over: image) ?? image
    }
}
```

物体の場所は、正面を基準にした座標で決めます。`camera` には、``GlassesCalibration/camera`` を渡します。

```swift
let ball = SCNNode(geometry: SCNSphere(radius: 0.1))
ball.simdPosition = [0.5, 0, -2] // 2 m先で、右へ50 cmの場所です。
let overlay = ObjectOverlay(ball, camera: camera, tracker: tracker)
let recorder = try EyeRecorder(client, to: url) { image, frame in
    overlay.draw(over: image, frame)
}
```

録画の始め方と終え方は <doc:RecordingVideo> に記載します。

## 見つけたものにメガネの画面で印を付ける

次の例では、幅が10 cmのQRコードをカメラの映像から探し、メガネの画面で丸く囲みます。頭を動かしても、印はコードの上に留まります。

カメラ1台の映像だけでは、距離は分かりません。例では、コードの実際の幅と、1 m先にあるとしたときの幅の比から求めています。

```swift
import Observation
import simd
import SwiftUI
import Vision
import XrealEye

/// カメラの映像からQRコードを探し、その場所を求めます。
@MainActor @Observable
final class CodeFinder {
    private(set) var place: SIMD3<Float>?
    /// 映像を調べられなかった理由です。
    private(set) var failure: String?
    @ObservationIgnored private var isSearching = false

    /// コマが届くたびに呼びます。前のコマを調べている間は、何もしません。
    func search(_ frame: EyeFrame, camera: GlassesViewpoint, tracker: HeadTracker) {
        guard !isSearching, let pose = tracker.pose(for: frame) else { return }
        isSearching = true
        Task {
            defer { isSearching = false }
            do {
                // 画面の処理を止めないよう、別の場所で調べます。
                let found = try await Task.detached { try Self.findCode(in: frame, camera: camera, pose: pose) }.value
                if let found { place = found }
                failure = nil
            } catch {
                failure = "\(error)"
            }
        }
    }

    private nonisolated static func findCode(
        in frame: EyeFrame, camera: GlassesViewpoint, pose: HeadPose
    ) throws -> SIMD3<Float>? {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try VNImageRequestHandler(cvPixelBuffer: frame.pixelBuffer).perform([request])
        guard let code = request.results?.first,
              let left = camera.place(at: code.topLeft, distance: 1, for: pose),
              let right = camera.place(at: code.topRight, distance: 1, for: pose) else { return nil }
        let center = CGPoint(x: code.boundingBox.midX, y: code.boundingBox.midY)
        return camera.place(at: center, distance: 0.1 / simd_distance(left, right), for: pose)
    }
}

/// メガネの画面いっぱいに出す表示です。
struct CodeMarker: View {
    let finder: CodeFinder
    let eyes: GlassesViewpoint
    let tracker: HeadTracker

    var body: some View {
        GeometryReader { screen in
            // 画面を描き直すたびに、頭の姿勢を読んで位置を求めます。
            TimelineView(.animation) { _ in
                if let place = finder.place, let pose = tracker.pose(predicting: 0.03),
                   let point = eyes.point(of: place, for: pose) {
                    // SwiftUIの座標は、上下が逆です。
                    Circle()
                        .stroke(.green, lineWidth: 6)
                        .frame(width: 100, height: 100)
                        .position(x: point.x * screen.size.width, y: (1 - point.y) * screen.size.height)
                }
            }
        }
        .background(.black)
    }
}
```

`search` は、``EyeStreamEvent/frame(_:)`` が届くたびに、メインスレッドで呼びます。`camera` には ``GlassesCalibration/camera`` を、`eyes` には ``GlassesCalibration/centerEye`` を渡します。調べられなかった理由は `failure` に入るので、iPhoneの画面に出します。iOS 27.3のシミュレータでは、VisionがQRコードを探せないため、印は出ず、`failure` に理由が入ります。

カメラには、メガネの画面より広い範囲が写ります。印を付けられるのは、映像の中央の、縦も横も約4割の範囲にあるものです。

## ほかの描画の仕組みで使う

RealityKitでは、iOS 18以降の `ProjectiveTransformCameraComponent` に投影行列を渡します。奥行きの向きが逆なので、`near` と `far` を入れ替えて求めます。

```swift
guard let projection = viewpoint.projection(near: 100, far: 0.1) else { return }
viewer.components.set(ProjectiveTransformCameraComponent(projectionMatrix: projection))
viewer.transform.matrix = viewpoint.transform(for: pose)
```

RealityKitは、縦の視野と画像の縦横の比から、横の倍率を決め直します。1Sの目の視点をそのまま使うと、画面の左右の端で約8画素ずれます。``GlassesSpaceView`` が渡す視点では、ずれません。

左右の目に別の画像を見せるときは、``GlassesSpaceView`` を使います。目ごとの視点と、画面に出る時刻の頭の姿勢を受け取って描けます（<doc:DrawingInSpace>）。

## ずれの原因と大きさ

| 原因 | ずれの大きさ | 小さくする方法 |
| --- | --- | --- |
| 距離の見積もりが違う | 1 m先のものを2 m先とみなすと、片目につき約0.9度 | 実際の大きさなどから、距離を求めます。 |
| 両目に同じ画像を見せる | 画面は約4 m先にあるように見えます。1 m先のものに重ねると、片目につき約1.4度 | 左右の目に別の画像を見せます。 |
| 投影行列にはレンズのゆがみが入らない | 1280×720の映像の左右の端で約15画素、四隅で33〜45画素。中央ではずれません。 | 印だけを重ねるときは、``GlassesViewpoint/point(of:for:)`` で位置を求めます。``FirstPersonComposer`` は、ゆがみに合わせて重ねます。 |
| 頭が動いた距離は分からない | 頭が横に10 cm動くと、2 m先のもので約3度 | 動いた後に、場所を求め直します。 |
| 左右の向きが、時間とともにずれる | 使う時間が長いほど大きくなります。 | 場所を求め直します。 |

``HeadTracker/recenter(keepsHorizon:)`` を呼ぶと、座標の正面が変わり、それまでに求めた場所も一緒に動きます。呼んだ後は、場所を求め直してください。

実機で確かめていないことは、<doc:StatesAndLimits> と <doc:Protocol> に記載します。
