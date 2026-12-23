# 変更に参加する

| 項目 | 内容 |
| --- | --- |
| 目的 | 変更、確認、公開の手順と、守る決まりを示します。 |
| 読む人 | コードや文書を変更する人と、版を公開する管理者です。 |
| 範囲 | 開発の手順です。使い方と通信の内容は[文書のサイト](https://ryugou.github.io/xreal-sdk-swift/)に記載します。 |
| 関連文書 | [README.md](README.md)、[1Sとの通信](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/protocol/) |

## 進め方

変更の目的と完了条件をIssueに書き、作業用のブランチからPull Requestを送ります。

## 確認する

Pull Requestを送る前に、次の4つを手元で実行し、使ったXcodeの版と結果をPull Requestに書きます。ビルドと試験は手元だけで行い、GitHub Actionsでは実行しません。

| コマンド | 内容 |
| --- | --- |
| `make test` | 模擬メガネを使う試験を、macOSで実行します。 |
| `make sim-test` | 同じ試験を、iOSシミュレータで実行します。端末は `make sim-test SIMULATOR='iPhone 17 Pro'` のように選べます。 |
| `make check` | 理由の申告が必要なAPIを使っていないことと、iOS向けにビルドできることを、署名なしで確かめます。 |
| `make docs` | 公開する文書のサイトを作り、`.build/XrealEye-docs.tar.gz` にまとめます。文書に警告があると失敗します。 |

Swift 6に対応するXcode（16以降）を使います。`xcode-select -p` がXcodeを指していないときは、`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer make test` のように場所を指定します。

模擬メガネは、公開資料に記録された動きだけをまねます。受信や停止の動きを変えたときは、[はじめる](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/gettingstarted/)の「動作を確かめる」に沿って、実機でも確かめます。確かめた機種とOSの版、結果をPull Requestに書き、[状態・停止と制約](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/statesandlimits/)の「確認の状況」を更新します。実機で確かめられないときは、その旨を書きます。

自動試験では、外部の画面をつなげません。メガネの画面への表示を変えたときは、[メガネの画面に表示する](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/showingonglasses/)の「シミュレータで試す」に沿って、抜き差しと背面への移動も確かめます。

## 守ること

- 第三者のコード、文章、画像、バイナリを取り込みません。XREAL SDK for Unityの内容も含みます。
- 公開資料から通信の事実を使うときは、出典を「1Sとの通信」と「ライセンスと出典」に加えます。
- 新しい要求をメガネに送る変更や、設定を書き換える変更は、先にIssueで相談します。
- 実機の記録を載せるときは、製造番号、撮影した映像、氏名などの個人を特定できる情報を除きます。
- 外部のパッケージに依存しません。
- Appleが[理由の申告を求めるAPI](https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api)を使いません。使うと、プライバシーマニフェストで申告しない限り、利用側のアプリをApp Storeに提出できなくなります。

## 文書を直す

文書の文章は `Sources/XrealEye/XrealEye.docc` にあります。公開APIの説明は、ソースコードのドキュメントコメントから作ります。

## 版と文書を公開する

番号は[セマンティック バージョニング](https://semver.org/lang/ja/)に従います。1.0.0より前は、機能を加えるときと公開APIを変えるときに2つ目の数字を上げ、それ以外のときに3つ目の数字を上げます。2つ目の数字を上げる変更には、「はじめる」に書いた番号の更新も含めます。

公開は、リポジトリの管理者が `main` で行います。文書だけを直したときも、番号を上げて同じ手順で公開します。

1. 「確認する」の4つのコマンドを手元で実行し、すべて成功したことを確かめます。`make docs` で作ったサイトは、`/xreal-sdk-swift/` の下で配信し、表示も確かめます。
2. 確かめたコミットに `0.1.0` のような番号のタグを付け、[Releases](https://github.com/ryugou/xreal-sdk-swift/releases)で公開します。変更点と、利用側で必要な対応を書き、`.build/XrealEye-docs.tar.gz` を添付します。
3. 別のパッケージから公開した番号を指定し、取得とビルドができることを確かめます。
4. GitHub Actionsの「文書の公開」を `main` で実行し、<https://ryugou.github.io/xreal-sdk-swift/> に反映されたことを確かめます。最新の版に添付したファイルをそのまま公開するだけで、ビルドと試験はしません。
