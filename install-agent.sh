#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
binary="$root/.build/WhatGrew.app/Contents/MacOS/WhatGrew"
skill="$root/skills/whatgrew"
if [ ! -x "$binary" ] || [ ! -f "$skill/SKILL.md" ]; then
  echo '最初に whatgrew で sh bundle.sh を実行してください。' >&2
  exit 1
fi

# 既存のコマンドやスキルは上書きしない。両ツールが同じ保存先でも再実行できる。
check_link() {
  if [ -e "$2" ] || [ -L "$2" ]; then
    if [ ! -L "$2" ] || [ "$(readlink "$2")" != "$1" ]; then
      echo "既存の $2 は変更しません。" >&2
      exit 1
    fi
  fi
}
install_link() {
  mkdir -p "$(dirname "$2")"
  if [ ! -L "$2" ]; then ln -s "$1" "$2"; fi
}

for action in check_link install_link; do
  "$action" "$binary" "$HOME/.local/bin/whatgrew"
  "$action" "$skill" "$HOME/.agents/skills/whatgrew"
  "$action" "$skill" "$HOME/.claude/skills/whatgrew"
done
echo 'WhatGrewのコマンドとCodex・Claude Code用スキルを設定しました。'
