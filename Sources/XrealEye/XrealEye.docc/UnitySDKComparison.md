# Unity版SDKとの機能差

公式のXREAL SDK for Unityにある機能ごとに、このパッケージで使えるかどうかを示します。

## 概要

| 項目 | 内容 |
| --- | --- |
| 目的 | Unity版の機能が必要かどうかを、導入前に判断できるようにします。 |
| 読む人 | Unity版とこのパッケージのどちらを使うか検討する開発者です。 |
| 範囲 | 公式の文書に記載された機能との比較です。Unity版の使い方は扱いません。 |
| 関連文書 | <doc:StatesAndLimits>、[XREAL SDKの公式文書](https://docs.xreal.com/) |

比較には、2026年12月22日に確認した公式の文書（版3.1.0）を使いました。Unity版は、AndroidのスマートフォンとBeam Proを主な対象とします。機能が使えるかどうかは、メガネの機種によって異なります。機種ごとの対応は、公式の[互換性の一覧](https://docs.xreal.com/XREALDevices/Compatibility)で確かめてください。

## 機能ごとの対応

使えない機能は、[順番を決めて実装しています](https://github.com/ryugou/xreal-sdk-swift/issues/7)。使える機能でも、実機で確かめていないものがあります。確認の状況は <doc:StatesAndLimits> に記載します。

### カメラ

| 機能 | Unity版 | このパッケージ |
| --- | --- | --- |
| [RGBカメラの画像の取得](https://docs.xreal.com/Camera/Access%20RGB%20Camera) | YUV_420_888の画像を、Y・U・Vのテクスチャとして取得します。 | 使えます。BGRAの `CVPixelBuffer` を ``EyeStreamClient`` から受け取ります。 |
| [録画](https://docs.xreal.com/Camera/Access%20RGB%20Camera) | カメラの映像、仮想の映像、または両方の合成を、3段階の解像度で録画します。アプリの音声とマイクの音声、片側または両側の撮影、緑の背景も選べます。 | 使えます。受信中の映像を、3段階の大きさの動画に書き込みます（<doc:RecordingVideo>）。メガネに出しているものは ``FirstPersonComposer`` で重ねます（<doc:RecordingFirstPersonView>）。ほかの仮想の映像と、加える音声は、利用側で用意します。片側と両側の選択はありません。 |
| [カメラに合わせた位置合わせ](https://docs.xreal.com/Camera/Recorder) | カメラの内部・外部パラメーターを使い、仮想の物体を現実の映像に重ねます。 | 使えます。``GlassesControl/calibration()`` で、カメラと左右の目の位置、向き、視野を読み取り、重ねる位置を計算します（<doc:AligningWithCamera>）。描画は利用側で行います。 |
| [写真の撮影](https://docs.xreal.com/Sample%20Code) | カメラの映像を写真として保存します。 | 使えます。受信中のコマを、写真のデータにします（<doc:TakingPhotos>）。写真アプリなどへの保存は、利用側で行います。 |
| [一人称映像の録画と配信](https://docs.xreal.com/Tools/First%20Person%20View) | 装着者から見た映像を録画し、同じネットワークのPCへ配信します。 | 一部を使えます。``FirstPersonComposer`` が、メガネに出している3Dの物体と板をカメラの映像に重ね、動画に残します（<doc:RecordingFirstPersonView>）。配信はできません。 |
| [プレビュー](https://docs.xreal.com/Camera/Access%20RGB%20Camera) | 録画する映像を、その場で確認します。開発中の確認に使います。 | 使えます。受信中の映像を ``EyePreview`` で表示します。 |

カメラの対象は、Unity版もこのパッケージも、Oneシリーズに取り付けるEyeです。このパッケージは、そのうち1Sだけを対象とします。

### 空間の認識

| 機能 | Unity版 | このパッケージ |
| --- | --- | --- |
| [頭の動きの追跡](https://docs.xreal.com/Getting%20Started%20with%20XREAL%20SDK) | 6DoF、3DoF、0DoF、揺れを抑えた0DoFを切り替えます。Oneシリーズの6DoFには、[Eyeが必要](https://docs.xreal.com/Release%20Note/XREAL%20SDK%203.1.0)です。 | 一部を使えます。``HeadTracker`` で、3DoF、0DoF、揺れを抑えた0DoFを切り替えます。頭の位置を追う6DoFは使えません。 |
| [原点の合わせ直し](https://docs.xreal.com/Camera/Camera) | いまの頭の位置と向きを、仮想空間の原点にします。 | 使えます。``HeadTracker/recenter(keepsHorizon:)`` で、いまの頭の向きを正面にします。位置は扱いません。 |
| [平面の検出](https://docs.xreal.com/Plane%20Detection) | 床や机、壁などの水平・垂直の面を見つけて追跡します。 | 使えません。 |
| [画像の追跡](https://docs.xreal.com/Image%20Tracking/intro) | 登録した画像を見つけて追跡します。専用カードの[XREAL Markers](https://docs.xreal.com/Image%20Tracking/Marker)にも対応します。 | 使えます。``ImageTracker`` が、登録した画像の場所と向きを求めます（<doc:TrackingImages>）。同時に追うのは、Unity版と同じ1枚です。XREAL Markersの画像は含めていないため、使うときは利用側で登録します。 |
| [深度メッシュ](https://docs.xreal.com/Depth%20Mesh/NormalMesh) | 周囲の形を3Dメッシュにし、遮蔽や衝突の判定に使います。 | 使えません。 |
| [メッシュの分類](https://docs.xreal.com/Depth%20Mesh/MeshClassification) | メッシュを、壁、床、天井、机などの10種類に分けます。 | 使えません。 |
| [空間アンカー](https://docs.xreal.com/Spatial%20Anchor/Anchors) | 現実の位置に仮想の物体を固定し、保存と読み込みをします。周囲の読み取りの品質も示します。 | 使えません。 |

### 入力と通知

| 機能 | Unity版 | このパッケージ |
| --- | --- | --- |
| [ハンドトラッキング](https://docs.xreal.com/Input%20and%20Interactions/Hand%20Tracking) | 両手の[26か所の関節](https://docs.xreal.com/Release%20Note/XREAL%20SDK%203.0.0)を追跡し、手で操作します。 | 一部を使えます。``HandTracker`` が、両手の26か所の関節とつまむ動きを求めます。``GlassesPointer`` と組み合わせて、手で指した板のボタンを押します（<doc:TrackingHands>）。指で触れて押す操作と、手の見た目の3Dモデルはありません。 |
| [スマートフォンのコントローラー](https://docs.xreal.com/Input%20and%20Interactions/Controller) | スマートフォンを3DoFのコントローラーとして使い、画面の操作部品も変更します。 | 使えます。``PhoneTracker`` がiPhoneの向きを追い、``GlassesPointer`` が指した先に印を出して、板のボタンを押します（<doc:PointingWithPhone>）。画面の操作部品は、利用側で作ります。 |
| [視線の入力](https://docs.xreal.com/Input%20and%20Interactions/Gaze) | 視線の先にある画面の部品や物体を選びます。 | 使えます。頭の正面にあるものを見続けると、``GazeSelector`` が選ばれたものを返します。 |
| [状態の通知](https://docs.xreal.com/Input%20and%20Interactions/Notification%20popup) | 電池の残量、温度、追跡の状態、システムのエラーを表示します。 | 使えます。``GlassesNoticeList`` で、接続の途切れと、iPhoneの電池と温度の問題を画面に出します（<doc:ShowingNotices>）。文言は利用側で用意します。 |
| [MRTK3との連携](https://docs.xreal.com/MRTK3_Integration) | Mixed Reality Toolkit 3の操作部品を使います。 | 使えません。 |

### 表示

| 機能 | Unity版 | このパッケージ |
| --- | --- | --- |
| [立体表示](https://docs.xreal.com/Rendering/Single%20Pass%20Stereo%20Rendering) | 左右の目の映像を描き、メガネに表示します。 | 使えます。``GlassesSpaceView`` が、目ごとの視点と頭の姿勢を渡し、描いた画像を左右に並べて出します（<doc:DrawingInSpace>）。描画は、SceneKit、RealityKit、Metalなどで利用側が行います。 |
| [表示の安定化](https://docs.xreal.com/Rendering/Warping) | 頭の動きに合わせて、表示の直前に映像を補正します。 | 使えます。``GlassesSpaceView`` が、描いた後に頭の向きが変わった分だけ、画面に出す直前に画像をずらします（<doc:DrawingInSpace>）。頭の位置は追わないため、物体までの距離に合わせた補正はしません。 |
| [合成レイヤー](https://docs.xreal.com/Overlay/Overlay) | 動画やWebページなどを、通常の3D描画とは別に合成します。 | 使えます。``GlassesPanel`` の板に、動画、カメラの映像、SwiftUIの表示、画像にしたWebページを映し、3Dの描画とは別に、画面へ直接出します（<doc:ShowingPanels>）。左右に並べた立体の動画にも対応します。 |
| [描画の計測](https://docs.xreal.com/Rendering/Render%20Metrics) | フレームレート、表示までの遅れ、間に合わなかったコマの数を記録します。 | 使えます。``GlassesSpaceView/onMetrics(_:)`` で、描いた画像の枚数、描く時間、表示までの遅れ、間に合わなかった更新の回数を、約1秒ごとに受け取ります（<doc:DrawingInSpace>）。記録は利用側で行います。 |
| [2画面の表示](https://docs.xreal.com/Tools/Dual%20Screen%20Display) | アプリを背面に移しても、メガネに表示を続けます。スマートフォンでは、ほかのアプリを使えます。 | 一部を使えます。アプリが前面にある間、iPhoneの画面とは別の表示をメガネに出します（<doc:ShowingOnGlasses>）。背面に移ると、iOSがメガネへの表示を止めます。 |

### メガネの操作と開発の支援

| 機能 | Unity版 | このパッケージ |
| --- | --- | --- |
| [メガネの情報と設定](https://docs.xreal.com/MigratingFromNRSDKToXREALSDK/intro) | 機種、装着の検知、ボタンの操作、調光の段階、2Dか3Dかの状態を取得し、目標のフレームレートを設定します。 | 一部を使えます。``GlassesControl`` で、ボタンの操作と、2Dか3Dかの状態を受け取り、調光の段階と、明るさ、2Dと3Dを切り替えます。機種、装着、いまの調光の段階は取得できません。目標のフレームレートは設定できません。 |
| [ライセンスによる機能の追加](https://docs.xreal.com/Getting%20Started%20with%20XREAL%20SDK) | ライセンスを設定し、追加の機能を使えるようにします。 | 使えません。 |
| [ControlGlasses](https://docs.xreal.com/Tools/ControlGlasses) | メガネを3D表示に切り替えるAndroidアプリです。状態とファームウェアの版の確認、リフレッシュレートの変更、アプリの自動起動もできます。 | 一部を使えます。``GlassesControl`` で、3D表示への切り替えと、メガネのソフトウェアの版の確認ができます。リフレッシュレートの変更と、アプリの自動起動はできません。 |
| [ログの自動保存](https://docs.xreal.com/Getting%20Started%20with%20XREAL%20SDK) | アプリを起動するたびに、Androidのログを保存します。 | 使えます。``LogRecorder`` が、起動するたびに、アプリのログを新しいファイルに残します（<doc:SavingLogs>）。`print` の出力は入りません。 |
| [シミュレーター](https://docs.xreal.com/Tools/Emulator) | メガネを使わず、Unityの編集画面で、頭の動きとコントローラーの操作を試します。 | 一部を使えます。``GlassesSimulator`` がメガネの代わりになり、頭の向き、カメラの映像、ボタンや温度の知らせ、ケーブルの抜き差しを、iOSシミュレータで試せます（<doc:SimulatingGlasses>）。頭の位置の移動と、コントローラーの動きはまねません。 |
| [メッシュの保存と再利用](https://docs.xreal.com/Depth%20Mesh/Use%20Meshes%20in%20the%20Editor) | 実機で得たメッシュを保存し、Unityの編集画面で使います。 | 使えません。 |
| [CloudXR](https://docs.xreal.com/Tools/XR%20Streaming) | PCのSteamVRの映像を、Wi-Fiでメガネに配信します。 | 使えません。 |

## Android以外の公式SDK

XREAL社は、iPhone向けの[iOS SDK（Beta）](https://docs.xreal.com/ios-sdk-beta)も公開しています。Unityで作ったプロジェクトをXcodeに書き出して使うもので、GlassesControl APIのライセンスが必要です。この文書には、カメラの映像の取得についての記載はありません。WindowsとmacOS向けには、同じくUnityを使う[PC SDK（Beta）](https://docs.xreal.com/pc-sdk-beta)があります。

Unityで作るアプリや、このパッケージでまだ使えない機能が必要なアプリには、公式のSDKが向いています。このパッケージは、Unityを使わないアプリのためのものです。
