# 変更に参加する

| 項目 | 内容 |
| --- | --- |
| 目的 | 変更、確認、文書の公開の手順と、守る決まりを示します。 |
| 読む人 | コードや文書を変更する人です。 |
| 範囲 | 開発の手順です。使い方と通信の内容は[文書のサイト](https://ryugou.github.io/xreal-sdk-swift/)に記載します。 |
| 関連文書 | [README.md](README.md)、[Eyeとの通信](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/protocol/) |

## 進め方

変更の目的と完了条件をIssueに書き、作業用のブランチからPull Requestを送ります。

## 確認する

Xcode 16以降を使います。`xcode-select -p` がXcodeを指していないときは、`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer make test` のように場所を指定します。

| コマンド | 内容 |
| --- | --- |
| `make test` | 模擬メガネを使う試験を、macOSで実行します。 |
| `make check` | iOS向けにビルドできることを、署名なしで確かめます。 |
| `make docs` | 公開する文書のサイトを作ります。文書に警告があると失敗します。 |

模擬メガネは、公開資料に記録された動きだけをまねます。受信や停止の動きを変えたときは、[はじめる](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/gettingstarted/)の「動作を確かめる」に沿って、実機でも確かめます。確かめた機種とOSの版、結果をPull Requestに書き、[状態・停止と制約](https://ryugou.github.io/xreal-sdk-swift/documentation/xrealeye/statesandlimits/)の「確認の状況」を更新します。実機で確かめられないときは、その旨を書きます。

## 守ること

- 第三者のコード、文章、画像、バイナリを取り込みません。XREAL SDK for Unityの内容も含みます。
- 公開資料から通信の事実を使うときは、出典を「Eyeとの通信」と「ライセンスと出典」に加えます。
- 新しい要求をメガネに送る変更や、設定を書き換える変更は、先にIssueで相談します。
- 実機の記録を載せるときは、製造番号、撮影した映像、氏名などの個人を特定できる情報を除きます。
- 外部のパッケージに依存しません。

## 文書を直す

文書の文章は `Sources/XrealEye/XrealEye.docc` にあります。公開APIの説明は、ソースコードのドキュメントコメントから作ります。

## 文書を公開する

文書のサイトは、GitHub Pagesで `gh-pages` ブランチのルートから公開しています。更新は、リポジトリの管理者が最新の `main` で行います。

1. サイトを作り、`gh-pages` ブランチの内容と置き換えてコミットします。

   ```sh
   make docs
   git worktree add ../xreal-sdk-swift-pages gh-pages
   rsync -a --delete --exclude=.git .build/xcode/Build/Products/Debug-iphoneos/XrealEye.doccarchive/ ../xreal-sdk-swift-pages/
   git -C ../xreal-sdk-swift-pages add -A
   git -C ../xreal-sdk-swift-pages commit -m "文書を更新する"
   ```

2. 差分を確かめてから公開し、作業用のフォルダーを片付けます。

   ```sh
   git push origin gh-pages
   git worktree remove ../xreal-sdk-swift-pages
   ```

3. <https://ryugou.github.io/xreal-sdk-swift/> を開き、変更が反映されたことを確かめます。反映には数分かかることがあります。
