# WhatGrewのインストールと配布

## インストール

macOS 14以降のAppleシリコンまたはIntel Macに対応しています。公開元のDMGと同じ名前の `.sha256` ファイルを同じフォルダに置き、そこで `shasum -a 256 -c ファイル名.dmg.sha256` を実行します。`OK` と表示されたら進みます。

1. 別の場所のWhatGrewや旧版のOmoiが起動中なら、作業と取り消し操作を終えてから終了します。
2. DMGを開き、WhatGrewを「アプリケーション」フォルダへドラッグします。ディスクを取り出して、アプリケーションから起動します。
3. メニューバーのドライブアイコンを押して「開く」を選びます。初回は練習用ファイルで試せます。

<img src="installer.jpg" width="512" alt="確認版のDMG。左のWhatGrewを右のApplicationsへドラッグします。">

macOSが開くのを拒否した場合は、セキュリティ設定を変更せず、配布元と公証の有無を確認してください。プレビュー版はビルドしたMacでの確認用です。

## メンテナー向け

Xcodeとそのコマンドラインツールを使用します。作業はリポジトリのルートで行います。バージョンとビルド番号は `bundle.sh` の `CFBundleShortVersionString` と `CFBundleVersion` にあります。更新時は両方を確認してください。

### 1. ローカルで確認する

```sh
swift build
swift test
sh package.sh preview
```

`.build/packages/preview.*/` に、アドホック署名したアプリ入りの `-preview.dmg` とチェックサムを作成します。スクリプトはDMGを読み取り専用で開き、署名の整合性、アプリID、アイコン10サイズ、同梱ルール、両CPUの最低対応OSとApplicationsリンクを検査します。既存の `.build/WhatGrew.app` は変更しません。

### 2. Developer IDで署名する

キーチェーンに秘密鍵付きの有効な **Developer ID Application** 証明書が必要です。`security find-identity -v -p codesigning` で確認し、引用符内の名前全体を指定します。

```sh
export DEVELOPER_ID='Developer ID Application: 表示名 (TEAMID)'
sh package.sh signed
```

アプリはHardened Runtimeを有効にし、アプリとDMGの両方にタイムスタンプ付きで署名します。証明書がない場合は停止します。出力の `-pending.dmg` は公証待ちです。ここまでのスクリプトは公証申請やGitHubへのアップロードを行いません。

### 3. 本人が公証を申請し、最終版を検証する

Appleの[公証手順](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)に従います。初回は `xcrun notarytool store-credentials WhatGrew` を対話形式で実行し、認証情報をキーチェーンに保存します。パスワードや鍵をリポジトリに保存しないでください。

次の `submit` はDMGをAppleに送信します。`dmg` に直前の出力パスを指定してください。

```sh
dmg='/path/to/WhatGrew-0.1.0-universal-pending.dmg'
xcrun notarytool submit "$dmg" --keychain-profile WhatGrew --wait
```

結果が **Accepted** の場合のみ、同じシェルで次を実行します。DMGに公証チケットを添付して検証し、GatekeeperでDMGを開けることと、中のアプリを実行できることを別々に確認します。チケットを添付すると内容が変わるので、SHA-256は最後に計算します。

```sh
(
  set -eu
  xcrun stapler staple "$dmg"
  sh Packaging/check-dmg.sh release "$dmg"
  cd "$(dirname "$dmg")"
  pending=$(basename "$dmg")
  final="${pending%-pending.dmg}.dmg"
  test ! -e "$final"
  cp "$pending" "$final"
  shasum -a 256 "$final" > "$final.sha256"
  shasum -a 256 -c "$final.sha256"
)
```

公開前に別のMacで通常のダウンロードからインストール、初回起動、練習ファイルの移動と復元、終了と再起動を確認します。本人が公開するのは検証済みの `-universal.dmg` と対応する `.sha256` のみです。
