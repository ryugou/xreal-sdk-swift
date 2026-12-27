# iPhoneで指して選ぶ

iPhoneを向けた先に印を出し、メガネに出した板のボタンや、3Dの物体を選びます。

## 概要

| 項目 | 内容 |
| --- | --- |
| 目的 | iPhoneをコントローラーとして使う手順を示します。 |
| 読む人 | メガネに出したものを操作させるアプリの開発者です。 |
| 範囲 | 指す方向の求め方と、選ぶ処理です。板の作り方は <doc:ShowingPanels> に、3Dの物体の描き方は <doc:DrawingInSpace> に、見続けて選ぶ方法は <doc:SelectingByGaze> に、手で指す方法は <doc:TrackingHands> に記載します。 |
| 関連文書 | ``PhoneTracker``、``GlassesPointer``、<doc:ShowingPanels>、<doc:DrawingInSpace>、<doc:TrackingHead> |

利用者は、iPhoneをリモコンのように持ちます。上の端が向いている方に、白い丸の印が出ます。

| 役割 | 使うもの |
| --- | --- |
| iPhoneの向きを求める | ``PhoneTracker``。内蔵のセンサーを使います。`NSMotionUsageDescription` の設定は[要りません](https://developer.apple.com/forums/thread/762886)。 |
| 指した先を調べて印を出し、ボタンを押す | ``GlassesPointer`` |
| 画面に触れたことを受け取る | アプリの画面。SwiftUIの部品やジェスチャーで作ります。 |

## 板のボタンを押す

次の例では、板の「前へ」か「次へ」を指してiPhoneの画面に触れると、ページが変わります。`Slides` は、画面を出す前に `try Slides()` で作り、`SlideRemote` に渡します。

```swift
import SwiftUI
import XrealEye

/// 板に映すページです。
@MainActor @Observable
final class Book {
    var page = 1
}

/// ページをめくる板と、指すための部品です。
@MainActor
final class Slides {
    let head = HeadTracker { _ in }
    let phone = PhoneTracker()
    let pointer: GlassesPointer
    let panel: GlassesPanel

    init() throws {
        pointer = GlassesPointer { [phone] interval in phone.pose(predicting: interval)?.direction }
        let book = Book()
        panel = try GlassesPanel(position: [0, 0, -2], width: 1) { SlidePage(book: book) }
    }

    func start() {
        head.start()
        phone.start()
        // 画面に触れずに指している間に、iPhoneが自動でロックされるのを防ぎます。
        UIApplication.shared.isIdleTimerDisabled = true
    }

    func stop() {
        UIApplication.shared.isIdleTimerDisabled = false
        phone.stop()
        head.stop()
    }

    /// いま頭とiPhoneを向けている方を、正面にします。
    func recenter() {
        head.recenter()
        phone.recenter()
    }
}

/// 板に映す表示です。
struct SlidePage: View {
    let book: Book

    var body: some View {
        VStack(spacing: 60) {
            Text("\(book.page)ページ").font(.system(size: 80))
            HStack(spacing: 120) {
                Button("前へ") { book.page -= 1 }.disabled(book.page == 1)
                Button("次へ") { book.page += 1 }
            }
            .font(.system(size: 60))
        }
        .padding(60)
    }
}

/// iPhoneの画面です。
struct SlideRemote: View {
    let slides: Slides
    @State private var pressCount = 0
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 20) {
            // 手元を見ずに触れられるように、大きくします。
            Button { if slides.pointer.press() { pressCount += 1 } } label: {
                Text("触れて選ぶ").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Button { slides.recenter() } label: {
                Text("正面にする").frame(maxWidth: .infinity).padding()
            }
        }
        .buttonStyle(.bordered)
        .padding()
        // 押せたことを、振動で伝えます。
        .sensoryFeedback(.impact, trigger: pressCount)
        .glassesScreen {
            GlassesSpaceView(tracker: slides.head, panels: [slides.panel]).pointer(slides.pointer)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { slides.start() }
            if phase == .background { slides.stop() }
        }
    }
}
```

アプリの画面は、縦に固定してください。画面の表示が横に回っても、指す方向は、iPhoneの上の端が向いている方のままだからです。

板に置くSwiftUIの `Button` は、次のように動きます。

| 項目 | 内容 |
| --- | --- |
| 指している間 | 明るい背景が付きます。 |
| 押すとき | ``GlassesPointer/press()`` が、指しているボタンの動きを実行し、実行したかどうかを返します。 |
| 使えないボタン | `disabled(_:)` を付けると、背景が付かず、押せなくなります。 |
| 見た目 | ラベルに付けます。`buttonStyle(_:)` を付けると、指しても見つからず、押せません。 |
| 大きさ | 手は止めているつもりでも揺れるため、大きめにし、間を空けてください。 |

印は、重なった板のうち、手前に見えるものに当たります。字幕のように操作しない板は、``GlassesPanel/isPointable`` を `false` にすると、奥にあるものを指せます。

## 正面を合わせる

メガネに表示が出たときに、iPhoneを向けていた方が正面になります。左右の向きには基準がないため、時間とともに少しずつずれます。利用者がいつでも合わせ直せるようにしてください。

| 使う場面 | 呼び方 |
| --- | --- |
| 座る向きを変えたとき | `head.recenter()` と `phone.recenter()`。いま頭とiPhoneを向けている方が、どちらも正面になります。 |
| 印だけがずれたとき | `phone.recenter(to: head.pose() ?? .front)`。印が、いま頭の向いている方に移ります。板の場所は変わりません。 |
| 寝転んで見るとき | 1行目の両方に、`keepsHorizon: false` を渡します。上下の向きと傾きも、いまの姿勢に合わせます。 |

## 指している場所を使う

``GlassesPointer/target`` で、指している板と、板の中の場所が分かります。次の例では、地図の板で指したところに、旗を立てます。

```swift
if let target = pointer.target, target.panel === map {
    flags.append(target.location)
}
```

## 3Dの物体を選ぶ

物体に当たるかどうかは、描画の仕組みで調べます。物体までの距離を ``GlassesPointer/setObjectDistance(_:)`` に渡すと、印が物体のところに出ます。0より大きい有限の数でなければ、``GlassesPointerError`` を投げ、前の距離のまま変わりません。

次の例では、<doc:DrawingInSpace> の `SceneDrawer` に、指している物体を調べる処理を加えます。

```swift
/// 指している物体です。
private(set) var pointed: SCNNode?

func point(_ pointer: GlassesPointer, toward direction: SIMD3<Float>?) {
    let hit = direction.flatMap { direction in
        renderer.scene?.rootNode.hitTestWithSegment(from: SCNVector3Zero, to: SCNVector3(direction * 100)).first
    }
    pointed = hit?.node
    do {
        try pointer.setObjectDistance(hit.map { simd_length($0.simdWorldCoordinates) })
    } catch {
        print("印を物体に合わせられません：\(error)")
    }
}
```

描くたびに呼び、``GlassesSpaceView`` に、板と同じ `pointer` を付けます。

```swift
GlassesSpaceView(tracker: slides.head, panels: [slides.panel]) { frame in
    let interval = frame.displayTime - CACurrentMediaTime()
    drawer.point(slides.pointer, toward: slides.phone.pose(predicting: interval)?.direction)
    await drawer.draw(frame)
}
.pointer(slides.pointer)
```

画面に触れたときは、板を指していなければ、物体を選びます。

```swift
if slides.pointer.target != nil {
    slides.pointer.press()
} else if let object = drawer.pointed {
    object.runAction(.rotateBy(x: 0, y: .pi / 2, z: 0, duration: 0.5))
}
```

RealityKitでは、`Scene` の `raycast(origin:direction:length:query:mask:relativeTo:)` で調べます。物体には、先に `generateCollisionShapes(recursive:)` で当たる範囲を付けます。

## 頭の向きで指す

``GlassesPointer`` には、どんな方向でも渡せます。長さは問いません。頭の向きを渡すと、印が頭の正面に出ます。iPhoneを向けなくても、見ているボタンを、画面に触れて押せます。

```swift
let pointer = GlassesPointer { [head] interval in head.pose(predicting: interval)?.direction }
```

## シミュレータで試す

シミュレータには、iPhoneの向きが届きません。決めた方向を渡すと、印の出方と、ボタンを押したときの動きを確かめられます。頭の向きで指すときは、模擬のメガネ（<doc:SimulatingGlasses>）の頭を動かします。外部の画面をつなぐ手順は、<doc:ShowingOnGlasses> に記載します。

```swift
let pointer = GlassesPointer { _ in [0.1, -0.1, -1] }
```

## 制約

- アプリのほかの場所でも `CMMotionManager` を使っているときは、同じものを ``PhoneTracker/init(motionManager:)`` に渡してください。すでに始めている向きの更新は、間隔を変えずに使い、``PhoneTracker/stop()`` でも止めません。
- iPhoneの位置は追いません。印は、目の位置から見て、iPhoneが向いている方に出ます。向きを変えずにiPhoneを動かしても、印は動きません。
- 板の中で操作できるのは、`Button` だけです。スクロールや文字の入力はできません。
- 板の透明なところも、板の一部として指します。
- 長さが0の方向と、有限の数でない値を含む方向は、理由をログに出し、指していないものとします。
- iOS 27.2で、動きの読み取りが許可されているかどうかを表す[`authorizationStatus`](https://developer.apple.com/documentation/coremotion/cmmotionmanager/authorizationstatus)が、`CMMotionManager` に加わりました。許可されていないときの動きは、確かめていません。
