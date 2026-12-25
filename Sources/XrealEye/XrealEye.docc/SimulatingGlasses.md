# メガネがなくても試す

模擬のメガネをアプリの中で動かし、XREAL 1SとEyeをつながずに、アプリの動きを確かめます。

## 概要

| 項目 | 内容 |
| --- | --- |
| 目的 | 模擬のメガネの動かし方と、実機と違うところを示します。 |
| 読む人 | 1SとEyeが手元にないときや、iOSシミュレータで開発する人です。 |
| 範囲 | ``GlassesSimulator`` の使い方です。メガネの画面の代わりになる外部の画面は <doc:ShowingOnGlasses> に記載します。 |
| 関連文書 | ``GlassesSimulator``、``GlassesSimulatorView``、``SimulatedPicture``、<doc:ShowingOnGlasses>、<doc:GettingStarted> |

``GlassesSimulator`` を動かすと、``EyeStreamClient``、``HeadTracker``、``GlassesControl`` が、1Sの代わりに模擬のメガネとつながります。ほかのコードは変えません。iOSシミュレータ、Mac、iPhoneで動くように作っています。iPhoneでの動作は、まだ確かめていません（<doc:StatesAndLimits>）。

## 動かす

アプリの起動のときに、``GlassesSimulator/start()`` を呼びます。次の例では、iOSシミュレータで動くときだけ、模擬のメガネを使います。

```swift
import SwiftUI
import XrealEye

@main
struct YourApp: App {
    init() {
        #if targetEnvironment(simulator)
        do {
            try GlassesSimulator.shared.start()
        } catch {
            // 開発中だけの処理なので、すぐに気付けるように止めます。
            fatalError("模擬のメガネを始められませんでした：\(error)")
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            VStack {
                EyeCameraView()
                #if targetEnvironment(simulator)
                GlassesSimulatorView()
                    .padding()
                #endif
            }
        }
    }
}
```

`EyeCameraView` は、<doc:GettingStarted> の例で作るビューです。「始める」を押すと、模擬の映像が出ます。

動かしている間は、1Sとつながりません。公開するアプリでは動かさないように、`#if` で囲んでください。

サンドボックスの中で動くmacOSのアプリでは、「App Sandbox」の「Incoming Connections (Server)」と「Outgoing Connections (Client)」を有効にします。

## 画面から動かす

``GlassesSimulatorView`` を画面に置くと、触れて動かせます。

| 操作 | 動き |
| --- | --- |
| 枠の中に触れる、ドラッグする | 頭が、その方を向きます。枠の中央が正面、左右の端が90度、上下の端が45度です。 |
| 「X」「+」「−」「Quick」に触れる | メガネのボタンを押します。触れている間は、押したままです。 |
| 右端の切り替えを押す | ケーブルを抜き差しします。 |

## コードから動かす

``GlassesSimulator/shared`` を使います。どのスレッドからでも使えます。

```swift
import simd
import XrealEye

func moveGlasses() throws {
    let glasses = GlassesSimulator.shared

    // 左へ30度向きます。人の頭のように、約0.3秒かけて回ります。
    try glasses.turnHead(to: simd_quatf(angle: .pi / 6, axis: [0, 1, 0]))

    // Xボタンを押して離します。
    try glasses.send(.button(.x, isPressed: true))
    try glasses.send(.button(.x, isPressed: false))

    // メガネの温度を知らせます。
    try glasses.send(.temperature(48, sensor: 0))

    // ケーブルを抜きます。
    glasses.isPluggedIn = false
}
```

頭の向きにならない値を渡すと ``GlassesSimulatorError/invalidOrientation(_:)`` を、メガネが送ることのない知らせを渡すと ``GlassesSimulatorError/unsupportedEvent(_:)`` を投げます。

アプリがメガネの設定を変えると、``GlassesSimulator/brightness``、``GlassesSimulator/dimming``、``GlassesSimulator/displayMode`` が変わります。SwiftUIの表示で読むと、変わるたびに描き直されます。

## 映像に写すものを決める

