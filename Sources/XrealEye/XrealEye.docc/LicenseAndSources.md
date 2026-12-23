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

外部のパッケージ、ライブラリ、素材は含みません。Appleのフレームワーク（CoreMedia、CoreVideo、Foundation、Network、VideoToolbox）は、OSに含まれるものを使います。

## 参照した資料

通信の値と手順は、次の公開資料に記録された観測の事実だけを参照しました。資料のコード、文章、画像は取り込んでいません。

| 資料 | 参照した内容 | 資料のライセンス |
| --- | --- | --- |
| [Screen-XREAL-1S](https://github.com/nikryden/Screen-XREAL-1S/tree/dd7ffc93652355331c2b2dba28551de9d17f6363) | カラー映像の接続順、開始と停止、映像の配置、送ってはいけない要求 | MIT（Copyright © 2026 Niklas Rydén） |
| [xreal-linux](https://github.com/kevindurb/xreal-linux/tree/241b0be3dc74900d0dc52ea06cf6b013c1a49087) | 2つの有線経路のアドレス、制御の要求と応答の形 | 表示がありません |
| [XREAL SDKの公式文書](https://docs.xreal.com/) | カメラの取得の考え方、対応するメガネ、機能差 | XREAL社の文書です |

Screen-XREAL-1Sは映像の配置の出典として[XREAL-1S_Eye-Capture-android](https://github.com/SyameimaruKoa/XREAL-1S_Eye-Capture-android)を、xreal-linuxは制御の形の出典として[one-xr](https://github.com/Skarian/one-xr)（MIT、Copyright © 2026 Neil Skaria）を挙げています。

## 取り込んでいないもの

XREAL SDK for Unityのコード、バイナリ、アセットは含みません。XREAL社のロゴや製品の画像も含みません。公式のSDKを使うときは、XREAL社の条件に従ってください。

## 商標

XREAL、XREAL 1S、XREAL EyeはXREAL社の製品名または商標です。対応する機器を示すためだけに使っています。このパッケージは、XREAL社が提供、承認、支援するものではありません。

## この文書のサイト

この文書のサイトは[Swift-DocC](https://www.swift.org/documentation/docc/)で生成しています。表示に使うファイルには、[Swift-DocC-Render](https://github.com/swiftlang/swift-docc-render)（Apache License 2.0 with Runtime Library Exception）を含みます。
