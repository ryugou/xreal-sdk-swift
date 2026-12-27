# 録画する

受信中の映像を、動画のファイルに書き込みます。音声を加えることと、画像を重ねることもできます。

## 概要

| 項目 | 内容 |
| --- | --- |
| 目的 | 録画の始め方と終え方、音声の加え方、画像の重ね方を示します。 |
| 読む人 | Eyeの映像を動画として残すアプリの開発者です。 |
| 範囲 | ファイルへの書き込みです。受信の始め方は <doc:GettingStarted> に記載します。 |
| 関連文書 | ``EyeRecorder``、``EyeRecordingResolution``、``EyeRecordingError``、<doc:StatesAndLimits> |

## 写真アプリに保存する

``EyeRecorder`` を作ると録画が始まり、``EyeRecorder/finish()`` で終わります。録画するだけでは受信を始めないため、先に映像を受信しておきます。

保存は利用側で行います。写真アプリに保存するときは、許可を求める理由を `Info.plist` に記載します。

```xml
<key>NSPhotoLibraryAddUsageDescription</key>
<string>録画した動画を保存します。</string>
```

```swift
import Photos
import SwiftUI
import XrealEye

struct EyeRecordButton: View {
    let client: EyeStreamClient
    @State private var recorder: EyeRecorder?
    @State private var message = ""

    var body: some View {
        VStack {
            if let recorder {
                Button("録画を終える") {
                    self.recorder = nil
                    Task { await save(recorder) }
                }
            } else {
                Button("録画する") { start() }
            }
            Text(message)
        }
    }

    private func start() {
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mp4")
        do {
            recorder = try EyeRecorder(client, to: url)
            message = "録画しています"
        } catch {
            message = "録画を始められませんでした：\(error)"
        }
    }

    private func save(_ recorder: EyeRecorder) async {
        do {
            try await recorder.finish()
            let url = recorder.url
            try await PHPhotoLibrary.shared().performChanges { @Sendable in
                let options = PHAssetResourceCreationOptions()
                options.shouldMoveFile = true
                PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: options)
            }
            message = "保存しました"
        } catch {
            message = "保存できませんでした：\(error)"
        }
    }
}
```

## 音声を加える

`includesAudio` を `true` にして録画を始め、``EyeRecorder/append(_:at:)`` に音声を渡します。マイクを使うときは、許可を求める理由も `Info.plist` に記載します。

```xml
<key>NSMicrophoneUsageDescription</key>
<string>録画に音声を加えます。</string>
```

```swift
import AVFoundation
import XrealEye

/// マイクの音声を録画に渡します。
@MainActor
final class EyeMicrophone {
    private let engine = AVAudioEngine()

    func start(for recorder: EyeRecorder) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, options: .mixWithOthers)
        try session.setActive(true)
        // 音声は画面とは別のスレッドで届くため、`@Sendable` を付けます。
        engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: nil) { @Sendable buffer, time in
            do {
                try recorder.append(buffer, at: time)
            } catch {
                print("この音声は書き込めません：\(error)")
            }
        }
        try engine.start()
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }
}
```

`AVAudioApplication.requestRecordPermission()` で許可を得てから始めます。録画を終えるときは、先にマイクを止めます。

- アプリの音声を加えるときは、再生に使う `AVAudioEngine` の `mainMixerNode` に、同じように `installTap` を付けます。
- マイクとアプリの音声を両方加えるときは、`AVAudioMixerNode` で1つに混ぜてから渡します。別々に渡すと、同じ時刻の音声が重なり、正しく書き込めません。
- イヤホンの抜き差しなどで `AVAudioEngine` が止まったときは、`AVAudioEngineConfigurationChange` の通知を受けて始め直します。音声の形式が変わっても、同じ録画に続けて書き込めます。

## 画像を重ねる

`compose` で、書き込む画像をコマごとに作ります。映像の画像と、元の ``EyeFrame`` を受け取り、同じ大きさの画像を返します。原点は左下です。

```swift
let recorder = try EyeRecorder(client, to: url) { camera, _ in
    overlay.composited(over: camera)
}
```

`overlay` は、重ねる `CIImage` です。受け取った画像を使わずに返すと、仮想の映像だけの動画になります。メガネに出しているものを重ねる方法は <doc:RecordingFirstPersonView> に、ほかのものを現実の場所に合わせて重ねる方法は <doc:AligningWithCamera> に記載します。

## 動画の内容

| 項目 | 内容 |
| --- | --- |
| 形式 | MP4です。映像はH.264、音声はAAC（48 kHz、2チャンネル）です。 |
| 大きさ | ``EyeRecordingResolution`` で、1280×720、960×540、640×360から選びます。指定しなければ1280×720です。 |
| 時刻 | 映像が届いた時刻に合わせます。書き込みが追いつかないときは、古いコマから捨てます。 |
| 映像が途切れている間 | 直前のコマが続きます。音声は書き込み続けます。 |
| 音声が途切れている間 | 無音になります。続きは、届いた時刻に合わせて聞こえます。長く途切れると、続きの始めも無音になります。10分の途切れでは、約5秒でした（M4のMacでの測定です）。 |
| 向き | 補正しません。 |
| 長さ | 上限はありません。空き容量は利用側で確かめます。 |

## 録画に失敗したとき

始められなかった理由は ``EyeRecorder/init(_:to:resolution:includesAudio:compose:)`` が、途中で書き込めなくなった理由は ``EyeRecorder/finish()`` が、``EyeRecordingError`` で返します。`compose` が誤りを投げたときと、返した画像を描けないときも、そこで書き込みをやめ、``EyeRecorder/finish()`` が理由を返します。

途中で書き込めなくなったファイルは再生できないため、``EyeRecorder`` が消します。消せなかったときは、両方の理由を付けた ``EyeRecordingError/unfinishedFileRemains(writing:removal:)`` を返すので、``EyeRecorder/url`` のファイルを利用側で消してください。

書き込めない音声を渡すと、``EyeRecorder/append(_:at:)`` が理由を返します。その音声だけを飛ばし、録画は続きます。

録画中にアプリが背面に移ると、書き込みに失敗することがあります。背面に移る前に ``EyeRecorder/finish()`` を呼んでください。
