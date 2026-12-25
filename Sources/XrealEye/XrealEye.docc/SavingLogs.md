# ログをファイルに残す

アプリのログを、起動するたびに新しいファイルに残し、メガネをつないで使っていたときの問題を、後から調べます。

## 概要

| 項目 | 内容 |
| --- | --- |
| 目的 | ログの残し方、ファイルの渡し方、このパッケージが出すログを示します。 |
| 読む人 | 試用で起きた問題を調べる開発者です。 |
| 範囲 | ``LogRecorder`` の使い方と、ログの読み方です。状態と、途切れた理由の意味は <doc:StatesAndLimits> に記載します。 |
| 関連文書 | ``LogRecorder``、<doc:StatesAndLimits>、<doc:GettingStarted> |

1SをつなぐとiPhoneの端子がふさがるため、Macと有線でつないでログを見ることはできません。``LogRecorder`` は、ログをiPhoneの中のファイルに残します。メガネを外してから取り出し、何が起きていたかを調べます。

## 起動のときに始める

アプリの起動のときに、``LogRecorder/start(fileLimit:)`` を呼びます。

```swift
import SwiftUI
import XrealEye

@main
struct YourApp: App {
    /// 始められなければ、その理由です。
    private let logs: Result<LogRecorder, any Error>

    init() {
        logs = Result {
            let logs = LogRecorder()
            try logs.start()
            return logs
        }
    }

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                EyeCameraView()
                    .toolbar {
                        NavigationLink("ログ") {
                            switch logs {
                            case .success(let logs): LogFilesView(logs: logs)
                            case .failure(let error): Text(verbatim: "ログを残せません：\(error)")
                            }
                        }
                    }
            }
        }
    }
}
```

`EyeCameraView` は、<doc:GettingStarted> の例で作るビューです。`LogFilesView` は、次の節で作ります。

起動するたびに、始めた時刻を名前に入れたファイルを、1つ作ります。始める前に出ていたログも、起動までさかのぼって書きます。その後は、10秒ごとと、アプリが背面に移るとき、終わるときに書き足します。

残すのは、新しいほうから10個です。始めるたびに、新しいファイルを作ってから、それより古いものを消します。数は `fileLimit` で変えられます。置き場所はアプリのキャッシュのフォルダなので、iPhoneの空き容量が足りなくなると、iOSが消すことがあります。

途中で残すのをやめるには、``LogRecorder/stop()`` を呼びます。残りのログを書いてから終えます。空き容量が足りないなどの理由で書けなければ、その理由を投げます。

書き足すたびに、システムがログを読むために、CPUを約0.5秒使います（M4のMacで動く、iOS 27.3のシミュレータでの測定です）。10秒ごとなので、1つのコアの約5%にあたります。開発中や、試用する人に配るアプリだけで使ってください。

## ファイルを渡す

### 共有シートで渡す

``LogRecorder/files`` で、残っているファイルを新しい順に受け取り、`ShareLink` で渡します。先に ``LogRecorder/save()`` を呼ぶと、直前までのログも入ります。

```swift
import SwiftUI
import XrealEye

struct LogFilesView: View {
    let logs: LogRecorder
    @State private var files: [URL] = []
    @State private var message = "直前までのログを書いています"

    var body: some View {
        List {
            Section(message) {
                ForEach(files, id: \.self) { file in
                    ShareLink(file.lastPathComponent, item: file)
                }
            }
        }
        .task {
            do {
                files = try logs.files
                try await logs.save()
                message = "直前までのログが入っています"
            } catch {
                message = "ログを書けませんでした：\(error)"
            }
        }
    }
}
```

### 「ファイル」アプリから開く

``LogRecorder/init(folder:)`` で、置き場所を変えられます。アプリのDocumentsフォルダに置くと、iOSに消されず、「ファイル」アプリと、MacのFinderから取り出せます。

```swift
let logs = try LogRecorder(folder: .documentsDirectory.appending(path: "Logs"))
```

`Info.plist` に、次の2つを加えます。Documentsフォルダにある、ほかのファイルも見えるようになります。

