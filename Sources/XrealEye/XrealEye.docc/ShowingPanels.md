# 動画や文字を空間に置く

動画、カメラの映像、SwiftUIの表示などを、四角い板に映して、空間か頭に固定します。

## 概要

| 項目 | 内容 |
| --- | --- |
| 目的 | 板の作り方と、場所、大きさ、重なり方の決め方を示します。 |
| 読む人 | 動画や字幕、案内などをメガネに出すアプリの開発者です。 |
| 範囲 | ``GlassesPanel`` の使い方です。メガネの設定と、3Dの物体の描き方は、<doc:DrawingInSpace> に記載します。 |
| 関連文書 | ``GlassesPanel``、``GlassesSpaceView``、<doc:PointingWithPhone>、<doc:DrawingInSpace>、<doc:TrackingHead> |

板は、``GlassesSpaceView`` に渡して出します。画面を更新するたびに、元の画像から直接画面に出すため、3Dの物体に貼って描くより細部がはっきりします。メインスレッドや3Dの描画が遅れている間も、板の映像と位置は更新し続けます。

## 動画を置く

次の例では、動画を、正面の2 m先に幅1.2 mで映します。`Movie` は、動画を選んだときに `try Movie(url)` で作り、`MovieView` に渡します。

```swift
import AVFoundation
import SwiftUI
import XrealEye

/// 動画と、動画を映す板です。
@MainActor
final class Movie {
    let player: AVPlayer
    let panel: GlassesPanel

    init(_ url: URL) throws {
        // 色の範囲の広い動画（HDR）も、板で映せる色に直して受け取ります。
        let output = AVPlayerItemVideoOutput(outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ])
        let item = AVPlayerItem(url: url)
        item.add(output)
        player = AVPlayer(playerItem: item)
        panel = try GlassesPanel(position: [0, 0, -2], width: 1.2) { displayTime in
            let time = output.itemTime(forHostTime: displayTime)
            guard output.hasNewPixelBuffer(forItemTime: time) else { return nil }
            return output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil)
        }
    }
}

struct MovieView: View {
    let movie: Movie
    @State private var tracker = HeadTracker { _ in }
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Button("正面にする") { tracker.recenter() }
            .glassesScreen {
                GlassesSpaceView(tracker: tracker, panels: [movie.panel])
            }
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .active {
                    tracker.start()
                    movie.player.play()
                }
                if phase == .background {
                    movie.player.pause()
                    tracker.stop()
                }
            }
    }
}
```

画像を返す処理は、画面を更新するたびに、メインスレッドではない専用のスレッドから呼ばれます。新しい画像がなければ `nil` を返し、前の画像を出し続けます。

iPhoneを縦に持って撮った動画は、そのままでは横に倒れて映ります。`Movie` に次のメソッドを加え、再生の前に呼ぶと、記録された向きで映ります。

```swift
func applyOrientation() async throws {
    guard let item = player.currentItem else { return }
    item.videoComposition = try await AVVideoComposition.videoComposition(withPropertiesOf: item.asset)
}
```

## カメラの映像を置く

`client` は、受信中の ``EyeStreamClient`` です。

```swift
let camera = try GlassesPanel(position: [0.4, 0.1, -2], width: 0.6) { _ in
    client.latestFrame?.pixelBuffer
}
```

受信が途切れると、最後のコマを出し続けます。消すときは、``GlassesSpaceView`` に渡す `panels` から外します。

## SwiftUIの表示を置く

次の例では、`guide.text` を変えるたびに、板の文も変わります。

```swift
@MainActor @Observable
final class Guide {
    var text = "右へ曲がります"
}

let guide = Guide()
let sign = try GlassesPanel(position: [0, -0.3, -2], width: 1) {
    Text(guide.text)
        .font(.system(size: 60, weight: .bold))
        .padding()
        .background(.black.opacity(0.6), in: .capsule)
}
```

