# 写真を撮る

受信中の映像から1コマを取り出し、写真のファイルにします。

## 概要

| 項目 | 内容 |
| --- | --- |
| 目的 | 撮影から保存までの手順と、写真の内容を示します。 |
| 読む人 | Eyeの映像を写真として残すアプリの開発者です。 |
| 範囲 | コマの取り出しと、写真への変換です。受信の始め方は <doc:GettingStarted> に記載します。 |
| 関連文書 | ``EyeStreamClient/latestFrame``、``EyeFrame/photo(as:)``、<doc:StatesAndLimits> |

## 写真アプリに保存する

``EyeStreamClient/latestFrame`` で受信中の最新のコマを取り出し、``EyeFrame/photo(as:)`` で写真のデータにします。受信中でないときはコマを取り出せないため、途切れる前の古い映像を撮ることはありません。

保存は利用側で行います。写真アプリに保存するときは、許可を求める理由を `Info.plist` に記載します。

```xml
<key>NSPhotoLibraryAddUsageDescription</key>
<string>撮影した写真を保存します。</string>
```

```swift
import Photos
import SwiftUI
import XrealEye

struct EyePhotoButton: View {
    let client: EyeStreamClient
    @State private var message = ""

    var body: some View {
        VStack {
            Button("撮る") {
                Task { await takePhoto() }
            }
            Text(message)
        }
    }

    private func takePhoto() async {
        guard let frame = client.latestFrame else {
            message = "映像を受信していません"
            return
        }
        // 変換には時間がかかるため、画面とは別の場所で動かします。
        let saving = Task.detached {
            let photo = try frame.photo(as: .heic(quality: 0.9))
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: photo, options: nil)
            }
        }
        do {
            try await saving.value
            message = "保存しました"
        } catch {
            message = "保存できませんでした：\(error)"
        }
    }
}
```

## 写真の内容

| 項目 | 内容 |
| --- | --- |
| 形式 | ``EyePhotoFormat`` で、JPEG、HEIC、PNGから選びます。指定しなければ、画質0.9のJPEGです。 |
| 大きさ | 受け取ったコマと同じです。 |
| 撮影の日時 | 映像のデータを受け取った時刻です。機器の時計の時刻と、協定世界時との差を書き込みます。 |
| 向き | 補正しません。 |
| 位置情報、機種名 | 書き込みません。 |

変換できなかったときは、理由を ``EyePhotoError`` で返します。
