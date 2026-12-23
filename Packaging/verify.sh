#!/bin/sh
# 展開済みのアプリと読み取り専用DMGの両方で実行できる検査。
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd -P)
app=${1:?WhatGrew.app のパスを指定してください}
plist="$app/Contents/Info.plist"
resources="$app/Contents/Resources"
executable="$app/Contents/MacOS/WhatGrew"

fail() { echo "検査失敗: $*" >&2; exit 1; }
value() { plutil -extract "$1" raw -o - "$plist"; }
[ "$(value CFBundleIdentifier)" = org.omoiapp.Omoi ] || fail "設定の引き継ぎに必要な識別子が違います"
[ "$(value LSMinimumSystemVersion)" = 14.0 ] || fail "最低対応OS"
[ "$(value CFBundleIconFile)" = AppIcon.icns ] || fail "CFBundleIconFile"
[ "$(value CFBundleExecutable)" = WhatGrew ] && [ -x "$executable" ] || fail "実行ファイル"
[ "$(value LSUIElement)" = true ] || fail "メニューバー常駐"
codesign --verify --strict --verbose "$app"

swift - "$resources/AppIcon.icns" <<'SWIFT'
import AppKit
let sizes = NSImage(contentsOfFile: CommandLine.arguments[1])?.representations.compactMap { rep in
    rep.pixelsWide == rep.pixelsHigh ? rep.pixelsWide : nil
}.sorted()
guard sizes == [16, 32, 32, 64, 128, 256, 256, 512, 512, 1024] else {
    print("ICNS のサイズが不正です", sizes ?? [])
    exit(1)
}
SWIFT
rules="$resources/WhatGrew_WhatGrew.bundle/Contents/Resources/rules"
[ -d "$rules" ] || rules="$resources/WhatGrew_WhatGrew.bundle/rules"
diff -r "$root/Sources/WhatGrew/rules" "$rules" || fail "同梱ルール"
diff -r "$root/Sources/WhatGrew/sprites" "${rules%/rules}/sprites" || fail "同梱スプライト"
if [ "${2:-}" = --universal ]; then
  for arch in arm64 x86_64; do
    lipo -verify_arch "$arch" "$executable" || fail "Universal 2 ($arch)"
    xcrun vtool -arch "$arch" -show-build "$executable" | grep -Eq 'minos 14\.0$' || fail "$arch の最低対応OS"
  done
fi
echo "WhatGrew $(value CFBundleShortVersionString) · $(lipo -archs "$executable") · ICNS 10/10 · rules OK · sprites OK"
