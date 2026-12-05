#!/usr/bin/env bash
#
# git-ai.sh — claude -p と git を繋ぐシェル関数群
#
# ~/.zshrc あるいは ~/.bashrc に以下を追記して読み込む:
#   source ~/.git-hooks/git-ai.sh
#
# bash / zsh の両方で動く書き方にしてある。
#
# 提供する関数:
#   gnb <作業内容>   作業内容からブランチ名を生成して git switch -c
#   gnbi <issue番号>  GitHub Issue からブランチ名を生成して git switch -c
#   gprd             現在のブランチの差分から PR タイトルと本文を出力（作成はしない）
#
# 環境変数:
#   GIT_AI_MODEL=haiku   使うモデル
#   GIT_AI_BARE=1        --bare を付けて高速起動（要 ANTHROPIC_API_KEY）
#   GIT_AI_BASE=main     PR の比較先ブランチ（既定 main）

# --- 内部ヘルパー -----------------------------------------------------------

_git_ai_flags() {
  # 共通フラグを1行のスペース区切りで返す（呼び出し側で配列に展開する）
  printf -- '-p'
  [ -n "${GIT_AI_MODEL:-}" ] && printf -- ' --model %s' "$GIT_AI_MODEL"
  [ -n "${GIT_AI_BARE:-}" ]  && printf -- ' --bare'
  printf -- ' --permission-mode dontAsk --max-turns 1'
}

_git_ai_check() {
  if ! command -v claude >/dev/null 2>&1; then
    echo "claude コマンドが見つかりません" >&2; return 1
  fi
  if ! command -v jq >/dev/null 2>&1; then
    echo "jq が必要です (brew install jq)" >&2; return 1
  fi
  return 0
}

# --- ブランチ名の生成 -------------------------------------------------------

_git_ai_branch_prompt='入力はこれから実装する作業内容。git のブランチ名を1つ提案する。

- 形式は <type>/<英小文字kebab-case>。type は feat|fix|refactor|chore|docs|test|perf のいずれか。
- 入力が日本語でも、ブランチ名は必ず英語に訳した kebab-case にする。
- 関数名・パッケージ名などの識別子が入力に含まれる場合は、訳さず小文字化して使う。
- 記号は / と - のみ。全体50文字以内。
- 説明や候補の列挙はせず、指定されたJSONスキーマに従って1つだけ返す。'

_git_ai_branch_schema='{"type":"object","properties":{"branch":{"type":"string"}},"required":["branch"]}'

# gnb <作業内容...>
gnb() {
  _git_ai_check || return 1
  if [ $# -eq 0 ]; then
    echo "使い方: gnb <これからやる作業の説明>" >&2; return 1
  fi

  local flags name ans
  # shellcheck disable=SC2206
  local flag_arr=($(_git_ai_flags))

  echo "ブランチ名を生成中..." >&2
  name=$(claude "${flag_arr[@]}" \
           --output-format json \
           --json-schema "$_git_ai_branch_schema" \
           --append-system-prompt "$_git_ai_branch_prompt" \
           "作業内容: $*" 2>/dev/null \
         | jq -r '.structured_output.branch // empty')

  if [ -z "$name" ]; then
    echo "生成に失敗しました" >&2; return 1
  fi

  printf '→ %s\nこのブランチを作成しますか? [Y/n] ' "$name"
  read -r ans
  case "$ans" in
    [Nn]*) echo "中止しました"; return 0 ;;
  esac

  git switch -c "$name"
}

# gnbi <issue番号>
gnbi() {
  _git_ai_check || return 1
  if ! command -v gh >/dev/null 2>&1; then
    echo "gh コマンドが必要です" >&2; return 1
  fi
  if [ $# -ne 1 ]; then
    echo "使い方: gnbi <issue番号>" >&2; return 1
  fi

  local issue body
  issue=$1
  body=$(gh issue view "$issue" --json title,body -q '.title + "\n\n" + .body' 2>/dev/null) || {
    echo "Issue #$issue を取得できませんでした" >&2; return 1
  }

  # ブランチ名に issue 番号を残したいので prefix を渡す
  gnb "Issue #${issue}: ${body}"
}

# --- PR タイトル / 本文の生成（作成はしない） --------------------------------

gprd() {
  _git_ai_check || return 1

  local base log diff
  base=${GIT_AI_BASE:-main}

  if ! git rev-parse --verify "$base" >/dev/null 2>&1; then
    echo "比較先ブランチ '$base' が見つかりません（GIT_AI_BASE で指定できます）" >&2
    return 1
  fi

  log=$(git log --no-merges --pretty=format:'- %s' "${base}..HEAD")
  if [ -z "$log" ]; then
    echo "${base} との差分コミットがありません" >&2; return 1
  fi
  diff=$(git diff --no-color "${base}...HEAD" -- . ':(exclude)*.sum' ':(exclude)*.lock' \
         | head -c 80000 | iconv -c -f UTF-8 -t UTF-8 2>/dev/null)

  echo "PR の説明を生成中..." >&2
  # shellcheck disable=SC2206
  local flag_arr=($(_git_ai_flags))

  # --tools "" と --strict-mcp-config でツールを無効化する。差分は切り詰めているため、
  # ツールが使えるとモデルが続きを読もうとして --max-turns 1 で失敗する。
  printf 'コミット一覧:\n%s\n\n差分:\n%s' "$log" "$diff" \
  | claude "${flag_arr[@]}" \
      --tools "" --strict-mcp-config \
      --append-system-prompt '入力はブランチのコミット一覧と差分。日本語のプルリクエスト説明を Markdown で返す。

構成は次の通り:
1行目に `# <日本語のタイトル・全角40文字以内>`
その下に `## 変更内容` として箇条書き（最大6項目）
その下に `## 確認事項` としてレビュー時に見てほしい点を箇条書き（最大3項目）

- 識別子は翻訳せず原文のまま使う。
- 差分から読み取れないこと（背景、経緯、Issue番号）は書かない。
- 前置きやコードフェンスで全体を囲むことはしない。
- ツールは使えない。入力だけで答え、ツール呼び出しの記法は書かない。差分は途中で切れていることがあるので、その場合はコミット一覧も合わせて全体を要約する。' \
    2>/dev/null
}
