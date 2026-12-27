# 問題を利用者に知らせる

途切れた接続や、iPhoneの電池と温度の問題を、画面に表示します。

## 概要

| 項目 | 内容 |
| --- | --- |
| 目的 | 映像などが止まった理由を、アプリの利用者に見せる手順を示します。 |
| 読む人 | 受信や追跡の状態を画面に表示する開発者です。 |
| 範囲 | ``GlassesNoticeList`` の使い方です。接続の状態が変わる条件は <doc:StatesAndLimits>、<doc:TrackingHead>、<doc:ControllingGlasses> に記載します。 |
| 関連文書 | ``GlassesNoticeList``、``GlassesNotice``、<doc:StatesAndLimits> |

``GlassesNoticeList`` に接続の状態を渡すと、いま起きている問題だけを縦に並べます。電池と温度は、部品がOSから受け取ります。文言と見た目は、アプリの言葉づかいや言語に合わせて利用側で用意します。

## 画面に重ねる

知らせ1つ分の表示を書き、映像などの上に重ねます。使っていない接続の状態は省きます。

```swift
import SwiftUI
import XrealEye

struct Notices: View {
    var video = EyeStreamPhase.stopped
    var headTracking = HeadTrackingPhase.stopped
    var control = GlassesControlPhase.stopped

    var body: some View {
        GlassesNoticeList(video: video, headTracking: headTracking, control: control) { notice in
            Label(text(for: notice), systemImage: "exclamationmark.triangle")
                .foregroundStyle(.white)
                .padding(8)
                .background(.gray.opacity(0.6), in: .rect(cornerRadius: 8))
        }
    }

    private func text(for notice: GlassesNotice) -> String {
        switch notice {
        case .glassesNotFound: "メガネのケーブルを確かめてください"
        case .localNetworkDenied: "「設定」でローカルネットワークを許可してください"
        case .videoInterrupted: "カメラの映像を待っています"
        case .headTrackingInterrupted: "頭の向きを追えていません"
        case .controlInterrupted: "メガネを操作できません"
        case .highTemperature: "iPhoneが熱くなっています"
        case .lowBattery: "iPhoneの電池が残り少なくなっています"
        }
    }
}
```

<doc:GettingStarted> の `EyeCamera` の映像に重ねるときは、次のようにします。

```swift
EyePreview(camera.client)
    .overlay(alignment: .top) { Notices(video: camera.phase) }
```

背景などの飾りは、知らせ1つ分の表示に付けてください。`GlassesNoticeList` の外側に付けると、知らせがない間も飾りだけが残ります。

状態は値で渡すため、途切れたときの見た目も、メガネをつながずにXcodeのプレビューで確かめられます。

```swift
#Preview {
    Notices(video: .interrupted(.glassesNotFound))
}
```

## 表示する条件

| 知らせ | 条件 |
| --- | --- |
| ``GlassesNotice/glassesNotFound`` | 1Sが見つからずに途切れているとき |
| ``GlassesNotice/localNetworkDenied`` | ローカルネットワークの利用が許可されずに途切れているとき |
| ``GlassesNotice/videoInterrupted`` | ``EyeStreamPhase/interrupted(_:)`` の間 |
| ``GlassesNotice/headTrackingInterrupted`` | ``HeadTrackingPhase/interrupted(_:)`` の間 |
| ``GlassesNotice/controlInterrupted`` | ``GlassesControlPhase/interrupted(_:)`` の間 |
| ``GlassesNotice/highTemperature`` | [`ProcessInfo.thermalState`](https://developer.apple.com/documentation/foundation/processinfo/thermalstate-swift.property) が `serious` 以上のとき。描画の回数などを減らすよう、OSが求める段階です。 |
| ``GlassesNotice/lowBattery`` | 充電していないiPhoneの電池の残りが、20%以下のとき |

ケーブルが外れたときと、ローカルネットワークを使えないときは、すべての接続が途切れます。原因の知らせ（``GlassesNotice/glassesNotFound``、``GlassesNotice/localNetworkDenied``）を出す間は、結果として途切れたものを並べません。どれか1つでも1Sと通信できていれば、まだ接続し直していないものだけを知らせます。

状態が変わってから、1秒待って表示を変えます。1秒たたずに戻った途切れは表示しません。

表示する種類は選べます。原因の知らせを選ばなければ、途切れたものごとに表示します。

```swift
GlassesNoticeList(video: camera.phase, showing: [.videoInterrupted, .lowBattery]) { notice in
    Text(notice == .lowBattery ? "電池が残り少なくなっています" : "映像を待っています")
}
```

## 制約

- 1Sは電池を持たず、[つないだ機器から給電されます](https://tutorials.xreal.com/docs/glasses/one-series/first-use/connect-device/)。ケーブルが外れている間はメガネの画面も消えるため、iPhoneの画面にも知らせを表示してください。
- メガネの温度では知らせません。熱すぎると判断する目安が分かっていないためです。利用側で目安を決めるときは、``GlassesEvent/temperature(_:sensor:)`` の値を使います。
- ``GlassesNotice/lowBattery`` を選ぶと、アプリ全体の電池の監視（`UIDevice.isBatteryMonitoringEnabled`）を有効にし、無効には戻しません。
- シミュレータでは、電池と温度の知らせを試せません。実機の温度の段階は、Xcodeの[Device Conditions](https://help.apple.com/xcode/mac/current/#/dev308429d42)で変えられます。
