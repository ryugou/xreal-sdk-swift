# 手で操作する

手の関節の場所と、つまむ動きをカメラの映像から求め、板のボタンを押したり、板を動かしたりします。

## 概要

| 項目 | 内容 |
| --- | --- |
| 目的 | 手で指して選ぶ手順と、関節の場所の使い方を示します。 |
| 読む人 | メガネに出したものを、手で操作させるアプリの開発者です。 |
| 範囲 | ``HandTracker`` の使い方です。板の作り方は <doc:ShowingPanels> に、3Dの物体の描き方は <doc:DrawingInSpace> に、iPhoneで指す方法は <doc:PointingWithPhone> に記載します。 |
| 関連文書 | ``HandTracker``、``TrackedHand``、``HandJoint``、``GlassesPointer``、<doc:ShowingPanels>、<doc:PointingWithPhone> |

1Sに取り付けたEyeの映像から、左右の手の、26か所の関節の場所と向きを求めます。利用者は、手を顔の前に出し、親指と人差し指の先をつまんで選びます。

| 役割 | 使うもの |
| --- | --- |
| 手の場所と形、つまんでいるかどうかを求める | ``HandTracker`` |
| 指した先に印を出し、ボタンを押す | ``GlassesPointer`` |

## 手で指して、つまんで押す

次の例では、目から見て、右手の親指と人差し指の先が重なるところに、印が出ます。板の「前へ」か「次へ」に印を合わせてつまむと、ページが変わります。左手を使うときは、`hands.left` を読みます。`HandSlides` は、画面を出す前に `try HandSlides()` で作り、`HandSlidesView` に渡します。

```swift
import SwiftUI
import XrealEye

/// 板に映すページです。
@MainActor @Observable
final class Book {
    var page = 1
}

/// ページをめくる板と、手で指すための部品です。
@MainActor @Observable
final class HandSlides {
    private(set) var pointer: GlassesPointer?
    @ObservationIgnored let book = Book()
    @ObservationIgnored let panel: GlassesPanel
    @ObservationIgnored let head = HeadTracker { _ in }
    @ObservationIgnored private var client: EyeStreamClient?
    /// 前のコマでつまんでいたかどうかです。手が見えていなければ `nil` です。
    @ObservationIgnored private var wasPinching: Bool?

    init() throws {
        panel = try GlassesPanel(position: [0, 0, -2], width: 1) { [book] in HandSlidePage(book: book) }
    }

    /// メガネにつながってから呼びます。
    func start(_ control: GlassesControl) async throws {
        // Eyeを取り付けていなければ、カメラの値はありません。
        guard let camera = try await control.calibration().camera else { return }
        let tracker = HandTracker(camera: camera) { [weak self] hands in
            if let failure = hands.failure { print("映像を調べられません：\(failure)") }
            DispatchQueue.main.async { self?.follow(hands.right) }
        }
        pointer = GlassesPointer { _ in tracker.hands.right?.pinchPoint }
        let client = EyeStreamClient { [head] event in
            guard case .frame(let frame) = event, let pose = head.pose(for: frame) else { return }
            tracker.update(frame, for: pose)
        }
        head.start()
        client.start()
        self.client = client
    }

    func stop() {
        client?.stop()
        head.stop()
    }

    private func follow(_ hand: TrackedHand?) {
        defer { wasPinching = hand?.isPinching }
        // 指を閉じたときに、1回だけ押します。
        if hand?.isPinching == true, wasPinching == false { pointer?.press() }
    }
}

/// 板に映す表示です。
struct HandSlidePage: View {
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

struct HandSlidesView: View {
    let slides: HandSlides

    var body: some View {
        Text("\(slides.book.page)ページを表示しています")
            .glassesScreen {
                if let pointer = slides.pointer {
                    GlassesSpaceView(tracker: slides.head, panels: [slides.panel]).pointer(pointer)
                }
            }
    }
}
```

`control` には、つながった ``GlassesControl`` を渡します（<doc:ControllingGlasses>）。

``TrackedHand/pinchPoint`` は、つまんだときに指の先が合う場所です。手のひらに対して決まった場所なので、つまむときに指を動かしても、印は動きません。

板に置く `Button` の動きと、大きさの目安は、<doc:PointingWithPhone> と同じです。

## 板をつまんで動かす

上の例の `follow(_:)` を次のものに替え、ファイルの先頭に `import simd` を足すと、板をつまんでいる間、板が手と一緒に動きます。目からの距離は変わりません。

```swift
/// つまみ始めたときの、手の方向と板の場所です。
@ObservationIgnored private var grip: (direction: SIMD3<Float>, place: SIMD3<Float>)?

private func follow(_ hand: TrackedHand?) {
    defer { wasPinching = hand?.isPinching }
    // 指を開いたときと、手を見失ったときに放します。
    guard let hand, hand.isPinching else {
        grip = nil
        return
    }
    let direction = simd_normalize(hand.pinchPoint)
    if let grip {
        do {
            try panel.move(to: simd_quatf(from: grip.direction, to: direction).act(grip.place))
        } catch {
            print("板を動かせません：\(error)")
        }
    } else if wasPinching == false, pointer?.target?.panel === panel, pointer?.press() == false {
        // ボタンのないところをつまんだときだけ、板を動かします。
        grip = (direction, panel.position)
    }
}
```

