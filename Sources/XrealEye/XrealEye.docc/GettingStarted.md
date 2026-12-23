# はじめる

パッケージを追加し、Eyeの映像を画面に表示します。

## 概要

| 項目 | 内容 |
| --- | --- |
| 目的 | パッケージの追加から、実機での表示までの手順を示します。 |
| 読む人 | 初めて `XrealEye` を使う開発者です。 |
| 範囲 | 必要なもの、追加の方法、権限、利用例、動作の確かめ方です。 |
| 関連文書 | <doc:StatesAndLimits>、``EyeStreamClient`` |

## 必要なもの

- XREAL 1Sと、1Sに取り付けたXREAL Eye
- USB-C端子があり、iOS 17以降で動くiPhone
- iPhoneと1SをつなぐUSB-Cケーブル
- Swift 6に対応するXcode（16以降）

動作を確かめた組み合わせは <doc:StatesAndLimits> に記載します。

## パッケージを追加する

Xcodeでは「File」メニューの「Add Package Dependencies…」を選び、次のURLを指定します。依存の条件には「Up to Next Minor Version」を選び、`0.1.0` を指定します。

```
https://github.com/ryugou/xreal-sdk-swift.git
```

`Package.swift` に書くときは、次のようにします。

```swift
dependencies: [
    .package(url: "https://github.com/ryugou/xreal-sdk-swift.git", .upToNextMinor(from: "0.1.0")),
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

## 映像を受け取る

``EyeStreamClient`` を1つ作り、状態の変化と復号したコマを受け取ります。知らせは内部のキューから届くため、画面に使う値はメインスレッドで更新します。

```swift
import CoreImage
import Observation
import SwiftUI
import XrealEye

@MainActor @Observable
final class EyeCamera {
    private(set) var phase = EyeStreamPhase.stopped
    private(set) var image: CGImage?

    @ObservationIgnored private let context = CIContext()
    @ObservationIgnored private lazy var client = EyeStreamClient { [weak self] event in
        guard let self else { return }
        DispatchQueue.main.async { self.receive(event) }
    }

    func start() {
        client.start()
    }

    func stop() async -> EyeStopResult {
        await client.stopAndConfirm()
    }

    private func receive(_ event: EyeStreamEvent) {
        switch event {
        case .phase(let phase):
            self.phase = phase
            // 途切れた後の古いコマを、いまの映像として見せないようにします。
            if phase != .live { image = nil }
        case .frame(let frame):
            let picture = CIImage(cvPixelBuffer: frame.pixelBuffer)
            image = context.createCGImage(picture, from: picture.extent)
        }
    }
}

struct EyeCameraView: View {
    @State private var camera = EyeCamera()
    @State private var stopResult: EyeStopResult?

    var body: some View {
        VStack {
            if let image = camera.image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
            }
            Text(status)
            Button("始める") {
                stopResult = nil
                camera.start()
            }
            Button("止める") {
                Task { stopResult = await camera.stop() }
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

## 動作を確かめる

1. Eyeを取り付けた1Sを、USB-CケーブルでiPhoneにつなぎます。
2. アプリを開いて「始める」を押し、ローカルネットワークの利用を許可します。許可するまでの間に途切れたと知らせることがありますが、許可した後に自動で接続し直します。
3. Eyeの前で手を動かし、画面の映像が追従することを確かめます。
4. 「止める」を押してから、もう一度「始める」を押し、映像が戻ることを確かめます。

映像が出ないときは、届いた理由に合わせて確かめます。

| 理由 | 確かめること |
| --- | --- |
| ``EyeInterruption/glassesNotFound`` | USB-Cケーブルを挿し直します。1Sとつないでいないシミュレータでも、この理由になります。 |
| ``EyeConnectionFailure/localNetworkDenied`` | iPhoneの「設定」→「プライバシーとセキュリティ」→「ローカルネットワーク」で、アプリを許可します。 |
| ``EyeInterruption/connectionFailed(_:_:_:)`` | USB-Cケーブルを挿し直します。1Sと通信するほかのアプリがあれば終了します。 |
| ``EyeInterruption/noVideo(_:)`` | USB-Cケーブルを挿し直します。開始を受け付けても映像が届かず、挿し直しで戻った例が[公開資料](https://github.com/nikryden/Screen-XREAL-1S/blob/dd7ffc93652355331c2b2dba28551de9d17f6363/docs/findings/xreal-eye-camera.md#colour-rgb-camera)にあります。 |