```xml
<key>UIFileSharingEnabled</key>
<true/>
<key>LSSupportsOpeningDocumentsInPlace</key>
<true/>
```

> Important: ファイルには、アプリとiOSの仕組みが出したログが、そのまま入ります。人に渡す前に、個人の情報が入っていないことを確かめてください。

## ファイルを読む

先頭の2行は、アプリと機器です。その後は、1行に1つずつ、時刻、出した所、段階、本文の順に並びます。改行のある本文は、続きの行を字下げします。書き足した境目では、時刻が少し前後することがあります。

```
アプリ：dev.example.YourApp 1.0（1）
機器：iPhone18,2、Version 27.3 (Build 24C64)
2026-12-25T10:21:09.214+09:00 XrealEye:EyeStreamClient NOTICE: phase changed phase=connecting
2026-12-25T10:21:09.217+09:00 XrealEye:EyeStreamClient NOTICE: connecting link=ncm failures=0
2026-12-25T10:21:09.229+09:00 XrealEye:EyeStreamClient NOTICE: phase changed phase=awaitingVideo
2026-12-25T10:21:10.586+09:00 XrealEye:EyeStreamClient NOTICE: phase changed phase=live
2026-12-25T10:34:52.318+09:00 XrealEye:EyeStreamClient ERROR: failed to receive video: disconnected(EyeChannel.video, nil)
2026-12-25T10:34:53.321+09:00 XrealEye:EyeStreamClient ERROR: failed to receive video: glassesNotFound
```

途切れた理由は、このパッケージの型の名前のまま出ます。この例では、まず映像の接続が切れ（``EyeInterruption/disconnected(_:_:)``）、つなぎ直そうとして、メガネが見つかりませんでした（``EyeInterruption/glassesNotFound``）。

### このパッケージが出すログ

出した所は `XrealEye:` で始まり、次の名前が続きます。``LogRecorder`` を使わなくても出るため、Xcodeと、Macの「コンソール」アプリでも見られます。

起きたことは、段階が `NOTICE` で、値を `名前=値` の形で付けます。

| 出した所 | 本文 | 起きたこと |
| --- | --- | --- |
| `EyeStreamClient`、`HeadTracker`、`GlassesControl` | `connecting link=… failures=…` | つなぎ始めました。`link` は有線の経路（`ncm` か `ecm`）、`failures` は続けて失敗した回数です。 |
| `EyeStreamClient`、`HeadTracker`、`GlassesControl` | `phase changed phase=…` | 状態が変わりました。 |
| `EyeStreamClient` | `stopped result=…` | 受信を止めました。 |
| `GlassesControl` | `connected version=…` | メガネが応答しました。`version` は、メガネのソフトウェアの版です。 |
| `GlassesControl` | `answered command=…` | 情報を読み取ったか、設定を変えました。 |
| `GlassesControl` | `received event=…` | ボタン、温度、画面の信号の知らせが届きました。 |
| `EyeRecorder` | `recording started`、`recording finished` | 録画を始め、終えました。 |
| `EyeRecorder` | `recording discarded` | 録画を終えずに手放したため、途中までのファイルを消しました。 |
| `glassesScreen` | `screen opened width=… height=…`、`screen closed` | メガネの画面への表示を始め、終えました。大きさの単位は画素です。 |
| `GlassesSimulator` | `started`、`stopped` | 模擬のメガネを始め、終えました。 |

できなかったことは、段階が `ERROR` で、`failed to` の後に、しようとしたことと、理由が続きます。システムが報告した理由は、`NSCocoaErrorDomain 640` のように、領域と番号で出します。

