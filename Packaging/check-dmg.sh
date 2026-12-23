#!/bin/sh
# マウント後の実物を検査。一般配布には公証チケットとGatekeeperの合格も必須。
set -eu
case "${1:-}" in
  preview|signed|release) mode=$1 ;;
  *) echo "Usage: sh Packaging/check-dmg.sh preview|signed|release file.dmg" >&2; exit 2 ;;
esac
image=${2:?DMG のパスを指定してください}
scripts=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
requirement='anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists'

hdiutil verify -quiet "$image"
if [ "$mode" != preview ]; then
  codesign --verify --strict -R="$requirement" "$image"
fi
if [ "$mode" = release ]; then
  xcrun stapler validate "$image"
  spctl --assess --type open --context context:primary-signature --verbose "$image"
fi

mount=$(mktemp -d)
trap 'rmdir "$mount"' EXIT
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$mount" "$image" -quiet
trap 'hdiutil detach "$mount" -quiet && rmdir "$mount"' EXIT
[ "$(readlink "$mount/Applications")" = /Applications ] || { echo 'Applications リンクが不正です' >&2; exit 1; }
app="$mount/WhatGrew.app"
cmp "$scripts/FinderLayout" "$mount/.DS_Store"
cmp "$mount/.VolumeIcon.icns" "$app/Contents/Resources/AppIcon.icns"
sh "$scripts/verify.sh" "$app" --universal
if [ "$mode" != preview ]; then
  codesign --verify --strict -R="$requirement" "$app"
fi
if [ "$mode" = release ]; then
  # チケットは外側のDMGに添付する。中のアプリはGatekeeperの実行判定を確認。
  spctl --assess --type execute --verbose "$app"
fi
echo "DMG ($mode): OK"
