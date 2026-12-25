# メガネの画面に表示する

iPhoneの画面とは別の表示を、メガネの画面いっぱいに出します。

## 概要

| 項目 | 内容 |
| --- | --- |
| 目的 | メガネに出す表示の作り方と、表示が閉じる条件を示します。 |
| 読む人 | iPhoneで操作し、メガネに別の内容を出すアプリの開発者です。 |
| 範囲 | 画面に固定した、両目で同じ表示です。空間に置く動画や文字は <doc:ShowingPanels> に、左右の目に別の画像を出す方法は <doc:DrawingInSpace> に記載します。 |
| 関連文書 | ``SwiftUICore/View/glassesScreen(isEnabled:content:)``、<doc:StatesAndLimits> |

1SをiPhoneにつなぐと、メガネにはiPhoneの画面がそのまま映ります。SwiftUIのビューに ``SwiftUICore/View/glassesScreen(isEnabled:content:)`` を付けると、代わりに、アプリが決めた表示を出せます。外部の画面のための設定を、`Info.plist` やアプリのデリゲートに書く必要はありません。

## メガネに別の表示を出す

次の例では、iPhoneで入力した文を、メガネに大きく出します。

```swift
import SwiftUI
import XrealEye

struct CaptionView: View {
    @State private var caption = "こんにちは"
    @State private var isShown = false

    var body: some View {
        Form {
            TextField("メガネに出す文", text: $caption)
            Text(isShown ? "メガネに出しています" : "メガネをつなぐと表示します")
        }
        .glassesScreen {
            Text(caption)
                .font(.system(size: 120, weight: .bold))
                .onAppear { isShown = true }
                .onDisappear { isShown = false }
        }
    }
}
```

iPhone側の値を変えると、メガネの表示もすぐに変わります。`withAnimation` で変えた値は、メガネでも動きながら変わります。

メガネをつないだかどうかは、例のように、中身の `onAppear(perform:)` と `onDisappear(perform:)` で分かります。

## 表示の決まり

| 項目 | 内容 |
| --- | --- |
| 大きさ | メガネの画面いっぱいに、拡大も縮小もせずに出します。1ポイントは1画素です。 |
| 背景 | 何も描いていないところは黒になり、メガネでは透けて見えます。 |
| 配色 | iPhoneの設定に関わらず、暗い画面用の配色です。 |
| 環境の値 | 言語、文字の大きさの設定、`environment(_:)` で渡したモデルなどを、付けたビューから引き継ぎます。 |
| 操作 | 受け付けません。操作する部品は、iPhoneの画面に置きます。 |

## 表示が閉じるとき

メガネに出した表示は、次のときに閉じます。元に戻ると、そのときの値で、自動でもう一度出します。

- メガネをつないだケーブルを抜いたとき
- アプリが背面に移ったとき
- 付けたビューが、移動先の画面やほかのタブに隠れたとき
- `isEnabled` に `false` を渡したとき

シートや全画面の表示を上に重ねただけなら、出し続けます。画面を移動しても出し続けたいときは、`NavigationStack` や `TabView` の外側に付けます。

中身の `@State` は、閉じている間も保たれます。ただし、`isEnabled` に `false` を渡すと、最初の値に戻ります。

アプリが背面に移ると、iOSが外部の画面への表示を止めます。Unity版のように、メガネに表示を出したまま、iPhoneでほかのアプリを使うことはできません。自動ロックがかかったときも、アプリは背面に移ります。iPhoneに触れずに使う表示では、[`isIdleTimerDisabled`](https://developer.apple.com/documentation/uikit/uiapplication/isidletimerdisabled) で自動ロックを止めてください。

## 使うときの注意

- メガネだけを選んで出すことはできません。有線でつないだモニターや、AirPlayでつないだテレビにも、同じ表示が出ます。
- 見えているビューの2つ以上に付けると、後から加わったビューの表示が、上に重なります。

## シミュレータで試す

Xcode 27のiOSシミュレータでは、次のコマンドで外部の画面をつなぎ、画面の画像を保存できます。

```
xcrun simctl io booted screenConfig --display=external-0 geometry 1920x1080
xcrun simctl io booted screenConfig --display=external-0 power on
xcrun simctl io booted screenshot --display=external-0 glasses.png
```

`power off` で、画面が外れたときの動きを試せます。頭の向き、メガネのボタン、映像も試すときは、模擬のメガネを一緒に動かします（<doc:SimulatingGlasses>）。
