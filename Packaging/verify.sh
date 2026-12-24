#!/bin/sh
# 展開済みのアプリと読み取り専用DMGの両方で実行できる検査。
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd -P)
app=${1:?WhatGrew.app のパスを指定してください}
shift
expected_sdk=""
universal=false
while [ "$#" -gt 0 ]; do
  case "$1" in
    --built-with)
      [ "$#" -ge 2 ] || { echo "検査失敗: --built-with に SDK バージョンを指定してください" >&2; exit 1; }
      expected_sdk=$2
      shift 2
      ;;
    --universal)
      universal=true
      shift
      ;;
    *)
      echo "検査失敗: 不明なオプション $1" >&2
      exit 2
      ;;
  esac
done
plist="$app/Contents/Info.plist"
resources="$app/Contents/Resources"
executable="$app/Contents/MacOS/WhatGrew"

fail() { echo "検査失敗: $*" >&2; exit 1; }
value() { plutil -extract "$1" raw -o - "$plist"; }
[ "$(value CFBundleIdentifier)" = org.omoiapp.Omoi ] || fail "設定の引き継ぎに必要な識別子が違います"
[ "$(value LSMinimumSystemVersion)" = 14.0 ] || fail "最低対応OS"
[ "$(value CFBundleIconFile)" = AppIcon.icns ] || fail "CFBundleIconFile"
[ "$(value CFBundleExecutable)" = WhatGrew ] && [ -x "$executable" ] || fail "実行ファイル"
[ "$(value LSUIElement)" = false ] || fail "Dock 表示"
codesign --verify --strict --verbose "$app"
# 別のMacで配布物を検証する場合は、検証側のSDKとの一致を求めない。
if [ -n "$expected_sdk" ]; then
  for arch in $(lipo -archs "$executable"); do
    build_info=$(xcrun vtool -arch "$arch" -show-build "$executable")
    printf '%s\n' "$build_info" | grep -Eq 'minos 14\.0$' || fail "$arch の最低対応OS"
    actual=$(printf '%s\n' "$build_info" | awk '$1 == "sdk" {print $2}')
    [ "$actual" = "$expected_sdk" ] || fail "$arch SDK $actual (expected $expected_sdk)"
  done
fi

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
if [ "$universal" = true ]; then
  for arch in arm64 x86_64; do
    lipo -verify_arch "$arch" "$executable" || fail "Universal 2 ($arch)"
    xcrun vtool -arch "$arch" -show-build "$executable" | grep -Eq 'minos 14\.0$' || fail "$arch の最低対応OS"
  done
fi
echo "WhatGrew $(value CFBundleShortVersionString) · $(lipo -archs "$executable") · ICNS 10/10 · rules OK · sprites OK"
