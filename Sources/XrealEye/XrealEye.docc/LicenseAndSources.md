# ライセンスと出典

このパッケージのライセンスと、参照した資料、取り込んでいないものを示します。

## 概要

| 項目 | 内容 |
| --- | --- |
| 目的 | 利用と再配布の条件、資料の出典を確かめられるようにします。 |
| 読む人 | パッケージを利用、再配布、変更する人です。 |
| 範囲 | このパッケージと、この文書のサイトです。XREAL社の製品とSDKの利用条件は扱いません。 |
| 関連文書 | <doc:Protocol>、[LICENSE](https://github.com/ryugou/xreal-sdk-swift/blob/main/LICENSE) |

## このパッケージのライセンス

ソースコードと文書は、MIT Licenseで提供します。著作権表示と許諾の文を残せば、商用のアプリにも使えます。無保証です。正確な条件は[LICENSE](https://github.com/ryugou/xreal-sdk-swift/blob/main/LICENSE)で確かめてください。

外部のパッケージ、ライブラリ、素材は含みません。Appleのフレームワークは、OSに含まれるものを使います。

## 参照した資料

次の公開資料を参照しました。通信の値と手順には、記録された観測の事実だけを使っています。資料のコード、文章、画像は取り込んでいません。

| 資料 | 参照した内容 | 資料のライセンス |
| --- | --- | --- |
| [Screen-XREAL-1S](https://github.com/nikryden/Screen-XREAL-1S/tree/dd7ffc93652355331c2b2dba28551de9d17f6363) | カラー映像の接続順、開始と停止、映像の配置、頭の動きの値の配置と符号、メガネの版の読み取り、明るさと調光の変更、差した直後の応答、送ってはいけない要求 | MIT（Copyright © 2026 Niklas Rydén） |
| [xreal-linux](https://github.com/kevindurb/xreal-linux/tree/241b0be3dc74900d0dc52ea06cf6b013c1a49087) | 2つの有線経路のアドレス、制御の要求と応答の形、頭の動きの値の符号と磁気の性質、メガネの表示の設定、画面の見せ方の読み取りと変更、メガネからの知らせの形、校正値の読み取りと中身 | 表示がありません |
| [one-xr](https://github.com/Skarian/one-xr/tree/c7b000444cacc23090a71867e46cebc549205dd5) | 制御の要求と応答の形、要求の番号と値、ボタンの知らせの形と番号 | MIT（Copyright © 2026 Neil Skaria） |
| [xr-tools](https://github.com/0xcaff/xr-tools/tree/0b387d6f002af3bd115c4085d1e8abdad8722361) | 校正値の欄と意味 | MIT（Copyright © 2025-2026 Martin Charles） |
| [XREAL-1S_Eye-Capture-android](https://github.com/SyameimaruKoa/XREAL-1S_Eye-Capture-android/tree/6aa389ce35f9711929499088d2f006980b46f5a3) | カラー映像の撮影した時刻の位置、解像度ごとに写る範囲 | 表示がありません |
| [Mathematical Relations between the Lengths of the Metacarpal Bones and Phalanges](https://www.jstage.jst.go.jp/article/tjem/185/3/185_3_209/_article) | 手の骨の長さの平均 | 論文です |
| [OpenHands: An Open-Source Statistical Shape Model of the Finger Bones](https://doi.org/10.1007/s10439-024-03560-7) | 指の関節のすき間の平均 | CC BY（© The Author(s) 2024） |
| [AIST日本人の手の寸法データ](https://www.airc.aist.go.jp/dhrt/hand/data/list.html) | 手首から中指の先までの長さの平均 | 産業技術総合研究所のデータベースです |
| [XREAL SDKの公式文書](https://docs.xreal.com/) | カメラの取得と頭の動きの追い方の考え方、対応するメガネ、機能差 | XREAL社の文書です |
| [XREALのメガネの説明](https://tutorials.xreal.com/docs/glasses/one-series/) | ボタンの名前と動作、メガネのメニューの項目、自動の休止 | XREAL社の文書です |

Screen-XREAL-1Sも、映像の配置の出典としてXREAL-1S_Eye-Capture-androidを挙げています。

## 取り込んでいないもの

XREAL SDK for Unityのコード、バイナリ、アセットは含みません。XREAL社のロゴや製品の画像も含みません。公式のSDKを使うときは、XREAL社の条件に従ってください。

## 商標

XREAL、XREAL 1S、XREAL EyeはXREAL社の製品名または商標です。対応する機器を示すためだけに使っています。このパッケージは、XREAL社が提供、承認、支援するものではありません。

## この文書のサイト

この文書のサイトは[Swift-DocC](https://www.swift.org/documentation/docc/)で生成しています。表示に使うファイルには、[Swift-DocC-Render](https://github.com/swiftlang/swift-docc-render)（Apache License 2.0 with Runtime Library Exception）を含みます。
