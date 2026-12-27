# 画像を見つけて重ねる

ポスターやカードなどの画像をカメラの映像から見つけ、その場所と向きに合わせて、板や3Dの物体を重ねます。

## 概要

| 項目 | 内容 |
| --- | --- |
| 目的 | 画像の選び方と登録、見つけた場所に表示を重ねる手順を示します。 |
| 読む人 | 決まった印刷物に表示を合わせるアプリの開発者です。 |
| 範囲 | ``ImageTracker`` の使い方です。QRコードなど、ほかのものに重ねる方法は <doc:AligningWithCamera> に、板の作り方は <doc:ShowingPanels> に、3Dの物体の描き方は <doc:DrawingInSpace> に記載します。 |
| 関連文書 | ``ImageTracker``、``ReferenceImage``、<doc:AligningWithCamera>、<doc:ShowingPanels>、<doc:DrawingInSpace> |

印刷した画像と、その実物の幅を登録すると、``ImageTracker`` が、画像までの距離も含めて、場所と向きを求めます。止まっている画像も、手で動かしている画像も追えます。1Sに取り付けたEyeの映像と、頭の向きを使います。

## ポスターの横に説明を出す

次の例では、幅が42 cmのポスターを見つけると、右どなりに説明の板を出します。`poster` は、アセットカタログに入れた、ポスターと同じ画像です。`PosterGuide` は、画面を出す前に `try PosterGuide()` で作り、`PosterGuideView` に渡します。

```swift
import SwiftUI
import XrealEye

/// ポスターを見つけて、右どなりに説明の板を出します。
@MainActor @Observable
final class PosterGuide {
    private(set) var isFound = false
    private(set) var calibration = GlassesCalibration.typical
    @ObservationIgnored let head = HeadTracker { _ in }
    @ObservationIgnored let note: GlassesPanel
    @ObservationIgnored private var client: EyeStreamClient?

    init() throws {
        note = try GlassesPanel(position: .zero, width: 0.4) {
            Text("1926年に描かれました。")
                .font(.system(size: 28))
                .padding(30)
                .background(.black.opacity(0.6), in: .rect(cornerRadius: 20))
        }
    }

    /// メガネにつながってから呼びます。
    func start(_ control: GlassesControl) async throws {
        calibration = try await control.calibration()
        // Eyeを取り付けていなければ、カメラの値はありません。
        guard let camera = calibration.camera else { return }
        // 登録には時間がかかるため、画面の処理とは別の場所で行います。
        let poster = try await Task.detached {
            try ReferenceImage(name: "ポスター", image: UIImage(resource: .poster).cgImage!, width: 0.42)
        }.value
        let tracker = ImageTracker(images: [poster], camera: camera) { [weak self, note] result in
            do {
                if let found = result.image {
                    try note.move(to: found.position + found.orientation.act([found.width / 2 + 0.22, 0, 0]))
                    try note.turn(to: found.orientation)
                }
            } catch {
                print("説明を置けません：\(error)")
            }
            if let failure = result.failure { print("映像を調べられません：\(failure)") }
            DispatchQueue.main.async { self?.isFound = result.image != nil }
        }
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
}

struct PosterGuideView: View {
    let guide: PosterGuide

    var body: some View {
        Text(guide.isFound ? "見つけました" : "ポスターを見てください")
            .glassesScreen {
                GlassesSpaceView(
                    tracker: guide.head, calibration: guide.calibration, displayMode: .stereo,
                    panels: guide.isFound ? [guide.note] : [])
            }
    }
}
```

`control` には、つながった ``GlassesControl`` を渡します（<doc:ControllingGlasses>）。例では、近くのものに重ねるため、左右の目に別の画像を見せています。メガネの画面は、3Dに切り替えておきます（<doc:DrawingInSpace>）。両目に同じ画像を見せると、近いものほど、重ねる位置がずれます。

``TrackedImage`` の向きは、画像の右がX、上がY、表側の手前がZです。例の `note` は、この向きを使って、中心がポスターの右端から22 cm離れるように置いています。

## 3Dの物体を重ねる

場所と向きを、物体にそのまま渡します。次の例では、机に置いたカードの上に、SceneKitの物体を立てます。

```swift
func place(_ object: SCNNode, on card: TrackedImage) {
    object.simdPosition = card.position
    // 物体の上（Y）を、カードの表側の手前（Z）に向けます。
    object.simdOrientation = card.orientation * simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
}
```

