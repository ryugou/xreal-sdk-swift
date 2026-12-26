# xreal-sdk-swift

| 項目 | 内容 |
| --- | --- |
| 目的 | パッケージの概要と、文書への入口を示します。 |
| 読む人 | 利用を検討する開発者と、変更に参加する人です。 |
| 範囲 | 概要と案内です。手順、公開API、制約は[文書のサイト](https://ryugou.github.io/xreal-sdk-swift/)に記載します。 |
| 関連文書 | [文書のサイト](https://ryugou.github.io/xreal-sdk-swift/)、[CONTRIBUTING.md](CONTRIBUTING.md)、[LICENSE](LICENSE) |

iOSアプリで、XREAL 1Sに取り付けたXREAL Eyeのカラー映像と、頭の向きを受け取り、メガネを操作するSwift Packageです。Unityは使いません。

XREAL社が提供または承認したものではない、非公式のライブラリです。公開されていない通信の仕組みを使うため、メガネのソフトウェアの更新で動かなくなることがあります。

## できること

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

外部のパッケージには依存しません。公式のSDKにある機能のうち、どれを使えるかは[Unity版SDKとの機能差](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/unitysdkcomparison/)に示します。

## 対応環境

- iOS 17以降で、USB-C端子のあるiPhone
- XREAL 1S。映像を受け取るときは、1Sに取り付けたXREAL Eyeも必要です。
- Swift 6に対応するXcode（16以降）

自動試験では、公開資料に合わせて作った模擬メガネを使います。このパッケージとしての実機での確認は済んでいません。確かめたXcodeとiOSの版などの詳しい状況は[状態・停止と制約](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/statesandlimits/)に記載します。

1.0.0より前は、公開APIが変わることがあります。版ごとの変更は[Releases](https://github.com/ryugou/xreal-sdk-swift/releases)に記載します。

## 文書

| ページ | 内容 |
| --- | --- |
| [はじめる](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/gettingstarted/) | パッケージの追加、必要な権限、利用例、動作の確かめ方 |
| [メガネがなくても試す](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/simulatingglasses/) | 模擬のメガネの動かし方、映像に写すものの決め方、自動試験での使い方、実機と違うところ |
| [写真を撮る](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/takingphotos/) | 受信中の1コマを写真にする手順と、写真アプリへの保存 |
| [録画する](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/recordingvideo/) | 録画の始め方と終え方、音声の加え方、画像の重ね方 |
| [使う人に見えている様子を録画する](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/recordingfirstpersonview/) | メガネに出しているものをカメラの映像に重ねて録画する手順、重なるもの、3Dの物体を描くときの決まり |
| [頭の向きを追う](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/trackinghead/) | 描画での使い方、正面の合わせ直し、追い方の切り替え |
| [景色に位置を合わせて重ねる](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/aligningwithcamera/) | カメラの映像とメガネの画面に、印や3Dの物体を重ねる方法、ずれの原因 |
| [正面にあるものを選ぶ](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/selectingbygaze/) | 見続けて選ぶ手順と、時間の調整 |
| [メガネの画面に表示する](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/showingonglasses/) | 別の表示を出す方法、表示が閉じる条件、シミュレータでの試し方 |
| [3Dの物体を立体で見せる](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/drawinginspace/) | 左右の目の画像の描き方、画面の3Dへの切り替え、描く時間の計測 |
| [動画や文字を空間に置く](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/showingpanels/) | 動画、カメラの映像、SwiftUIの表示、Webページを映す板の作り方と置き方 |
| [画像を見つけて重ねる](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/trackingimages/) | 画像の選び方と登録、板や3Dの物体の重ね方、見つけられる距離 |
| [iPhoneで指して選ぶ](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/pointingwithphone/) | 印の出し方、板のボタンの押し方、正面の合わせ直し、3Dの物体の選び方 |
| [手で操作する](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/trackinghands/) | 手で指して、つまんで押す方法、板の動かし方、関節の場所の使い方、見つけやすい手の見せ方 |
| [メガネを操作する](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/controllingglasses/) | 情報の読み取り、明るさなどの変更、2Dと3Dの切り替え、ボタンなどの知らせ |
| [問題を利用者に知らせる](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/showingnotices/) | 途切れ、電池、温度の知らせの表示と、表示する条件 |
| [ログをファイルに残す](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/savinglogs/) | ログの残し方、ファイルの渡し方、このパッケージが出すログ、残らないもの |
| [状態・停止と制約](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/statesandlimits/) | 状態の変化、再接続、停止の結果、制約、確認の状況 |
| [公開API](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/) | 型とメソッドの説明 |
| [Unity版SDKとの機能差](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/unitysdkcomparison/) | 公式のSDKの機能ごとの、使えるかどうか |
| [1Sとの通信](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/protocol/) | 接続先、手順、メッセージの形と根拠 |
| [ライセンスと出典](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/licenseandsources/) | 再利用の条件、参照した資料、商標 |

## ライセンス

[MIT License](LICENSE)で提供します。
