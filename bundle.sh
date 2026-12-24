#!/bin/sh
set -eu
cd "$(dirname "$0")"
if [ "$#" = 0 ]; then
  app="$PWD/.build/WhatGrew.app"
elif [ "$#" = 2 ] && [ "$1" = --universal ]; then
  app="$2/WhatGrew.app"
  [ ! -e "$app" ] && [ ! -L "$app" ] || { echo "出力先が使用中です。" >&2; exit 1; }
  set -- --arch arm64 --arch x86_64 --scratch-path .build/packaging
else
  echo "Usage: sh bundle.sh [--universal output-directory]" >&2
  exit 2
fi
# SwiftPM が最低対応OSを SDK として記録すると、AppKit が旧式の部品を描画する。
sdk=$(xcrun --sdk macosx --show-sdk-version)
build_release() {
  swift build -c release "$@" -Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "$sdk"
}
build_release "$@"
bin=$(build_release "$@" --show-bin-path)
if [ "$#" -gt 0 ]; then
  case "$(lipo -archs "$bin/WhatGrew")" in
    "arm64 x86_64"|"x86_64 arm64") ;;
    *) echo "Universal 2 ビルドに失敗しました。" >&2; exit 1 ;;
  esac
fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
# 起動中の実行ファイルに上書きすると、macOSが署名の不一致とみなして終了させる。別ファイルを作って置き換える。
tmp=$(mktemp "$app/Contents/MacOS/.WhatGrew.XXXXXX")
trap 'rm -f "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
cp -p "$bin/WhatGrew" "$tmp"
mv -f "$tmp" "$app/Contents/MacOS/WhatGrew"
trap - EXIT HUP INT TERM
ditto "$bin/WhatGrew_WhatGrew.bundle" "$app/Contents/Resources/WhatGrew_WhatGrew.bundle"
icons="$bin/AppIcon.iconset"
mkdir -p "$icons"
for size in 16 32 128 256 512; do
  name="$icons/icon_${size}x${size}"
  sips -z "$size" "$size" Packaging/AppIcon.png --out "$name.png" >/dev/null
  double=$((size * 2))
  sips -z "$double" "$double" Packaging/AppIcon.png --out "$name@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/AppIcon.icns"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>WhatGrew</string>
<key>CFBundleDisplayName</key><string>WhatGrew</string>
<key>CFBundleIdentifier</key><string>org.omoiapp.Omoi</string>
<key>CFBundleExecutable</key><string>WhatGrew</string>
<key>CFBundleIconFile</key><string>AppIcon.icns</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleDevelopmentRegion</key><string>ja</string>
<key>CFBundleLocalizations</key><array><string>ja</string><string>en</string></array>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><false/>
</dict></plist>
PLIST
codesign --force --options runtime --sign - "$app"
sh Packaging/verify.sh "$app" --built-with "$sdk"
echo "$app"
