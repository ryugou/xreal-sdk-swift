# 使う人に見えている様子を録画する

カメラの映像に、メガネに出している3Dの物体と板を重ねて、動画に残します。

## 概要

| 項目 | 内容 |
| --- | --- |
| 目的 | 重ねて録画する手順と、重なるもの、3Dの物体を描くときの決まりを示します。 |
| 読む人 | メガネに出した表示が、使う人にどう見えているかを動画で残すアプリの開発者です。 |
| 範囲 | ``GlassesSpaceView`` に出しているものを、カメラの映像に重ねる方法です。動画のファイルの扱いは <doc:RecordingVideo> に、メガネの画面に出す方法は <doc:DrawingInSpace> と <doc:ShowingPanels> に記載します。 |
| 関連文書 | ``FirstPersonComposer``、``GlassesSpaceView``、``EyeRecorder``、<doc:AligningWithCamera> |

カメラの映像には、メガネの画面は写りません。``FirstPersonComposer`` は、``GlassesSpaceView`` に出しているものをカメラの視点でも描き、映像に写った景色の同じ場所に重ねます。カメラのレンズのゆがみと、映像が届くまでに頭が動いた分にも合わせます。

## 重ねて録画する

1. 1SにEyeを取り付け、``GlassesControl/calibration()`` で読み取った校正値を ``GlassesSpaceView`` に渡します。カメラの位置と視野（``GlassesCalibration/camera``）を使います。
2. ``FirstPersonComposer`` を1つ作り、``GlassesSpaceView/captured(by:)`` で部品に付けます。
3. ``EyeRecorder`` の `compose` に、``FirstPersonComposer/compose(_:_:)`` を渡します。

次の例の `composer` は、作った ``FirstPersonComposer`` です。`glasses` と `drawer` は、<doc:DrawingInSpace> の例で作るものです。

```swift
GlassesSpaceView(
    tracker: glasses.tracker, calibration: glasses.calibration, displayMode: glasses.displayMode,
    draw: drawer.draw
)
.captured(by: composer)
```

```swift
let recorder = try EyeRecorder(client, to: url, compose: composer.compose)
```

録画の終え方と、写真アプリに保存する方法は <doc:RecordingVideo> に記載します。

## 重なるもの

| 対象 | 重なり方 |
| --- | --- |
| 3Dの物体 | 置いた場所に重なります。カメラの場所から見た形に描き直します。 |
| 空間に固定した板 | 置いた場所に重なります。 |
| 頭に固定した板 | 頭を動かしても、映像の同じところに留まります。 |
| ``GlassesPointer`` の印 | 指している場所に重なります。 |
| メガネの画面の外にあるもの | カメラにはメガネの画面より広い範囲が写るため、そこに置いた物体と板も重なります。 |
| 黒いところ | メガネでは透けて見えますが、動画では黒く写ります。景色を見せるところは、黒ではなく透明にします。 |
| 半透明のところ | 映像を奥の板とみなして重ねます。3Dの物体の濃さは、メガネで奥に何もないときとは少し違います。 |
| ``SwiftUICore/View/glassesScreen(isEnabled:content:)`` に直接置いたSwiftUIの表示 | 重なりません。板（<doc:ShowingPanels>）に出します。 |

前後の順は、メガネの画面と同じです。メガネを通して見た景色の暗さと、表示の明るさは再現しません。

``GlassesSpaceView`` を画面に出していない間は、カメラの映像だけが写ります。

## 3Dの物体を描くときの決まり

<doc:DrawingInSpace> の決まりに、次のことが加わります。同じページの `SceneDrawer` と `RealityDrawer` は、そのまま使えます。

| 項目 | 内容 |
| --- | --- |
| 描く枚数 | 映像のコマが届くたびに、カメラの視点の描く先が ``GlassesSpaceFrame/targets`` の最後に1つ加わります。枚数を決めつけずに、すべて描きます。 |
| 背景 | 透明な黒で塗りつぶします。不透明な色で塗りつぶすと、カメラの映像が隠れます。 |
| アルファ | 物体を描いたところに書き込みます。書き込まないと、メガネには出ても、動画には写りません。 |
| 頭に付いてくる物体 | 頭を動かしている間、動画の中でずれます。頭に固定した板（<doc:ShowingPanels>）に出します。 |
| 描く量 | カメラの視点の1枚は、1Sでは約1420×800画素です。重ねている間は、1秒に約30枚増えます。画面の更新に間に合っているかどうかは、``GlassesSpaceView/onMetrics(_:)`` で確かめます。 |

録画を始めてすぐの1枚は、物体を描き終えるまで最長で0.2秒待ちます。間に合わなければ、物体は次のコマから写ります。

## 仮想の映像だけを録画する

黒い画像に重ねると、カメラの映像が入らない動画になります。

```swift
let recorder = try EyeRecorder(client, to: url) { image, frame in
    try composer.compose(CIImage.black.cropped(to: image.extent), frame)
}
```

## 録画のほかに使う

``FirstPersonComposer/compose(_:_:)`` は、受け取ったコマに重ねた `CIImage` を返します。画面に出すときや、写真にするときにも使えます。`frame` は、``EyeStreamEvent/frame(_:)`` で届くコマです。

```swift
let image = try composer.compose(CIImage(cvPixelBuffer: frame.pixelBuffer), frame)
```

GPUが描き終わるまで待つため、メインスレッドでは呼ばないでください。

## 重ねられないとき

``FirstPersonComposer/compose(_:_:)`` が、理由を ``FirstPersonComposerError`` で投げます。録画の途中で投げると、録画はそこで終わり、動画は残りません。理由は ``EyeRecorder/finish()`` から受け取ります。

```swift
do {
    try await recorder.finish()
} catch EyeRecordingError.writingFailed(let reason) where reason as? FirstPersonComposerError == .cameraMissing {
    message = "メガネにEyeを取り付けてから、もう一度録画してください"
}
```

## 制約

- 1つの ``FirstPersonComposer`` は、1つの ``GlassesSpaceView`` に付けます。
- 場所のずれには、<doc:AligningWithCamera> に記載した原因が当てはまります。レンズのゆがみには合わせるため、そのずれはありません。
- 同じネットワークのPCなどへ配信する機能はありません。
