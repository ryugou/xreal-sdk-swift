# はじめる

パッケージを追加し、Eyeの映像を画面に表示します。

## 概要

| 項目 | 内容 |
| --- | --- |
| 目的 | パッケージの追加から、実機での表示までの手順を示します。 |
| 読む人 | 初めて `XrealEye` を使う開発者です。 |
| 範囲 | 必要なもの、追加の方法、権限、利用例、動作の確かめ方です。 |
| 関連文書 | <doc:StatesAndLimits>、``EyeStreamClient``、``EyePreview`` |

## 必要なもの

- XREAL 1Sと、1Sに取り付けたXREAL Eye
- USB-C端子があり、iOS 17以降で動くiPhone
- iPhoneと1SをつなぐUSB-Cケーブル
- Swift 6に対応するXcode（16以降）

動作を確かめた組み合わせは <doc:StatesAndLimits> に記載します。1SとEyeが手元にないときは、模擬のメガネで試せます（<doc:SimulatingGlasses>）。

## パッケージを追加する

Xcodeでは「File」メニューの「Add Package Dependencies…」を選び、次のURLを指定します。依存の条件には「Up to Next Minor Version」を選び、`0.7.0` を指定します。

```
https://github.com/ryugou/xreal-sdk-swift.git
```

`Package.swift` に書くときは、次のようにします。

```swift
dependencies: [
    .package(url: "https://github.com/ryugou/xreal-sdk-swift.git", .upToNextMinor(from: "0.7.0")),
],
targets: [
    .target(
        name: "YourTarget",
        dependencies: [.product(name: "XrealEye", package: "xreal-sdk-swift")]
    ),
]
```

1.0.0より前は、公開APIが変わることがあります。変えるときは2つ目の数字を上げるため、この条件なら公開APIの変わらない範囲で新しい版を受け取れます。版ごとの変更は[Releases](https://github.com/ryugou/xreal-sdk-swift/releases)に記載します。

## 権限を設定する

1Sとは有線のローカルネットワークで通信するため、利用者の許可が必要です。アプリの `Info.plist` に、許可を求める理由を記載します。

```xml
<key>NSLocalNetworkUsageDescription</key>
<string>XREAL Eyeの映像を受け取るために、USB-Cケーブルでつないだメガネと通信します。</string>
```

iPhoneのカメラは使わないため、`NSCameraUsageDescription` は不要です。機器の探索も行わないため、`NSBonjourServices` も不要です。

このパッケージは、データを外部に送りません。Appleが[理由の申告を求めるAPI](https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api)も使わないため、このパッケージの分をプライバシーマニフェストに書く必要はありません。

## 映像を表示する

``EyeStreamClient`` を1つ作り、``EyePreview`` に渡します。映像は受信中だけ表示され、途切れている間と止めた後は消えます。状態の知らせは内部のキューから届くため、画面に使う値はメインスレッドで更新します。

```swift
import Observation
import SwiftUI
import XrealEye

@MainActor @Observable
final class EyeCamera {
    private(set) var phase = EyeStreamPhase.stopped

    @ObservationIgnored private(set) lazy var client = EyeStreamClient { [weak self] event in
        guard let self, case .phase(let phase) = event else { return }
        DispatchQueue.main.async { self.phase = phase }
    }
}

struct EyeCameraView: View {
    @State private var camera = EyeCamera()
    @State private var stopResult: EyeStopResult?

    var body: some View {
        VStack {
            EyePreview(camera.client)
                .aspectRatio(16 / 9, contentMode: .fit)
            Text(status)
            Button("始める") {
                stopResult = nil
                camera.client.start()
            }
            Button("止める") {
                Task { stopResult = await camera.client.stopAndConfirm() }
            }
        }
    }

    private var status: String {
        switch camera.phase {
        case .stopped:
            if case .receiveStoppedOnly = stopResult { "停止中（メガネの停止は確認できていません）" } else { "停止中" }
        case .connecting: "接続しています"
        case .awaitingVideo: "映像を待っています"
        case .live: "受信しています"
        case .interrupted(let reason): "途切れています：\(reason)"
        }
    }
}
```

理由は型で届きます。画面に出す文言は、アプリの言葉づかいや言語に合わせて利用側で用意します。

## コマを処理する

画像として処理するときは、``EyeStreamEvent/frame(_:)`` で復号したコマを1枚ずつ受け取ります。続きの知らせを待たせないよう、時間のかかる処理は別のキューへ移します。

```swift
import CoreImage
import XrealEye

let client = EyeStreamClient { event in
    guard case .frame(let frame) = event else { return }
    let picture = CIImage(cvPixelBuffer: frame.pixelBuffer)
    // Core ImageやVisionなどで処理します。
}
```

コマを自分で描くときは、状態が ``EyeStreamPhase/live`` でなくなったら画像を消します。古いコマを、いまの映像と見間違えないようにするためです。

## 動作を確かめる

1. Eyeを取り付けた1Sを、USB-CケーブルでiPhoneにつなぎます。
2. アプリを開いて「始める」を押し、ローカルネットワークの利用を許可します。許可するまでの間に途切れたと知らせることがありますが、許可した後に自動で接続し直します。
3. Eyeの前で手を動かし、画面の映像が追従することを確かめます。
4. 「止める」を押してから、もう一度「始める」を押し、映像が戻ることを確かめます。

映像が出ないときは、届いた理由に合わせて確かめます。理由はログにも出るため、ファイルに残して後から調べられます（<doc:SavingLogs>）。

| 理由 | 確かめること |
| --- | --- |
| ``EyeInterruption/glassesNotFound`` | USB-Cケーブルを挿し直します。メガネの設定画面の「Developer」で「[TCP/IP](https://tutorials.xreal.com/docs/glasses/one-series/osd/tcp-ip)」を切っているときは、入れ直します。シミュレータでも、模擬のメガネ（<doc:SimulatingGlasses>）を動かしていなければ、この理由になります。 |
| ``EyeConnectionFailure/localNetworkDenied`` | iPhoneの「設定」→「プライバシーとセキュリティ」→「ローカルネットワーク」で、アプリを許可します。 |
| ``EyeInterruption/connectionFailed(_:_:_:)`` | USB-Cケーブルを挿し直します。1Sと通信するほかのアプリがあれば終了します。 |
| ``EyeInterruption/noVideo(_:)`` | USB-Cケーブルを挿し直します。開始を受け付けても映像が届かず、挿し直しで戻った例が[公開資料](https://github.com/nikryden/Screen-XREAL-1S/blob/dd7ffc93652355331c2b2dba28551de9d17f6363/docs/findings/xreal-eye-camera.md#colour-rgb-camera)にあります。 |
