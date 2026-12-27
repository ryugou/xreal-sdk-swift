# ``XrealEye``

iOSアプリで、XREAL 1Sに取り付けたXREAL Eyeのカラー映像と、頭の向きを受け取り、メガネを操作します。

## 概要

| 項目 | 内容 |
| --- | --- |
| 目的 | できることと、各ページへの入口を示します。 |
| 読む人 | iOSアプリで1SとEyeを使いたい開発者です。 |
| 範囲 | 特徴と案内です。手順と制約は各ページに記載します。 |
| 関連文書 | <doc:GettingStarted>、<doc:StatesAndLimits>、[ソースコード](https://github.com/ryugou/xreal-sdk-swift) |

`XrealEye` は、USB-Cケーブルでつないだ1Sと通信するSwiftのライブラリです。Unityは使いません。

- 映像の開始と停止を求め、メガネが停止を受け付けたかどうかまで知らせます。
- 映像が途切れると、理由を知らせて自動で接続し直します。
- HEVCの映像を復号し、コマを `CVPixelBuffer` で渡します。
- 受信中の映像を表示する、SwiftUIの部品があります。
- 受信中のコマを、撮影の日時の入った写真にします。
- 受信中の映像を、音声や重ねた画像と一緒に動画へ録画できます。
- メガネに出しているものをカメラの映像に重ね、使う人に見えている様子を録画できます。
- 頭の向きを追い、いつでも正面を合わせ直せます。
- カメラと左右の目の位置と視野を読み取り、現実の場所に合わせて物体を重ねられます。
- 頭の正面にあるものを、見続けて選べます。
- iPhoneの画面とは別の表示を、メガネの画面に出せます。
- 左右の目に別の画像を出し、3Dの物体を立体で見せられます。描いた後に頭が動いた分は、画面に出す直前に補正します。
- 動画、カメラの映像、SwiftUIの表示を映した板を、空間か頭に固定してメガネに出せます。
- 描く時間と、画面の更新に間に合わなかった回数を計測できます。
- 登録した画像を映像から見つけ、その場所と向きに合わせて、板や3Dの物体を重ねられます。
- iPhoneを向けた先に印を出し、板のボタンや3Dの物体を選べます。
- 手の関節の場所と、つまむ動きを映像から求め、手で板のボタンを押したり、板を動かしたりできます。
- メガネの版を読み取り、明るさなどを変え、ボタンや温度の知らせを受け取ります。
- 途切れたことや、iPhoneの電池と温度の問題を画面に出す、SwiftUIの部品があります。
- 模擬のメガネをアプリの中で動かし、1SとEyeがなくても、アプリの動きを試せます。
- アプリのログを、起動するたびに新しいファイルに残し、メガネをつないで使っていたときの問題を、後から調べられます。
- 外部のパッケージに依存しません。

アプリの状態に合わせた開始と停止は、利用側で行います。公式のSDKにある機能のうち、どれを使えるかは <doc:UnitySDKComparison> に示します。

> Important: XREAL社が提供または承認したものではない、非公式のライブラリです。公開されていない通信の仕組みを使うため、メガネのソフトウェアの更新で動かなくなることがあります。

## Topics

### 使い始める

- <doc:GettingStarted>
- <doc:StatesAndLimits>

### メガネがないときの確認

- <doc:SimulatingGlasses>
- ``GlassesSimulator``
- ``GlassesSimulatorError``
- ``GlassesSimulatorView``
- ``SimulatedPicture``

### 受信

- ``EyeStreamClient``
- ``EyeStreamEvent``
- ``EyeStreamPhase``
- ``EyeFrame``
- <doc:TakingPhotos>
- ``EyePhotoFormat``
- ``EyePhotoError``

### 録画

- <doc:RecordingVideo>
- ``EyeRecorder``
- ``EyeRecordingResolution``
- ``EyeRecordingError``
- <doc:RecordingFirstPersonView>
- ``FirstPersonComposer``
- ``FirstPersonComposerError``

### 表示

- ``EyePreview``
- <doc:ShowingOnGlasses>
- <doc:DrawingInSpace>
- <doc:ShowingPanels>
- ``GlassesSpaceView``
- ``GlassesSpaceFrame``
- ``GlassesSpaceMetrics``
- ``GlassesPanel``
- ``GlassesPanelError``

### 頭の向き

- <doc:TrackingHead>
- <doc:SelectingByGaze>
- ``HeadTracker``
- ``HeadTrackingMode``
- ``HeadTrackingPhase``
- ``HeadPose``
- ``GazeSelector``
- ``GazeSelectorError``

### iPhoneでの操作

- <doc:PointingWithPhone>
- ``PhoneTracker``
- ``PhonePose``
- ``GlassesPointer``
- ``GlassesPointerError``

### 手での操作

- <doc:TrackingHands>
- ``HandTracker``
- ``TrackedHands``
- ``TrackedHand``
- ``HandJoint``
- ``HandTrackerError``

### 位置合わせ

- <doc:AligningWithCamera>
- ``GlassesCalibration``
- ``GlassesViewpoint``

### 画像の追跡

- <doc:TrackingImages>
- ``ImageTracker``
- ``ImageTrackingResult``
- ``TrackedImage``
- ``ReferenceImage``
- ``ReferenceImageError``

### メガネの操作

- <doc:ControllingGlasses>
- ``GlassesControl``
- ``GlassesEvent``
- ``GlassesControlPhase``
- ``GlassesButton``
- ``GlassesDimming``
- ``GlassesDisplayMode``
- ``GlassesControlError``

### 利用者への知らせ

- <doc:ShowingNotices>
- ``GlassesNoticeList``
- ``GlassesNotice``

### ログの保存

- <doc:SavingLogs>
- ``LogRecorder``
- ``LogRecorderError``

### 途切れた理由

- ``EyeInterruption``
- ``GlassesInterruption``
- ``EyeChannel``
- ``EyeLink``
- ``EyeConnectionFailure``
- ``EyeVideoIssue``

### 停止の結果

- ``EyeStopResult``
- ``EyeStopFailure``

### 背景

- <doc:UnitySDKComparison>
- <doc:Protocol>
- <doc:LicenseAndSources>