何も決めなければ、方角の目盛りが写ります。線は10度ごとで、橙色の線が正面、太い横の線が水平線です。

### 画像を現実に置く

``GlassesSimulator/pictures`` に入れた画像は、置いた場所にあるように写り、頭の向きに合わせて映像の中を動きます。画像の追跡（<doc:TrackingImages>）と、位置合わせ（<doc:AligningWithCamera>）を試せます。次の例では、幅が42 cmのポスターを、正面の1.2 m先に置きます。

```swift
func placePoster() throws {
    let poster = UIImage(resource: .poster).cgImage!
    GlassesSimulator.shared.pictures = [try SimulatedPicture(position: [0, 0, -1.2], width: 0.42, image: poster)]
}
```

0以下の幅や、数でない値など、使えない値を渡すと、``GlassesSimulatorError`` を投げます。

### 決めた画像を流す

``GlassesSimulator/cameraImage`` に入れた画像は、頭の向きに関係なく、映像としてそのまま流れます。写真を使って、文字の読み取りなどの処理を試すときに使います。続けて入れ替えると、動く映像になります。

## 自動試験で使う

アプリの自動試験でも使えます。次の例では、ケーブルを抜いたときに、状態が変わることを確かめます。`EyeCamera` は、<doc:GettingStarted> の例で作るものです。

```swift
import Testing
import XrealEye
@testable import YourApp

@MainActor
@Suite(.serialized)
struct EyeCameraTests {
    private let glasses = GlassesSimulator.shared

    @Test(.timeLimit(.minutes(1))) func ケーブルを抜くと見つからなくなる() async throws {
        try glasses.start()
        defer {
            glasses.stop()
            glasses.isPluggedIn = true
        }
        let camera = EyeCamera()
        camera.client.start()
        while camera.phase != .live { try await Task.sleep(for: .milliseconds(50)) }
        glasses.isPluggedIn = false
        while camera.phase != .interrupted(.glassesNotFound) { try await Task.sleep(for: .milliseconds(50)) }
        camera.client.stop()
    }
}
```

模擬のメガネは、1つのアプリに1つだけです。使う試験は、`.serialized` を付けた1つのスイートにまとめ、順に動かします。

## 正面の向きをそろえる

頭の向きの追跡は、始めたときに向いている方を正面とします。置いた画像の場所と合わせるには、模擬のメガネの頭を正面（枠の中央）に向けてから、``HeadTracker`` を始めます。頭を回した後に始めるか、``HeadTracker/recenter(keepsHorizon:)`` を呼ぶと、その分だけ、置いた画像とずれます。

## 実機と違うところ

模擬のメガネは、公開資料に記録された1Sの動きをまねます。実機での確認の代わりにはなりません。

| 対象 | 違い |
| --- | --- |
| 映像 | Eyeと同じ1280×720で、1秒に約30コマです。圧縮しないため、画質は落ちず、ぶれと遅れもほとんどありません。 |
| カメラと左右の目の位置と視野 | 代表の値（``GlassesCalibration/typical``）です。メガネごとの違いはありません。 |
| 頭の動き | 向きだけが変わります。位置は動きません。センサーのずれと、細かい揺れもありません。 |
| メガネの画面 | 見せ方を3Dに変えても、つないでいる外部の画面の大きさは変わりません。画面の信号の知らせも届きません。試すときは、``GlassesEvent/displaySignal(isPresent:)`` を送ります。 |
| つなぐとき | すぐに応答します。差した直後の1Sは、しばらく応答しないことがあります。 |
| ローカルネットワークの利用の許可 | 通信はこの機器の中だけで行います。許可の対象は、Wi-Fiやイーサネットなどのネットワークとの通信なので（[Appleの説明](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)）、許可は求められず、許可しなかったときの動きも試せません。 |
| 自分から届く知らせ | 温度などの知らせは、送ったときだけ届きます。 |

手とiPhoneの向きは、まねません。iPhoneで指す操作は、決めた方向を渡して試します（<doc:PointingWithPhone>）。iOSシミュレータでは、映像に手の写真を流しても、手は見つかりません（<doc:TrackingHands>）。
