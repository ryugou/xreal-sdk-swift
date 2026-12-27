# 1Sとの通信

1Sから映像と頭の動きを受け取り、メガネを操作するために使う、接続先、手順、メッセージの形です。

## 概要

| 項目 | 内容 |
| --- | --- |
| 目的 | 通信の決まりと根拠、確かめられていない点を示します。 |
| 読む人 | 通信の実装を確認または変更する開発者です。 |
| 範囲 | このパッケージが使う通信だけです。待ち時間は <doc:StatesAndLimits> と <doc:ControllingGlasses> に記載します。 |
| 関連文書 | <doc:StatesAndLimits>、<doc:ControllingGlasses>、<doc:LicenseAndSources> |

ここに示す値は、XREAL社が公開した仕様ではありません。公開資料に記録された観測に合わせ、独自に実装しています。

## 接続先

1Sは、USB-Cケーブルの上に2つのUSB Ethernetを用意し、つないだ機器にアドレスを割り当てます（[xreal-linuxの記録](https://github.com/kevindurb/xreal-linux/blob/241b0be3dc74900d0dc52ea06cf6b013c1a49087/docs/findings.md#network-interfaces)）。

| 経路 | iPhoneのアドレス | 1Sのアドレス |
| --- | --- | --- |
| NCM | `169.254.2.10` | `169.254.2.1` |
| ECM | `169.254.1.10` | `169.254.1.1` |

iPhoneの有線インターフェイスのうち、表のアドレスを持つものだけを使います。接続するたびに調べ直し、見つけたインターフェイスを指定してつなぎます。送信元のアドレスとポートの選択はOSに任せます。ほかの機器は探しません。

| TCPポート | 用途 |
| --- | --- |
| 52995 | 映像を受け取ります。 |
| 52998 | 頭の動きを受け取ります。 |
| 52999 | 制御の接続です。映像の開始と停止、メガネの情報の読み取り、設定の変更を求め、メガネからの知らせを受け取ります。 |

制御の接続は1本だけ開き、映像の受信とメガネの操作で分け合います。1Sが同時に何本まで受け付けるかは記録がなく、1本での動作だけが確かめられているためです。使う経路は、先につないだ側が選びます。途切れた後は、映像と制御の経路が分かれることがあります。

## 映像の手順

1. 映像のポートに接続し、続けて制御のポートに接続します。
2. 最初の接続のときと、前の停止を確かめられていないときは、停止を求めます。撮影中に終了したアプリの後でも、停止してから開始すると映像が戻るためです（[Screen-XREAL-1Sの記録](https://github.com/nikryden/Screen-XREAL-1S/blob/dd7ffc93652355331c2b2dba28551de9d17f6363/docs/findings/xreal-eye-camera.md#colour-rgb-camera)）。応答がなくても、期限が来たら次に進みます。
3. 映像の開始を求めます。
4. 映像を受け取り、復号します。
5. 終えるときは映像の接続を閉じ、停止を求めて応答を待ちます。制御の接続が切れていれば、停止を求めるために接続し直します。

## 頭の動きの手順

頭の動きのポートに接続するだけで、値が届き続けます。何も送りません。終えるときは接続を閉じます。

## メガネの操作の手順

1. 制御のポートに接続します。
2. ソフトウェアの版を読み取り、メガネが応答することを確かめます。差した直後は、接続できても応答しないことがあるためです（[Screen-XREAL-1Sの記録](https://github.com/nikryden/Screen-XREAL-1S/blob/dd7ffc93652355331c2b2dba28551de9d17f6363/docs/findings/xreal-sdk-reference.md#1-connecting-to-one-series-glasses-windows)）。
3. 要求は1つずつ送り、応答を待ってから次を送ります。メガネは要求を1つずつ処理するとみられるためです（[xreal-linuxの記録](https://github.com/kevindurb/xreal-linux/blob/241b0be3dc74900d0dc52ea06cf6b013c1a49087/docs/findings.md#what-happened-when-the-camera-sequence-was-repeated-2026-10-08)）。
4. 応答が期限までに届かないときと、何も届かない時間が続いたときは、もう一度ソフトウェアの版を読み取ります。それにも応答がなければ、接続を閉じてつなぎ直します。

## メッセージ

どの接続も、種類2バイト、長さ4バイト、本体の順に並ぶメッセージを使います。種類と長さはビッグエンディアンで、長さは本体のバイト数です。

| 種類 | 向き | 内容 |
| --- | --- | --- |
| `0x2781` | iPhoneから1S | 映像の開始 |
| `0x2782` | iPhoneから1S | 映像の停止 |
| `0x271D` | iPhoneから1S | ソフトウェアの版の読み取り |
| `0x272D` | iPhoneから1S | DSPの版の読み取り |
| `0x2821` | iPhoneから1S | 画面の見せ方の読み取り |
| `0x2822` | iPhoneから1S | 画面の見せ方の変更 |
| `0x271C` | iPhoneから1S | 明るさの変更 |
| `0x2727` | iPhoneから1S | 調光の変更 |
| `0x2785` | 1SからiPhone | 映像 |
| `0x2836` | 1SからiPhone | 頭の動き |
| `0x272E` | 1SからiPhone | ボタンの知らせ |
| `0x278A` | 1SからiPhone | 温度の知らせ |
| `0x2766` | 1SからiPhone | 画面の信号の知らせ |

壊れた長さを待ち続けないよう、本体の上限を映像は4 MiB、制御は1 MiB、頭の動きは64 KiBとします。上限を超える長さが届いたら、その接続を閉じます。

### 要求と応答

要求と応答の本体は、4バイトの取引番号で始まります。要求では最上位ビットを立て、1Sはそのビットを落とした番号で応答します（[xreal-linuxの記録](https://github.com/kevindurb/xreal-linux/blob/241b0be3dc74900d0dc52ea06cf6b013c1a49087/docs/xreal-link-messages.md#13-the-control-port-framing-first-working-request-and-the-factory-calibration-2026-10-08)）。このパッケージは、最上位ビットを除いて番号を照合します。

| 取引番号に続く内容 | 意味 |
| --- | --- |
| `1A 00` | 映像の開始と停止の要求です。設定を指定しません。 |
| `18 00` | 読み取りの要求です。 |
| `1A 02 08 <値>` | 変更の要求です。 |
| `22 00` | 要求を受け付けました。数の読み取りでは、値が0であることを表します。 |
| `22 <長さ> 08 <状態>` | 状態が0なら受け付け、それ以外なら拒否です。 |
| `22 <長さ> 10 <値>` | 読み取った数です。 |
| `22 <長さ> 12 <長さ> <文字>` | 読み取った文字列です。文字はUTF-8です。 |

変更で送る値は、次の範囲に限ります。画面の見せ方は、読み取りでも同じ値を使います。

| 設定 | 値 | 1Sで変わることを確かめた記録 |
| --- | --- | --- |
| 明るさ | 0〜9。大きいほど明るくなります。 | [Screen-XREAL-1S](https://github.com/nikryden/Screen-XREAL-1S/blob/dd7ffc93652355331c2b2dba28551de9d17f6363/docs/findings/xreal-one-protocol.md#control-features-one-xr-reports-from-sourcemit-all-hypothesis-for-1s) |
| 調光 | 0が透けた状態、1が中間、2が最も暗い状態です。 | 同じ記録 |
| 画面の見せ方 | 0が2D、1が3840×1080の左右をそれぞれの目に見せる3Dです。 | [xreal-linux](https://github.com/kevindurb/xreal-linux/blob/241b0be3dc74900d0dc52ea06cf6b013c1a49087/docs/xreal-link-messages.md#134-requests-exercised-on-the-control-port-2026-10-08-toolsxreal_sessionpy) |

### メガネからの知らせ

知らせの本体には取引番号がなく、内容がそのまま始まります。

| 知らせ | 本体 |
| --- | --- |
| ボタン（`0x272E`） | 64バイトです。先頭の4バイトがボタンの番号、次の4バイトが状態で、どちらもリトルエンディアンです。状態は、1が押した、2が離したです。 |
| 温度（`0x278A`） | `1A <長さ> 08 <センサー> 15 <温度>` です。温度は4バイトの小数（リトルエンディアン）で、単位は℃です。センサーが0のときは、`08` と番号が省かれます。 |
| 画面の信号（`0x2766`） | `18 01` で届き始め、`18 02` で途切れです。 |

ボタンの番号は、1がX、2が＋、3が−、4がQuick Buttonです。番号と位置の対応は、XREAL OneとOne Pro向けの[one-xr](https://github.com/Skarian/one-xr/tree/c7b000444cacc23090a71867e46cebc549205dd5)に、＋と−の割り当ては、Unity版の定義（[Screen-XREAL-1Sの記録](https://github.com/nikryden/Screen-XREAL-1S/blob/dd7ffc93652355331c2b2dba28551de9d17f6363/docs/findings/xreal-sdk.md)）によります。[1Sの記録](https://github.com/kevindurb/xreal-linux/blob/241b0be3dc74900d0dc52ea06cf6b013c1a49087/docs/findings.md#mode-changes-mapped-to-traffic-watcher-run-3)にあるのは、1から3までです。

制御の接続には、ほかの知らせ（`0x2712`、`0x273D`）も届きます。意味か、値の位置が分からないため、読み飛ばします。番号の合わない応答も読み飛ばします。

### 映像

映像の本体は、97バイトの付帯情報と、それに続くHEVC（Annex-B）です（[Screen-XREAL-1Sの記録](https://github.com/nikryden/Screen-XREAL-1S/blob/dd7ffc93652355331c2b2dba28551de9d17f6363/docs/findings/xreal-eye-camera.md#colour-rgb-camera)）。付帯情報は使いません。復号に必要な情報（VPS、SPS、PPS）がそろい、単独で復号できるコマが届いてから復号を始めます。

### 頭の動き

頭の動きの本体は128バイトで、中の数値はリトルエンディアンです。次の部分を使います（[Screen-XREAL-1Sの記録](https://github.com/nikryden/Screen-XREAL-1S/blob/dd7ffc93652355331c2b2dba28551de9d17f6363/docs/findings/xreal-one-protocol.md#stream-framing-port-52998)、[xreal-linuxの記録](https://github.com/kevindurb/xreal-linux/blob/241b0be3dc74900d0dc52ea06cf6b013c1a49087/docs/findings.md#port-52998-imu)）。

| 位置 | 内容 |
| --- | --- |
| `0x08` | 1Sの時計の時刻。整数8バイト、単位はナノ秒 |
| `0x18` | 値の種類。整数4バイト。`0x0B` が角速度と加速度で1秒に1000件、`0x04` が磁気で1秒に400件 |
| `0x1C` | 角速度のX、Y、Z。小数4バイトずつ、単位はrad/s |
| `0x28` | 加速度のX、Y、Z。小数4バイトずつ、単位はm/s² |

センサーの座標は、右がX、下がY、前がZです。左を向くとYの角速度が負、上を向くとXの角速度が正、左に傾けるとZの角速度が負になります。このパッケージは、YとZの符号を反対にして、上がY、手前がZの座標に直します。

先頭の8バイトは機器の番号なので、読み取りません。磁気は、記録された校正が安定しないため（[xreal-linuxの記録](https://github.com/kevindurb/xreal-linux/blob/241b0be3dc74900d0dc52ea06cf6b013c1a49087/docs/findings.md#magnetometer-calibration-on-the-deck-the-fit-does-not-converge-2026-10-08)）使いません。Screen-XREAL-1Sは種類 `0x2736` も同じ形として扱うため、このパッケージも受け取ります。

## 守ること

- 制御の接続で送る要求は、この文書に記載したものだけに限ります。頭の動きのポートには何も送りません。知らない種類の要求を送ると、制御の接続が応答しなくなり、ケーブルを挿し直すまで戻らないことがあります（[Screen-XREAL-1Sの記録](https://github.com/nikryden/Screen-XREAL-1S/blob/dd7ffc93652355331c2b2dba28551de9d17f6363/docs/findings/xreal-one-protocol.md#control-port-framing-port-52999)）。
- 1Sで変える設定は、明るさ、調光、画面の見せ方だけです。1Sのファイルは書き換えません。
- メガネの個体番号と、個体番号を含む校正の値は読み取りません。
- 接続先は、1Sの2つのアドレスに限ります。

## 確かめられていないこと

- 映像の付帯情報の意味
- `22 <長さ> 08 <状態>` で届く状態の値の意味
- 映像と制御の経路が分かれたときの動作
- 1Sのソフトウェアの版による違い。資料の観測は、ソフトウェア2.1.0などの限られた版によるものです。

実機での確認の状況は <doc:StatesAndLimits> に記載します。
