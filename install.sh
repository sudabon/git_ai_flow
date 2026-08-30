#!/usr/bin/env bash
#
# install.sh — フックとシェル関数を ~/.git-hooks に配置する
#
# 設定ファイル（.zshrc など）の書き換えは行わない。
# 最後に追記すべき1行を表示するので、自分で貼ってください。
#
set -euo pipefail

SRC_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
DEST=${GIT_AI_HOOKS_DIR:-"$HOME/.git-hooks"}

echo "==> 配置先: $DEST"
mkdir -p "$DEST"

# --- フックの配置 -----------------------------------------------------------

if [ -e "$DEST/prepare-commit-msg" ]; then
  echo "!! $DEST/prepare-commit-msg は既に存在します"
  printf "   上書きしますか? [y/N] "
  read -r ans
  case "$ans" in
    [Yy]*) ;;
    *) echo "   スキップしました" ;;
  esac
  case "$ans" in
    [Yy]*) cp "$SRC_DIR/hooks/prepare-commit-msg" "$DEST/prepare-commit-msg" ;;
  esac
else
  cp "$SRC_DIR/hooks/prepare-commit-msg" "$DEST/prepare-commit-msg"
fi
chmod +x "$DEST/prepare-commit-msg"
echo "==> prepare-commit-msg を配置しました"

# --- シェル関数の配置 -------------------------------------------------------

cp "$SRC_DIR/git-ai.sh" "$DEST/git-ai.sh"
echo "==> git-ai.sh を配置しました"

# --- core.hooksPath の確認 --------------------------------------------------

CURRENT=$(git config --global --get core.hooksPath || true)

echo
if [ -z "$CURRENT" ]; then
  echo "次のコマンドで全リポジトリにフックを有効化できます:"
  echo
  echo "    git config --global core.hooksPath $DEST"
  echo
  echo "  ※ 全リポジトリの .git/hooks/ が無効になります。"
  echo "     特定リポジトリだけで試すなら、代わりにそのリポジトリで:"
  echo "         git config core.hooksPath $DEST"
elif [ "$CURRENT" = "$DEST" ]; then
  echo "core.hooksPath は既に $DEST に設定済みです。フックは有効です。"
else
  echo "!! core.hooksPath が別の場所 ($CURRENT) に設定されています。"
  echo "   既存の運用を壊さないよう、こちらでは変更していません。"
  echo "   使う場合は $CURRENT に prepare-commit-msg をコピーしてください:"
  echo
  echo "    cp $DEST/prepare-commit-msg $CURRENT/ && chmod +x $CURRENT/prepare-commit-msg"
fi

echo
echo "シェル関数 (gnb / gnbi / gprd) を使うには、~/.zshrc に次を追記:"
echo
echo "    source $DEST/git-ai.sh"
echo
echo "完了しました。"
