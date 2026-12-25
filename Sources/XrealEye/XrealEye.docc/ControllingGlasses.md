# メガネを操作する

1Sの情報を読み取り、明るさなどを変え、ボタンや温度の知らせを受け取ります。

## 概要

| 項目 | 内容 |
| --- | --- |
| 目的 | メガネの操作をアプリに加える手順と、使う前に知っておく制約を示します。 |
| 読む人 | 1Sの設定やボタンを、アプリで扱う開発者です。 |
| 範囲 | ``GlassesControl`` の使い方です。メガネとやり取りする内容は <doc:Protocol> に記載します。 |
| 関連文書 | ``GlassesControl``、<doc:GettingStarted>、<doc:StatesAndLimits>、<doc:Protocol> |

``GlassesControl`` で、次のことができます。

| 対象 | 読み取る | 変える |
| --- | --- | --- |
| ソフトウェアの版、DSPの版 | ``GlassesControl/softwareVersion()``、``GlassesControl/dspVersion()`` | できません。 |
| カメラと左右の目の位置、向き、視野（校正値） | ``GlassesControl/calibration()`` | できません。 |
| 画面の見せ方（2D、3D） | ``GlassesControl/displayMode()`` | ``GlassesControl/setDisplayMode(_:)`` |
| 画面の明るさ | できません。 | ``GlassesControl/setBrightness(_:)`` |
| レンズの調光 | できません。 | ``GlassesControl/setDimming(_:)`` |

ボタンの操作、温度、画面の信号の変化は、メガネから ``GlassesEvent`` で届きます。

XREAL Eyeを取り付けていない1Sでも使えます。1Sがなければ、模擬のメガネで試せます（<doc:SimulatingGlasses>）。映像の受信や、頭の向きの追跡と同時にも使えます。必要な権限は、映像を受け取るときと同じ、ローカルネットワークの利用だけです。設定の方法は <doc:GettingStarted> に記載します。

## 始める・変える

``GlassesControl`` を1つ作り、``GlassesControl/start()`` でつなぎます。状態が ``GlassesControlPhase/connected`` になると、読み取りと変更ができます。知らせは内部のキューから届くため、画面に使う値はメインスレッドで更新します。

```swift
import Observation
import SwiftUI
import XrealEye

@MainActor @Observable
final class Glasses {
    private(set) var phase = GlassesControlPhase.stopped
    private(set) var version = ""
    private(set) var lastButton = ""
    private(set) var problem = ""

    @ObservationIgnored private(set) lazy var control = GlassesControl { [weak self] event in
        guard let self else { return }
        DispatchQueue.main.async { self.received(event) }
    }

    func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        Task {
            do {
                try await operation()
                problem = ""
            } catch {
                problem = "操作できませんでした：\(error)"
            }
        }
    }

    private func received(_ event: GlassesEvent) {
        switch event {
        case .phase(let phase):
            self.phase = phase
            if phase == .connected {
                perform { self.version = try await self.control.softwareVersion() }
            }
        case .button(let button, isPressed: true):
            lastButton = "\(button)"
        case .button, .temperature, .displaySignal:
            break
        }
    }
}

struct GlassesSettingsView: View {
    let glasses: Glasses
    @State private var brightness = 5

    var body: some View {
        Form {
            Section("メガネ") {
                Text(status)
                Text("版：\(glasses.version)")
                Text("最後に押したボタン：\(glasses.lastButton)")
                Button("始める") { glasses.control.start() }
                Button("止める") { glasses.control.stop() }
            }
            Section("設定") {
                Stepper("明るさ：\(brightness)", value: $brightness, in: GlassesControl.brightnessLevels)
                Button("レンズを暗くする") { glasses.perform { try await glasses.control.setDimming(.dark) } }
                Button("レンズを透かす") { glasses.perform { try await glasses.control.setDimming(.clear) } }
                Text(glasses.problem)
            }
            .disabled(glasses.phase != .connected)
        }
        .onChange(of: brightness) { _, level in
            glasses.perform { try await glasses.control.setBrightness(level) }
        }
    }

    private var status: String {
        switch glasses.phase {
        case .stopped: "停止中"
        case .connecting: "接続しています"
        case .connected: "操作できます"
        case .interrupted(let reason): "途切れています：\(reason)"
        }
    }
}
```

読み取りや変更ができなかったときは、``GlassesControlError`` を投げます。接続が切れたときは、状態が変わったことを知らせてから投げます。``GlassesControlError/disconnected`` と ``GlassesControlError/replyTimedOut`` では、変更がメガネに伝わったかどうかが分かりません。つながった後に、同じ値を送り直してください。

アプリが背面に移るときは、``GlassesControl/stop()`` で止めてください。止めても、変えた設定は元に戻りません。

## 画面を3Dで見せる