| 項目 | 内容 |
| --- | --- |
| 大きさ | 1ポイントを1 mmとします。幅が1 mの板なら、1000ポイントの幅に並べます。2 m先では、1ポイントが約1.2画素に当たります。別の幅で並べるときは、`points` に渡します。 |
| 細かさ | 1ポイントを3画素で描きます。大きな表示では、長い辺が4096画素に収まるように粗くします。 |
| 描き直し | 表示が使う値が変わると、描き直します。iOS 17.2より前では、モデルに `@Observable` ではなく `ObservableObject` を使います。`@Observable` の変化を受け取る指定が、iOS 17.2で加わったためです。 |
| 動き | アニメーションと `TimelineView` は動きません。 |
| 背景と配色 | 何も描いていないところは透けます。配色は、暗い画面用です。 |
| 環境の値 | 言語は、アプリの設定に従います。文字の大きさの設定と、`environment(_:_:)` で渡した値は引き継がないため、板に渡す表示の中で指定します。 |
| 映らない部品 | スイッチ、リスト、Webの表示、動画の部品など、SwiftUIが自分では描かない部品は映りません。[`ImageRenderer`](https://developer.apple.com/documentation/swiftui/imagerenderer)と同じ制約です。 |

写真や図は、`Image` で映します。

## Webページを置く

Webの表示は板に直接映せないため、画像にしてから映します。次の例では、iPhoneの画面で操作しているページを、約0.1秒おきに画像にします。

```swift
import WebKit

@MainActor @Observable
final class WebPage {
    let view = WKWebView()
    private(set) var image: UIImage?
    /// 画像にできなかった理由です。
    private(set) var failure: String?

    /// 取り消されるまで、画像を更新し続けます。
    func update() async {
        while !Task.isCancelled {
            do {
                image = try await view.takeSnapshot(configuration: nil)
                failure = nil
            } catch {
                failure = "\(error)"
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
}

let page = WebPage()
let sheet = try GlassesPanel(position: [0, 0, -2], width: 0.6) {
    if let image = page.image {
        Image(uiImage: image).resizable().scaledToFit()
    }
}
```

`page.view` は、`UIViewRepresentable` を使ってiPhoneの画面に置きます。置かなくても画像にできますが、ページの動きが遅くなります。シミュレータでは、0.1秒ごとに進む時計が、1秒ごとにしか進みませんでした。

## 左右の目に別の画像を見せる

左右か上下に並べた立体の動画は、並べ方を決めると、左右の目に分けて見せます。メガネの画面は、3Dに切り替えておきます（<doc:DrawingInSpace>）。

```swift
movie.panel.stereoLayout = .sideBySide
```

左右の画像を、横に半分に縮めて並べた動画では、高さも決めます。

```swift
try movie.panel.resize(width: 1.2, height: 1.2 * 9 / 16)
```

メガネの画面が2Dのときは、両目に左目の画像を見せます。

## 場所と大きさを決める

| 決めること | 決め方 | 決めないとき |
| --- | --- | --- |
| 中心の場所 | ``GlassesPanel/move(to:)`` に渡します。正面を基準にした座標で、右がX、上がY、手前がZです。単位はmです。 | 作るときに渡した場所 |
| 幅と高さ | ``GlassesPanel/resize(width:height:)`` に渡します。単位はmです。 | 作るときに渡した幅で、高さは画像の縦横の比に合わせます。 |
| 向き | ``GlassesPanel/turn(to:)`` に渡します。 | 利用者の方を向けます。 |
| 頭に固定するかどうか | ``GlassesPanel/isFixedToHead`` を `true` にすると、頭を動かしても、画面の同じところに出ます。 | 空間に固定します。 |

どれも、出している間に変えられます。1Sの画面に収まるのは、2 m先では、幅が約1.5 m、高さが約0.9 mまでです。目からの奥行きが1 cmより近いところと、1 kmより遠いところは、画面に出ません。

0以下の幅や、計算で生じた数でない値など、使えない値を渡すと、``GlassesPanelError`` を投げます。すでにある板は、前の場所と形のまま変わりません。

頭に固定する表示を画面と平行にするには、``GlassesPanel/turn(to:)`` に、回さない向き `simd_quatf(angle: 0, axis: [0, 1, 0])` を渡します。

## 3Dの物体と重ねる

``GlassesSpaceView`` には、板と、3Dの物体を描く処理の両方を渡せます。`drawer` は、<doc:DrawingInSpace> の例で作るものです。

```swift
movie.panel.isBehindObjects = true

GlassesSpaceView(tracker: tracker, panels: [movie.panel, sign], draw: drawer.draw)
```

| 重なり | 決まり方 |
| --- | --- |
| 物体と板 | 板は、すべての物体の手前に出ます。``GlassesPanel/isBehindObjects`` を `true` にすると、すべての物体の奥に出ます。物体を描いた画像の、透明なところから見えます。 |
| 板と板 | `panels` に先に並べたものほど、奥に出ます。距離では決まりません。 |

## 制約

- 1枚の板の一部だけを、物体の手前に出すことはできません。物体と板の距離は比べないためです。
- 板の部品のうち、操作できるのは `Button` だけです。iPhoneなどで指して押します（<doc:PointingWithPhone>）。
- 曲がった板は作れません。
- 縦か横が16,384画素（iOSシミュレータでは8,192画素）を超える画像は映せません。前の画像を出し続け、理由をログに出します。
- 板の裏からは、左右が逆の画像が見えます。
- 保護された動画（FairPlay）は映せません。[アプリからは、保護された動画の画像を取り出せない](https://developer.apple.com/forums/thread/649747)ためです。
