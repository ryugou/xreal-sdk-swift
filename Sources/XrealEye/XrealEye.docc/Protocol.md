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
| `0x271F` | iPhoneから1S | 校正値の読み取り |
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

映像の本体は、97バイトの付帯情報と、それに続くHEVC（Annex-B）です（[Screen-XREAL-1Sの記録](https://github.com/nikryden/Screen-XREAL-1S/blob/dd7ffc93652355331c2b2dba28551de9d17f6363/docs/findings/xreal-eye-camera.md#colour-rgb-camera)）。復号に必要な情報（VPS、SPS、PPS）がそろい、単独で復号できるコマが届いてから復号を始めます。

付帯情報のうち使うのは、先頭から24バイト目にある8バイトの整数（リトルエンディアン）だけです。[Android向けの記録](https://github.com/SyameimaruKoa/XREAL-1S_Eye-Capture-android/blob/6aa389ce35f9711929499088d2f006980b46f5a3/docs/20261030-android-tcp-trial.md)でコマごとに約33.5 msずつ増えているため、撮影した時刻とみなします。単位はナノ秒です。頭の動きの時刻と同じ時計で測った値として扱います。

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

### 校正値

校正値の読み取りには、メガネごとに工場で測った値の記録が、約220 KBの文字列（JSON）で返ります（[xreal-linuxの記録](https://github.com/kevindurb/xreal-linux/blob/241b0be3dc74900d0dc52ea06cf6b013c1a49087/docs/xreal-link-messages.md#132-what-the-config-contains)）。次の欄だけを使います。

| 欄 | 内容 |
| --- | --- |
| `display` の `resolution`、`k_left_display`、`k_right_display` | 画面の画素数と、左右の画面の焦点距離、中心。焦点距離と中心は3行3列の行列で、単位は画素 |
| `display` の `target_p_left_display`、`target_q_left_display`、`target_p_right_display`、`target_q_right_display` | 左右の画面の位置（単位はm）と回転 |
| `RGB_camera` の `resolution`、`fc`、`cc`、`kc` | カメラの画素数、焦点距離、中心と、ゆがみの係数。係数はOpenCVの決まりのk1、k2、p1、p2、k3 |
| `SLAM_camera` の `imu_p_cam`、`imu_q_cam` | カメラの位置（単位はm）と回転 |

`RGB_camera` と `SLAM_camera` は、同じカメラの値です（[xr-toolsの記録](https://github.com/0xcaff/xr-tools/blob/0b387d6f002af3bd115c4085d1e8abdad8722361/packages/xreal_one_driver/src/proto/net/config.rs)）。Eyeを取り付けていないメガネにはありません。

位置と回転の座標は、頭の動きと同じです。回転は、X、Y、Z、Wの順に並ぶ四元数です。画面の回転は[ハミルトンの決まり](https://github.com/kevindurb/xreal-linux/blob/241b0be3dc74900d0dc52ea06cf6b013c1a49087/docs/findings.md#eye-orientations-the-displays-are-turned-0885-degrees-against-each-other-2026-10-08-arithmetic-from-the-config-not-yet-worn)、カメラの回転は、向きが逆になる[JPLの決まり](https://github.com/kevindurb/xreal-linux/blob/241b0be3dc74900d0dc52ea06cf6b013c1a49087/docs/xreal-link-messages.md#132-what-the-config-contains)で読みます。公開されているOneシリーズの1台の値では、こう読むと画面とカメラの向きの差が約1.3度になり、カメラも画面と同じ決まりで読むと約70度になります。

焦点距離と中心は、横幅いっぱいで上下中央の、16:9の範囲の値に直して使います。

- カメラの校正の画像は4:3（2016×1512）です。受け取る映像は、その上下を切り落としたものとみなします。1280×720の映像に、1600×1200より[横に約1.33倍広く写る](https://github.com/SyameimaruKoa/XREAL-1S_Eye-Capture-android/blob/6aa389ce35f9711929499088d2f006980b46f5a3/docs/20261117-wide-angle-search.md)ことと合います。
- 1Sの画面は1920×1200画素です。1080行の画像は、その上下中央に等倍で出るとみなします。[xreal-linux](https://github.com/kevindurb/xreal-linux/blob/241b0be3dc74900d0dc52ea06cf6b013c1a49087/docs/xreal-link-messages.md#133-what-this-was-used-for-and-what-is-still-open)も同じ仮定を使っています。

画面のゆがみを補正する値（`display_distortion`）は、使い方が記録されていないため使いません。

## 守ること

- 制御の接続で送る要求は、この文書に記載したものだけに限ります。頭の動きのポートには何も送りません。知らない種類の要求を送ると、制御の接続が応答しなくなり、ケーブルを挿し直すまで戻らないことがあります（[Screen-XREAL-1Sの記録](https://github.com/nikryden/Screen-XREAL-1S/blob/dd7ffc93652355331c2b2dba28551de9d17f6363/docs/findings/xreal-one-protocol.md#control-port-framing-port-52999)）。
- 1Sで変える設定は、明るさ、調光、画面の見せ方だけです。1Sのファイルは書き換えません。
- メガネの個体番号は読み取りません。校正値と一緒に届きますが、取り出さずに捨てます。
- 接続先は、1Sの2つのアドレスに限ります。

## 確かめられていないこと

- 映像の付帯情報のうち、撮影した時刻とみなした値が、撮影のどの時点を表すか。ほかの値の意味
- 映像の撮影した時刻と、頭の動きの時刻が、同じ時計で測られているかどうか。白黒のカメラと頭の動きは、[同じ時計を使う記録](https://github.com/kevindurb/xreal-linux/blob/241b0be3dc74900d0dc52ea06cf6b013c1a49087/docs/findings.md#anchor-mode-observation-run-2026-10-08-capture-anchor-03-wearer-toggling-anchor-mode-from-the-glasses-menu)があります。
- 校正値の画像と、受け取る映像や1Sの画面との対応。受け取る映像が、レンズのゆがみや揺れを補正した後のものかどうか
- `22 <長さ> 08 <状態>` で届く状態の値の意味
- 映像と制御の経路が分かれたときの動作
- 1Sのソフトウェアの版による違い。資料の観測は、ソフトウェア2.1.0などの限られた版によるものです。

実機での確認の状況は <doc:StatesAndLimits> に記載します。
