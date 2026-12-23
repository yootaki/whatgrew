<h1 align="center">WhatGrew</h1>

<p align="center"><strong>Macで容量が増えた開発ツールを見つけて、作り直せるものを片付ける。</strong></p>

<p align="center">
  <a href="../README.md">English</a> · <strong>日本語</strong>
</p>

<p align="center"><img src="menu.png" width="320" alt="7日間で4.2 GB増えたことを示すWhatGrewのメニュー"></p>

メニューバーにいる箱入りの猫が、Xcode、npm、Gradle、Ollamaなどの開発ツールが使う容量を記録します。開くと、**直近7日間で何が増えたか**が分かります。作り直せるキャッシュはその場でゴミ箱へ。移動後15秒間は元に戻せます。

猫と配色、時間帯で変わる4つのテーマは、ノッチで使う集中タイマー [Pomemo Notch](https://github.com/yootaki/pomemo-notch) とおそろいです。

<p align="center"><img src="window.png" width="640" alt="ツールを容量順に並べ、再生成できる項目にゴミ箱ボタンを付けたWhatGrewの画面"></p>

<p align="center"><sub>画像の容量はサンプルです。</sub></p>

## ソースからビルド

**macOS 14以降** · Swift 5.9以降 · XcodeまたはCommand Line Tools。外部パッケージ、アカウント、APIキーは不要です。

```sh
git clone https://github.com/yootaki/whatgrew.git
cd whatgrew
sh bundle.sh
open .build/WhatGrew.app
```

メニューバーの猫を押し、**↗** を押すと画面が開きます。`bundle.sh` はローカル用にアドホック署名します。Appleの公証は受けていません。別のフォルダで旧版（旧名Omoiを含む）を起動している場合は、同じ計測履歴と設定を使うため、先に終了してください。

確認用のDMGを作る手順は[インストールと配布](distribution.md)にあります。

## 片付けられるもの

| 区分 | 例 | できること |
| --- | --- | --- |
| **再生成OK** | Xcode DerivedData、uv、npm、npx、Gradle | 個別またはまとめてゴミ箱へ移動 |
| **要確認** | Ollamaのモデル、Codexの作業ツリー | 増えた理由と、消した場合の影響を確認 |
| **触らない** | SSH鍵、Claudeの設定や認証情報 | 移動ボタンなし |

初回は4 MBの練習用ファイルで試せます。練習後は「再生成OK」の項目を確認なしでゴミ箱に移すので、関連するツールの作業を終えてから操作してください。15秒以内なら「元に戻す」か <kbd>⌘</kbd> <kbd>Z</kbd> で戻せます。空き容量は、ゴミ箱を空にすると増えます。

### 開発ファイル

一覧の上にある「開発ファイル」から、古いプロジェクトに残ったファイルを片付けられます。

<p align="center"><img src="developer-files.png" width="560" alt="古いビルド成果物とシミュレータを並べた開発ファイルの画面"></p>

| 対象 | 表示する条件 | 片付け方 |
| --- | --- | --- |
| Git worktreeのビルド成果物（`build`、`.dart_tool`、`ios/Pods`、`android/.gradle`） | Gitが無視していて追跡ファイルがなく、ソースと成果物に24時間以内の更新がない | 個別またはまとめてゴミ箱へ移動。15秒以内なら元に戻せる |
| DerivedDataにあるXcodeの `Build` | 24時間以内の更新がない | 同上 |
| Xcodeのシミュレータ | 停止中で、最後の利用から24時間以上経っている | 確認のうえ1台ずつ削除。**中のアプリとデータも消え、元に戻せない** |

片付ける直前に、すべての条件をもう一度調べます。検出後に変わったものや使用中のものは、そのまま残します。

## キー操作

| キー | 動作 |
| --- | --- |
| <kbd>↑</kbd> <kbd>↓</kbd> | 項目を選ぶ |
| <kbd>Return</kbd> | 「再生成OK」をゴミ箱へ移動。「要確認」は詳細を開く |
| <kbd>⌘</kbd> <kbd>Z</kbd> | 直前の移動を元に戻す |
| <kbd>⌘</kbd> <kbd>R</kbd> | 再スキャン |
| <kbd>⌘</kbd> <kbd>C</kbd> | パスを伏せたログをコピー |

テーマ、言語（日本語・英語）、効果音、触覚は「…」メニューで変えられます。

## プライバシー

計測履歴はMac内のSQLiteファイルに保存します。WhatGrewは外部と通信せず、自動でファイルを消すこともありません。

迷ったときは「AIに相談」（✦）で、Claude・ChatGPT・Grok向けの依頼文をコピーできます。貼り付けるのは自分です。依頼文にはツール名、容量、7日間の増減、作り直すときの影響が入り、ファイルのパスとプロジェクト名は入りません。開発ファイル、npx、Gradleも含めません。「AIログをコピー（実パス付き）」にはパスが入るので、外部には貼り付けないでください。

<details>
<summary><strong>AIに相談する手順</strong></summary>

1. メニューバーの「AIに相談」を押します。移動できる項目があるときに表示されます。
2. 相談先を選ぶと依頼文をコピーし、そのサービスのトップページを開きます。URLに計測情報は付きません。「依頼文だけコピー」ならサイトも開きません。
3. 依頼文を貼り付け、必要なら「今日はXcodeを残して」などの条件を加えて送信します。
4. AIの回答をコピーし、WhatGrewで「回答を読み込む」を押します。読み取るのは、回答中の `WHATGREW1` で始まる1行にある提案IDと候補IDだけです。
5. 名前、容量、影響を確認し、「この○件をゴミ箱へ」か「見送る」を選びます。

</details>

<details>
<summary><strong>CodexやClaude Codeから使う</strong></summary>

1. `sh bundle.sh` の後に `sh install-agent.sh` を実行します。`whatgrew` コマンドを `~/.local/bin` に、スキルを `~/.agents/skills` と `~/.claude/skills` にリンクします。既存のファイルは上書きしません。リンク元のフォルダは移動しないでください。
2. 「…」メニューで「ローカルAIコマンドを許可」をオンにします。オンの間は、同じログインセッションのプロセスが上記の情報を取得できます。クラウド型のエージェントで使うと、そのサービスに情報が渡ります。
3. 「WhatGrewで今日の片付け。Xcodeは残して」と頼みます。候補がWhatGrewに表示されるので、移動するかどうかを自分で決めます。

### エージェント用コマンド

```sh
~/.local/bin/whatgrew --daily-plan
~/.local/bin/whatgrew --review "$plan_id" uv npm
```

どちらのコマンドも、再スキャンやファイルの移動はできません。`--daily-plan` が `ready` を返したら、`plan.id` を `plan_id` に、選んだ `plan.items[].id` を末尾に指定します。

| 状態 | 意味 |
| --- | --- |
| `ready` / `reviewing` | 候補あり / 確認画面を表示中 |
| `empty` / `stale` | 候補なし / 計測が古い |
| `tutorial` / `busy` | 練習中 / 操作中または取り消し待ち |
| `disabled` / `unavailable` | 許可がオフ / WhatGrewが起動していない |

提案は、発行から10分後、計測から24時間後、再計測、見送り、移動のいずれかで無効になります。

</details>

<details>
<summary><strong>計測と保護のしくみ</strong></summary>

- 7日間の増減は、最新の計測と、168時間以内で最も古い比較可能な計測との差です。起動時、24時間ごと、手動操作時に計測します。グラフには、片付けて0になったキャッシュも含みます。
- 履歴を読み書きできないときも、実測した容量と開発ファイルを表示します。次の計測までは増減とグラフを非表示にし、履歴が使えないことをお知らせします。履歴ファイルを自動で削除することはありません。
- 開発ファイルの探索で読み取れなかった場所は、未計測の件数に含めます。計測中でもアプリを終了できます。移動・復元・シミュレータの削除中や、元に戻せる間は終了を待ちます。
- 割り当て済みのブロック数を集計し、同じ項目内のハードリンクは一度だけ数えます。APFSクローンがあると、実際に空く容量は表示より小さくなることがあります。
- 移動前にフォルダの同一性（デバイスとinode）と `lsof` による使用状況を確認し、`.env` や `.git` などの保護名を再検査します。Gitの確認が30秒、`lsof` が60秒を超えた場合は、その対象を移動しません。確認の直後に開かれたファイルは検出できない場合があります。
- npxやGradleのキャッシュに保護対象が混ざっているときは、保護対象を含まない50 MB以上のサブフォルダを、キャッシュごとに最大12件まで候補にします。
- 開発ファイルはほかの項目の容量に含まれている場合があるため、合計には足しません。
- worktreeは `~/worktrees`、`~/.codex/worktrees`、`~/.t3/worktrees` と、`~/development`・`~/dev` にある各プロジェクトの `.claude/worktrees` から探します。ホーム直下のほかのフォルダも探すには、`defaults write org.omoiapp.Omoi projectFolders -array work src` のように指定して再スキャンします。`~/.claude/worktrees` の項目は確認だけできます。
- 一部を移動したあとでWhatGrewを再起動すると、同じフォルダに残った項目が最大24時間、一覧に出ないことがあります。フォルダ自体の更新日時が新しくなるためです。その間は、Xcode DerivedData全体もまとめて移動できないことがあります。
- 計測履歴の保存先は `~/Library/Application Support/WhatGrew/measurements.sqlite` です。旧版（Omoi）の履歴があれば、そのファイルを引き続き使います。
- `Sources/WhatGrew/rules/*.yaml` はYAML 1.2のJSON互換形式です。「再生成OK」の項目を追加するときは、`Safety.swift` の許可リストも更新してください。

</details>

<details>
<summary><strong>開発</strong></summary>

```sh
swift build
swift test
```

テストは一時ファイルを実際のゴミ箱に移します。ゴミ箱は空にしません。`WHATGREW_TEST_OUTPUT="$PWD/.build"` を付けると、サンプル容量の画面を画像で保存します。アイコンと猫のコマは `python3 Packaging/icon.py` で生成します（Pillowが必要です）。

[不具合の報告](https://github.com/yootaki/whatgrew/issues)には、macOSのバージョンと再現手順を添えてください。実パス付きのログや認証情報は貼らないでください。

</details>

---

[MITライセンス](../LICENSE) · © 2026 yootaki
