#!/bin/sh
# 既定ではローカル確認用だけを生成。公証申請と公開は実行しない。
set -eu
cd "$(dirname "$0")"
mode=${1:-preview}
case "$mode" in
  preview) label="WhatGrew Preview" ;;
  signed)
    label=WhatGrew
    case "${DEVELOPER_ID:-}" in
      "Developer ID Application: "?*) ;;
      *) echo 'DEVELOPER_ID に Developer ID Application 証明書の名前を指定してください。' >&2; exit 1 ;;
    esac
    if ! security find-identity -v -p codesigning | awk -F '"' '{print $2}' | grep -Fxq "$DEVELOPER_ID"; then
      echo '指定された有効な Developer ID Application 証明書がありません。' >&2
      exit 1
    fi
    ;;
  *) echo "Usage: sh package.sh [preview|signed]" >&2; exit 2 ;;
esac

# 既存の開発用アプリや前回の成果物を上書きしない。
mkdir -p .build/packages
output=$(mktemp -d "$PWD/.build/packages/$mode.XXXXXX")
stage="$output/volume"
mkdir "$stage"
sh bundle.sh --universal "$stage"
app="$stage/WhatGrew.app"
version=$(plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist")
name="WhatGrew-$version-universal"
if [ "$mode" = signed ]; then
  codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID" "$app"
  file="$name-pending.dmg"
else
  file="$name-preview.dmg"
fi

ln -s /Applications "$stage/Applications"
cp "$app/Contents/Resources/AppIcon.icns" "$stage/.VolumeIcon.icns"
SetFile -a C "$stage"

# フォルダから直接圧縮すると .DS_Store が除外されるため、書き込み可能なイメージに配置する。
mount="$output/mount"
mkdir "$mount"
if diskutil image create from --help >/dev/null 2>&1; then
  diskutil image create from --format RAW --volumeName "$label" "$stage" "$output/volume.raw"
  diskutil image attach --mountOptions nobrowse --mountPoint "$mount" "$output/volume.raw"
else
  hdiutil create -fs HFS+ -srcowners off -srcfolder "$stage" -volname "$label" -format UDRW "$output/volume.dmg"
  hdiutil attach -nobrowse -noautoopen -mountpoint "$mount" "$output/volume.dmg"
fi
trap 'hdiutil detach -quiet "$mount"' EXIT
cp Packaging/FinderLayout "$mount/.DS_Store"
hdiutil detach -quiet "$mount"
trap - EXIT
if [ -f "$output/volume.raw" ]; then
  diskutil image create from --format UDZO "$output/volume.raw" "$output/$file"
else
  hdiutil convert "$output/volume.dmg" -format UDZO -o "$output/$file"
fi
if [ "$mode" = signed ]; then
  codesign --timestamp --sign "$DEVELOPER_ID" "$output/$file"
fi
sh Packaging/check-dmg.sh "$mode" "$output/$file"
if [ "$mode" = preview ]; then
  (cd "$output" && shasum -a 256 "$file" > "$file.sha256" && shasum -a 256 -c "$file.sha256")
  echo "ローカル確認用。一般配布には使用できません。"
else
  echo "Developer ID 署名済み。公証と最終検査は未実施です。"
fi
echo "$output/$file"