``GlassesDisplayMode/stereo`` にすると、メガネは3840×1080の画面を受け取り、左半分を左目に、右半分を右目に見せます。公式の説明で「[Full SBS](https://tutorials.xreal.com/docs/glasses/one-series/osd/3d-mode/)」と呼ぶ見せ方です。

```swift
try await control.setDisplayMode(.stereo)
// 左右の目の画像を並べた画面を、メガネに出します。
try await control.setDisplayMode(.mono)
```

左右の目の画像を描いて並べるには、``GlassesSpaceView`` を使います（<doc:DrawingInSpace>）。

- メガネが受け付けた後、画面は約2秒途切れてから切り替わります。[Linuxでの記録](https://github.com/kevindurb/xreal-linux/blob/241b0be3dc74900d0dc52ea06cf6b013c1a49087/docs/findings.md#mode-changes-mapped-to-traffic-watcher-run-3)では、画面がいったん外れ、3840×1080だけを受け付ける画面としてつながり直しました。iPhoneが3840×1080で出力するかどうかは、実機で確かめていません。
- 3Dのままにすると、ふつうの画面も左右の半分ずつに分かれて見えます。アプリを終えるときと背面に移るときは、``GlassesDisplayMode/mono`` に戻してください。
- ケーブルを挿し直すと、2Dに戻ります（[xreal-linuxの記録](https://github.com/kevindurb/xreal-linux/blob/241b0be3dc74900d0dc52ea06cf6b013c1a49087/docs/findings.md#what-happened-when-the-camera-sequence-was-repeated-2026-10-08)）。理由の分からないまま2Dに戻った[記録](https://github.com/kevindurb/xreal-linux/blob/241b0be3dc74900d0dc52ea06cf6b013c1a49087/docs/findings.md#starting-the-imu-and-vsync-before-the-camera-changes-nothing-the-wearing-state-is-not-what-it-seemed-2026-10-08)もあります。``GlassesControlPhase/connected`` になったときと、``GlassesEvent/displaySignal(isPresent:)`` で画面が届き始めたときに、``GlassesControl/displayMode()`` で確かめてください。

## 知らせを受け取る

| 知らせ | 届くとき |
| --- | --- |
| ``GlassesEvent/button(_:isPressed:)`` | ボタンを押したときと、離したとき |
| ``GlassesEvent/temperature(_:sensor:)`` | 数秒ごと。値はセンサーごとに届きます。 |
| ``GlassesEvent/displaySignal(isPresent:)`` | この機器の画面が、メガネに届き始めたときと、途切れたとき |

ボタンの知らせを受け取っても、メガネ自身の動作は止まりません。[公式の説明](https://tutorials.xreal.com/docs/glasses/one-series/first-use/buttons/)では、Xボタンを押すと「Follow」と「Anchor」が切り替わり、＋ボタンか−ボタンを押すと明るさなどを調整する画面が開きます。頭の向きを追っているときに「Anchor」になると、頭の動きを二重に打ち消します（<doc:TrackingHead>）。Quick Buttonの動作は、[メガネのメニュー](https://tutorials.xreal.com/docs/glasses/one-series/osd/quick-button/)の「My」→「Quick Button」で「None」にできます。

温度のセンサーの場所と、熱すぎると判断する目安は分かっていません。記録されている値は、約41〜61℃です（[xreal-linuxの記録](https://github.com/kevindurb/xreal-linux/blob/241b0be3dc74900d0dc52ea06cf6b013c1a49087/docs/xreal-link-messages.md#6-the-payloads-protobuf-lite-event-stream-decoded)）。

## 途切れたとき

次のときは ``GlassesControlPhase/interrupted(_:)`` になり、理由 ``GlassesInterruption`` が付きます。止めるまで自動で接続し直し、間隔は映像のとき（<doc:StatesAndLimits>）と同じです。

- 接続が4秒以内に整わないとき
- 接続が切れたとき
- メガネが応答しないとき。応答は3秒待ちます。大きい校正値だけは10秒待ちます。10秒間何も届かなければ、メガネが応答するかどうかを確かめます。

メガネを差した直後の10〜40秒は、接続できても応答しないことがあります（[Screen-XREAL-1Sの記録](https://github.com/nikryden/Screen-XREAL-1S/blob/dd7ffc93652355331c2b2dba28551de9d17f6363/docs/findings/xreal-sdk-reference.md#1-connecting-to-one-series-glasses-windows)）。その間は理由が ``GlassesInterruption/noData`` になり、メガネが応答すると ``GlassesControlPhase/connected`` に変わります。

## 制約

- 1Sに対して使う ``GlassesControl`` は、同時に1つだけにしてください。
- 明るさと調光のいまの段階は読み取れません。利用者がメガネのボタンで変えても、アプリには伝わりません。
- 明るさの段階と、メガネのメニューに出る段階との対応は分かっていません。
- メガネのメニューで選べる「Half SBS」と「REAL 3D」には切り替えられません。選ばれている間に ``GlassesControl/displayMode()`` で何が読み取れるかは分かっていません。
- Quick Buttonの知らせが1Sから届くかどうかは分かっていません。1Sの記録で確かめられているのは、X、＋、−の3つです。
- メガネは、動かさずに置いておくと[自動で休止します](https://tutorials.xreal.com/docs/glasses/one-series/osd/auto-shutdown/)。休止している間に応答するかどうかは確かめていません。