画像を見つけた知らせは、内部のキューから届きます。SceneKitやRealityKitの物体は、メインスレッドで動かしてください。

## 画像を選ぶ

形や文字のはっきりした輪郭が、全体に散らばっている画像ほど、見つけやすくなります。

| 画像 | 見つかり方 |
| --- | --- |
| 図形、文字、写真が全体に散らばったもの。ポスターや本の表紙など | 向いています。 |
| 本文だけの紙、QRコード | 見つかります。 |
| 空や霧のように、なだらかに変わるところの多い写真 | 見つかりますが、向きが乱れることがあります。 |
| 白紙、図形が数個だけのもの、長さが幅の6倍を超える細長いもの | 登録できません。目印になる角が足りないためです。 |
| 同じ模様を何度も繰り返したもの、回してもほとんど同じに見えるもの | 登録できません。どこにどの向きで置かれているかが決まらないためです。 |

登録できない画像では、``ReferenceImageError/notDistinctive`` を投げます。

- 画像は、印刷したものと同じものを、余白を除いて渡します。透明なところは、白とみなします。
- 実物の幅は、定規で測って渡します。距離は幅から求めるため、幅が1割違うと、距離も1割違います。
- 光を反射しにくい紙に印刷し、平らに貼ります。反射して光ったところと、曲がったところは、模様が合いません。

## 見つけられる距離

合成した映像で、8割以上の回で見つかった距離です。実機では確かめていません。

| 見え方 | 画像の長いほうの長さに対する距離 | A4の紙（約30 cm）の場合 |
| --- | --- | --- |
| 傾きが45度まで | 約5倍まで | 約1.5 m |
| 傾きが60度 | 約2倍まで | 約0.6 m |
| 傾きが30度までで、半分が隠れている | 約2倍まで | 約0.6 m |

見つけた後は、傾きが45度までなら、約10倍（A4の紙で約3 m）離れるまで追い続けます。近いほうは、約半分（A4の紙で約15 cm）まで近づいても見つけます。それより近いと、画像がカメラの視野に収まらず、見つからないことが増えます。

## 見失ったとき

見失って0.5秒がたつと、``ImageTrackingResult/image`` が `nil` の結果を、1回知らせます。映像が途切れたときも同じです。その後も、映像を渡している間は探し続け、見つけると知らせます。

渡したコマを調べられなくなると、理由が ``ImageTrackingResult/failure`` に入った結果を知らせます。調べられない間は、画像が写っていないものとして扱います。また調べられるようになったときにも、知らせが届きます。

壁のポスターのように動かないものなら、見失った後も、最後の場所に出し続けられます。左右の向きは時間とともにずれるため、次に見つけたときに置き直します。

## 何枚も登録する

登録できる枚数に、上限はありません。増やすほど、見つけるまでの計算に時間がかかります。

- 同時に追うのは1枚です。追っている画像を見失うと、ほかの画像を探します。
- どの画像かは、``TrackedImage/name`` で見分けます。
- 枠が同じで、中の絵だけが違うカードなども見分けます。見分けるには、カードの幅の約4.5倍より近づきます。
- 追っている間に別の画像に置き替わると、次のコマから、替わった画像の名前で知らせます。
- 同じ画像を2か所に置くと、どちらを追うかは決まりません。

### XREAL Markersを使う

[XREAL Markers](https://docs.xreal.com/Image%20Tracking/Marker)は、公式のSDKのための、印刷して使う11種類のカードです。画像は、このパッケージに含めていません。使うときは、公式の印刷用のファイルから、六角形の部分を切り出して登録します。六角形の外側は、透明か白にします。

100%の大きさで印刷したカードの幅は、約10.8 cmです。11種類は枠が同じなので、見分けるには約50 cmより近づきます。

## シミュレータで試す

模擬のメガネの映像に画像を置くと、見つける動きと、重ねた表示を確かめられます（<doc:SimulatingGlasses#画像を現実に置く>）。

## 制約

- 頭の位置は追いません。頭が横や前後に動くと、次のコマを調べるまで、重ねた表示が頭と一緒に動きます。
- 手で動かしている画像では、映像が届いて調べ終わるまでの分だけ、表示が遅れて付いてきます。
- 速く動かして映像がぶれると、見失うことがあります。止まれば、また見つけます。
- 傾きが60度を超える画像を速く動かすと、数コマの間、向きを大きく取り違えることがあります。
- 曲がった面や、立体の模様は追えません。
