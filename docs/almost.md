# almost のデザインシステム ｜ Mac アプリ

どのアプリでも、歯車を押すと同じ場所で Dock アイコン、テーマ、言語を選べます。新しいアプリには [AlmostDesign](../Sources/AlmostDesign) を組み込み、黒猫と組み合わせるモチーフと、アプリ固有の設定を用意します。

この文書は新作と既存アプリの更新時に使う共通仕様です。基準は Pomemo Notch の設定画面（`a5b6822`）と WhatGrew の配色です。Pomemo は独自の実装を使っています。共通部品の変更時は、この文書とテストも同じ PR で更新します。

| Pomemo Notch（基準） | WhatGrew（夜凪） |
| --- | --- |
| <img src="https://raw.githubusercontent.com/yootaki/pomemo-notch/a5b6822247661b051d617eff3408de426cc4e57a/docs/settings.png" width="652" alt="Pomemo のタイマーと設定"> | <img src="settings-night.png" width="304" alt="WhatGrew の設定"> |

## 設定を開いてから閉じるまで

1. 画面の歯車か、アプリが最前面のときに ⌘, で開きます。見出しは左に「設定」、右に閉じるボタンを置きます。
2. 最初の行で Dock アイコンを選びます。左に項目名と現在の選択名、右に「テーマに合わせる」「白」「黒」のプレビューをこの順で並べます。
3. テーマは「自動（時間帯）」と下表の4種類、言語はシステムに従う設定、日本語、English の順です。製品固有の項目を加えても、共通項目どうしの順序は保ちます。
4. 選択したらその場で表示を更新し、アプリごとに保存します。閉じても再起動しても選択は残ります。他のアプリには同期しません。

### 寸法と文字

Pomemo を基準にした推奨値です。単位は pt。翻訳や文字サイズに応じてパネルを広げ、ラベルと操作部の重なりを防ぎます。

| 部品 | 基準 |
| --- | --- |
| 設定パネル | 幅 304、内側の余白 16、角半径 16、行間 12。高さは内容に合わせる |
| 設定行 | 左にラベル、右に幅 140 の操作部。選択メニューは高さ 26 |
| Dock アイコン | 40 四方、間隔 8、選択枠の太さ 2、枠の角半径 10 |
| 文字 | macOS のシステムフォント。見出しは headline、補足は caption と secondary、通常のラベルは body |

## 色と時刻

自動モードでは端末の現地時刻で切り替えます。固定したテーマを優先します。下表の色は SwiftUI の sRGB 値を 8 ビットに丸めた参考値です。光は背景の装飾に、強調色は選択状態やグラフに使います。本文にはシステムの primary を使います。

| テーマ | 自動で使う時間帯 | 外観 | 背景 | 光 | 強調色 |
| --- | --- | --- | --- | --- | --- |
| 朝露 `morning` | 05:00〜09:59 | ライト | `#FFF5E6` | Sun | Blue |
| 木漏れ日 `day` | 10:00〜15:59 | ライト | `#FFFAF0` | Blue | Blue |
| 黄昏 `dusk` | 16:00〜18:59 | ダーク | `#30292E` | Sun | Sky |
| 夜凪 `night` | 19:00〜翌04:59 | ダーク | `#141A29` | Blue | Sky |

Blue は `#053DF0`、Sky は `#9EC7FF`、Sun は `#FFD600` です。

## Dock とアプリの個性

起動中は Dock に表示し、アイコンをクリックすると主画面に戻れるようにします。終了後に Dock に残すかは利用者が macOS で決めます。メニューバーからも操作できるようにします。

- **共通**　ピクセルアートの黒猫を使い、縮小時も輪郭をくっきり保ちます。プレビューと実際の Dock は同じ絵を使います。テーマに合わせる場合だけ、時刻やテーマの変更に合わせて背景を変えます。
- **Pomemo Notch**　黒猫と回し車。集中・休憩の長さやタイマーの表示位置は Pomemo 固有の設定です。
- **WhatGrew**　黒猫と棒グラフ。容量の書き出しやファイル整理などの操作は、共通の外観設定から分けます。

### 保存値の互換性

| キー | 既定値と選択肢 |
| --- | --- |
| `dockStyle` | `theme` が既定。白は `white`、黒は `classic`。未知の値はテーマ連動に戻す |
| `daylightTheme` | `auto` が既定。固定値は上表の英字名。未知の値は自動として扱う |
| `appLanguage` | システムに従うのが既定。日本語は `ja`、英語は `en`。既存の自動設定は Pomemo が `auto`、WhatGrew が `system` |

## 新しいアプリの受け入れチェック

- [ ] 歯車、⌘,、キーボード操作で設定を開閉できる。日本語と英語で表示が欠けない。
- [ ] VoiceOver が歯車、閉じるボタン、各アイコンの名前と選択状態を読み上げる。色だけに頼らず選択枠と名前を示す。
- [ ] 「透明度を下げる」でも文字を読める。「視差効果を減らす」では動きがなくても状態が伝わる。
- [ ] 朝5時、10時、16時、19時をまたいで自動テーマが変わる。固定テーマと白・黒の指定は維持される。
- [ ] Dock の6通りの見た目をプレビューと照合する。設定を閉じた状態、スリープ復帰後、再起動後にも選択が反映される。
- [ ] 主画面を閉じて Dock から再表示できる。メニューバーの操作も引き続き使える。

## Swift Package で使う

macOS 14 以降が対象です。Xcode の Add Package Dependencies で `https://github.com/yootaki/whatgrew.git` を指定し、導入するコミットを固定して **AlmostDesign** だけを追加します。SwiftPM なら依存先は `.product(name: "AlmostDesign", package: "whatgrew")` です。アプリ本体や容量計測のコードには依存しません。

```swift
import AlmostDesign
import Combine
import SwiftUI

@MainActor final class AppAppearance {
    let artwork: DockArtwork
    private let updates: AnyCancellable

    init(cat: CGImage) {
        let art = DockArtwork(sprite: cat)
        artwork = art
        updates = art.observe()
    }

    func settings(close: @escaping () -> Void) -> some View {
        AlmostSettings(artwork: artwork, close: close) {
            EmptyView() // ここにアプリ固有の設定を追加
        }
    }
}
```

起動時に透過背景の正方形の絵を渡し、アプリが終了するまでこのインスタンスを保持します。歯車とアプリメニューの「設定…」を同じパネルに接続します。既存の言語設定が `auto` の場合は `AlmostSettings` に `systemValue: "auto"` を渡します。画面の色には `Daylight.resolve(_:hour:)` が返すテーマの `colors` と `scheme` を使います。

アプリ側で通常の Dock 表示（`.regular`）を有効にし、メニューバーの項目は残します。設定変更とスリープ復帰時、通常は30秒ごとに再判定し、絵が変わるときだけ更新します。Dock の固定は利用者が選びます。終了後の固定アイコンと Finder の絵は同梱の ICNS です。

SwiftPM で `swift build` して配布する場合、リンカに `-Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "$(xcrun --sdk macosx --show-sdk-version)"` を渡すと、最低対応 OS を macOS 14 に保ちつつ最新の macOS 標準コントロール（選択欄など）で描画されます。