| 出した所 | 本文 | できなかったこと |
| --- | --- | --- |
| `EyeStreamClient` | `failed to receive video: …` | 映像が途切れました。 |
| `EyeStreamClient` | `failed to keep control connection: …` | 映像の開始と停止を求める接続が、受信中に切れました。映像の受信は続け、止めるときにつなぎ直します。 |
| `EyeStreamClient` | `failed to stop glasses: …` | 受信は止めましたが、メガネの停止を確かめられませんでした。 |
| `HeadTracker` | `failed to track head: …` | 頭の向きの追跡が途切れました。 |
| `GlassesControl` | `failed to reach glasses: …` | メガネの操作が途切れました。 |
| `GlassesControl` | `failed to request …: …` | 情報の読み取りか、設定の変更ができませんでした。 |
| `EyeRecorder` | `failed to record: …`、`failed to write recording: …` | 録画できませんでした。 |
| `EyeRecorder` | `failed to remove unfinished recording: …` | 途中までのファイルを消せませんでした。 |
| `GlassesSpaceView` | `failed to prepare drawing: …` | 描く用意ができず、メガネに何も出しません。 |
| `GlassesSimulator` | `failed to prepare drawing: …`、`failed to listen: …` | 模擬のメガネを始められませんでした。続けて `stopped` が出ます。 |
| `GlassesSimulator` | `failed to listen again: …` | アプリが前面に戻ったときに、模擬のメガネが接続を受け付け直せませんでした。 |
| `LogRecorder` | `failed to write log: …` | ログを書き足せませんでした。次のときに、同じところから書きます。 |

次のものは、くり返し行うことなので、続けて失敗する間は、最初の1回だけ出します。

| 出した所 | 本文 | できなかったこと |
| --- | --- | --- |
| `GlassesSpaceView` | `failed to prepare frame: …` | 描く先を用意できず、3Dの物体を描けません。 |
| `GlassesSpaceView` | `failed to show frame: …` | GPUが失敗し、メガネの画面を更新できません。 |
| `GlassesPanel` | `failed to show picture: …` | 板の画像を入れ替えられず、前の画像を出し続けます。 |
| `GlassesPanel` | `failed to draw content: …` | 板に映すSwiftUIの表示を描けず、前の画像を出し続けます。 |
| `GlassesPointer` | `failed to find direction: …` | 渡された方向が、方向にならない値でした。指していないものとします。 |
| `GlassesPointer` | `failed to draw mark: …` | 指した先の印を描けず、出しません。 |
| `GlassesSimulator` | `failed to draw video: …` | 模擬のメガネの映像を描けず、コマを飛ばします。 |

メガネの個体の番号、校正値、ファイルの場所は出しません。

### アプリが出すログ

`Logger` と `NSLog` で出したものが入ります。文字列の値は、何も指定しなければ[伏せて記録される](https://developer.apple.com/documentation/os/logger)ため、`<private>` としか残らないことがあります。後から読みたい値には、`Logger` で `privacy: .public` を付けます。iOSシミュレータでは伏せられないため、付け忘れに注意してください。

```swift
import OSLog

let log = Logger(subsystem: "dev.example.YourApp", category: "Guide")

func startGuide(_ name: String) {
    log.notice("案内を始めました：\(name, privacy: .public)")
}
```

## ファイルに残らないもの

- `print` の出力と、`debug` の段階のログ。
- `info` の段階のログの一部。iOSがすぐに忘れるため、CPUが混み合って書き足すのが遅れると、抜けることがあります。後から読みたいものは、`notice` 以上の段階で出します。
- アプリが異常終了したときの、最後に書き足した後のログ。直前の十数秒ほどです。ほかの処理でCPUが混み合っていると、さらに長くなります。
- アプリが背面に移った後に出て、前面に戻る前に、iOSがアプリを終わらせたときのログ。受信を止めた結果を残すには、結果を受け取ってから ``LogRecorder/save()`` を呼び、その後で [`endBackgroundTask(_:)`](https://developer.apple.com/documentation/uikit/uiapplication/endbackgroundtask(_:)) を呼びます。

`Logger` で出したもののうち、段階が `notice` 以上のものは、iOSもしばらく保存しています。異常終了の直前を調べるには、メガネを外してiPhoneをMacにつなぎ、「ターミナル」で次のように取り出します。作られたファイルは「コンソール」アプリで開けます。

```
sudo log collect --device --last 1h --output ~/Desktop/iphone.logarchive
```