## 頭の向きで指し、つまんで押す

手を顔の前に上げ続けると、疲れます。頭の向きで指すと、手は、つまむときだけ上げれば済みます。最初の例の `pointer` を、次のものに替えます。

```swift
pointer = GlassesPointer { [head] interval in head.pose(predicting: interval)?.direction }
```

## 関節の場所を使う

次の例では、左手の甲の上に、小さな板 `menu` を出します。

```swift
let tracker = HandTracker(camera: camera) { [menu] hands in
    guard let hand = hands.left else { return }
    do {
        try menu.move(to: hand.position(of: .palm) + hand.orientation(of: .palm).act([0, 0.06, 0]))
    } catch {
        print("板を動かせません：\(error)")
    }
}
```

関節の向きは、指の先がZの逆、手の甲と爪の側がYです。``HandJoint`` の26か所は、OpenXRと、UnityのXR Handsの関節と同じです。

- 手のように近いものに重ねるときは、左右の目に別の画像を見せます（<doc:DrawingInSpace>）。両目に同じ画像を見せると、近いものほど、重ねる位置がずれます。
- 場所と向きは、SceneKitやRealityKitの物体にも、そのまま渡せます。手の知らせは内部のキューから届くので、物体は、メインスレッドで動かしてください。

## 手の長さを合わせる

手までの距離は、映像に写った大きさと、手の長さから求めます。`handLength` に、手のひらに近い手首のしわから、中指の先までの長さを渡します。

```swift
let tracker = try HandTracker(camera: camera, handLength: 0.169)
```

使えるのは、10〜25 cmです。その外の長さを渡すと、``HandTrackerError/invalidHandLength(_:)`` を投げます。

省くと、[日本人の成人の平均](https://www.airc.aist.go.jp/dhrt/hand/data/list.html)の17.8 cmとします。手の長さが1割違うと、距離も約1割違います。指す方向は、ほとんど変わりません。

## 見つけやすい手の見せ方

手の3Dモデルを、いろいろな傾きで描いた静止画で、手が見つかった割合です。実機では確かめていません。

| 手の形 | 甲を見せたとき | 手のひらを見せたとき |
| --- | --- | --- |
| 開いた手 | 88% | 91% |
| 力を抜いた手 | 82% | 99% |
| つまんだ手 | 82% | 98% |
| 人差し指だけを伸ばした手 | 64% | 98% |
| にぎった手 | 46% | 98% |

同じ3Dモデルを、肩とひじと手首の動く範囲で動かし、つまむ・離すを繰り返した映像では、次のようになりました。

| 項目 | 甲を見せたとき | 手のひらを見せたとき |
| --- | --- | --- |
| 手が見つかったコマ | 99% | 98% |
| 左右が合っていたコマ | 100% | 98% |
| 分かったつまむ動き | 96% | 94% |
| つまんだと知らせたうち、指が2.5 cm以上開いていたもの | 1% | 10% |

利用者には、次のように案内します。

- 手は、顔の正面の少し下に、カメラから30〜50 cm離して出します。カメラに写るのは、40 cm先で、目の高さから約23 cm下までです。
- 指の先は、上に向けます。奥へ倒すほど、見つかりにくくなります。
- つまむときは、手の甲を顔に向けます。手のひらを見せると、開いている指を、つまんだとみなしやすくなります。
- 両手の間は、10 cmより空けます。近づくと、片方を見失いやすくなります。

## 見失ったとき

手が写らなくなると、0.3秒の間は最後の場所を知らせ続け、その後は `nil` になります。映像が途切れたときも同じです。どちらの手も見えない間は、知らせが届きません。

映像を調べられなくなると、Visionが報告した理由が ``TrackedHands/failure`` に入ります。どちらの手も見えない間でも、調べられなくなったときと、また調べられるようになったときには、知らせが届きます。

つまんだまま見失うと、指を離したことは分かりません。つまんでいる間だけ続ける動きは、板を動かす例のように、`nil` になったときにも終わらせてください。

## シミュレータで試す

シミュレータでは、映像の中の手が見つかりません。印の出方と、ボタンを押したときの動きは、決めた方向を渡して確かめます（<doc:PointingWithPhone#シミュレータで試す>）。

## 制約

- 1台のカメラの映像から求めるため、手までの距離は目安です。指で板に触れたかどうかの判定には、向きません。
- 隠れた指の場所は、見えている指と、手の形から推定したものです。
- 左右は、見え方から推定します。見つけてから数コマの間と、手のひらを見せて指の先を体の外側へ傾けたときは、反対の手と取り違えることがあります。
- 開いている指を、つまんだとみなすこともあります。取り消せない操作には、確かめる手順を加えてください。
- 同時に見つける手は、2つまでです。約1.4 mより遠くに見える手は、利用者の手ではないとみなして使いません。それより近ければ、ほかの人の手を使うことがあります。
- アプリで、Visionの手の検出（`VNDetectHumanHandPoseRequest`）を同時に動かさないでください。画像の向きが違うと、誤りを知らせずに、どちらかが手を見つけなくなります。macOS 27.0で確認しました。
- 映像が届いて調べ終わるまでの分だけ、手より遅れて知らせます。届くのは、1秒に約30回です。
- 動きの判定は、つまむ動きだけです。ほかの動きは、関節の場所から判定してください。手の見た目の3Dモデルは、含めていません。
