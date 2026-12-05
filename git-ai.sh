#!/usr/bin/env bash
#
# git-ai.sh — AI CLI (claude / codex / agy) と git を繋ぐシェル関数群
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
#   GIT_AI_AGENT=claude         使うエージェント（claude / codex / agy。既定 claude）
#   GIT_AI_MODEL=...            全エージェント共通でモデルを上書き（空文字指定でCLI既定を使用）
#   GIT_AI_MODEL_CLAUDE=haiku   claude 用の既定モデル
#   GIT_AI_MODEL_CODEX=gpt-6-luna         codex 用の既定モデル
#   GIT_AI_MODEL_AGY=gemini-4-hydrogen    agy 用の既定モデル
#   GIT_AI_EFFORT=low           agy の推論強度（既定 low）
#   GIT_AI_BARE=1               claude に --bare を付けて高速起動（要 ANTHROPIC_API_KEY）
#   GIT_AI_BASE=main            PR の比較先ブランチ（既定 main）

# --- 内部ヘルパー -----------------------------------------------------------

_git_ai_agent() {
  local agent="${GIT_AI_AGENT:-claude}"
  case "$agent" in
    claude|codex|agy) printf '%s' "$agent" ;;
    *)
      echo "未対応の GIT_AI_AGENT です: '$agent'（claude / codex / agy のいずれかを指定してください）" >&2
      return 1
      ;;
  esac
}

_git_ai_model() {
  local agent="$1"
  if [ "${GIT_AI_MODEL+x}" = "x" ]; then
    printf '%s' "$GIT_AI_MODEL"
    return 0
  fi
  case "$agent" in
    claude) printf '%s' "${GIT_AI_MODEL_CLAUDE-haiku}" ;;
    codex)  printf '%s' "${GIT_AI_MODEL_CODEX-gpt-6-luna}" ;;
    agy)    printf '%s' "${GIT_AI_MODEL_AGY-gemini-4-hydrogen}" ;;
  esac
}

_git_ai_check() {
  local agent
  agent=$(_git_ai_agent) || return 1
  if ! command -v "$agent" >/dev/null 2>&1; then
    echo "$agent コマンドが見つかりません" >&2; return 1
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
- 説明や候補の列挙はせず、指定されたJSONスキーマに従って1つだけ返す。
- ツールは使えない。入力だけで答える。'

_git_ai_branch_schema='{"type":"object","properties":{"branch":{"type":"string"}},"required":["branch"],"additionalProperties":false}'

# gnb <作業内容...>
gnb() {
  _git_ai_check || return 1
  if [ $# -eq 0 ]; then
    echo "使い方: gnb <これからやる作業の説明>" >&2; return 1
  fi

  local agent model name ans err_file err_msg schema_file out_file full_prompt
  local args
  agent=$(_git_ai_agent) || return 1
  model=$(_git_ai_model "$agent")
  err_file=$(mktemp)
  schema_file=''
  out_file=''

  echo "ブランチ名を生成中 ($agent${model:+ / $model})..." >&2
  case "$agent" in
    claude)
      args=(-p --permission-mode dontAsk --max-turns 1 --tools "" --strict-mcp-config)
      [ -n "$model" ] && args+=(--model "$model")
      [ -n "${GIT_AI_BARE:-}" ]  && args+=(--bare)
      name=$(claude "${args[@]}" \
               --output-format json \
               --json-schema "$_git_ai_branch_schema" \
               --append-system-prompt "$_git_ai_branch_prompt" \
               "作業内容: $*" 2>"$err_file" \
             | jq -r '.structured_output.branch // empty' 2>/dev/null)
      ;;
    codex)
      schema_file=$(mktemp)
      out_file=$(mktemp)
      printf '%s' "$_git_ai_branch_schema" > "$schema_file"
      args=(exec --ephemeral --sandbox read-only --color never --output-schema "$schema_file" -o "$out_file")
      [ -n "$model" ] && args+=(-m "$model")
      printf '作業内容: %s\n' "$*" \
        | codex "${args[@]}" "$_git_ai_branch_prompt" >/dev/null 2>"$err_file"
      name=$(jq -r '.branch // empty' "$out_file" 2>/dev/null)
      ;;
    agy)
      args=(--disable-slash-commands --output-format json --effort "${GIT_AI_EFFORT:-low}" --json-schema "$_git_ai_branch_schema")
      [ -n "$model" ] && args+=(--model "$model")
      full_prompt=$(printf '%s\n\n作業内容: %s' "$_git_ai_branch_prompt" "$*")
      name=$(agy "${args[@]}" -p "$full_prompt" 2>"$err_file" \
             | jq -r '.structured_output.branch // empty' 2>/dev/null)
      ;;
  esac

  err_msg=$(cat "$err_file" 2>/dev/null)
  rm -f "$err_file" "$schema_file" "$out_file"

  if [ -z "$name" ]; then
    echo "生成に失敗しました" >&2
    [ -n "$err_msg" ] && printf '%s\n' "$err_msg" >&2
    return 1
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

_git_ai_pr_prompt='入力はブランチのコミット一覧と差分。日本語のプルリクエスト説明を Markdown で返す。

構成は次の通り:
1行目に `# <日本語のタイトル・全角40文字以内>`
その下に `## 変更内容` として箇条書き（最大6項目）
その下に `## 確認事項` としてレビュー時に見てほしい点を箇条書き（最大3項目）

- 識別子は翻訳せず原文のまま使う。
- 差分から読み取れないこと（背景、経緯、Issue番号）は書かない。
- 前置きやコードフェンスで全体を囲むことはしない。
- ツールは使えない。入力だけで答え、ツール呼び出しの記法は書かない。差分は途中で切れていることがあるので、その場合はコミット一覧も合わせて全体を要約する。'

gprd() {
  _git_ai_check || return 1

  local agent model base log diff err_file out_file full_prompt rc
  local args
  agent=$(_git_ai_agent) || return 1
  model=$(_git_ai_model "$agent")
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

  echo "PR の説明を生成中 ($agent${model:+ / $model})..." >&2
  err_file=$(mktemp)
  out_file=''
  rc=0

  case "$agent" in
    claude)
      # --tools "" と --strict-mcp-config でツールを無効化する。差分は切り詰めているため、
      # ツールが使えるとモデルが続きを読もうとして --max-turns 1 で失敗する。
      args=(-p --permission-mode dontAsk --max-turns 1 --tools "" --strict-mcp-config)
      [ -n "$model" ] && args+=(--model "$model")
      [ -n "${GIT_AI_BARE:-}" ]  && args+=(--bare)
      printf 'コミット一覧:\n%s\n\n差分:\n%s' "$log" "$diff" \
        | claude "${args[@]}" --append-system-prompt "$_git_ai_pr_prompt" 2>"$err_file"
      rc=$?
      ;;
    codex)
      out_file=$(mktemp)
      args=(exec --ephemeral --sandbox read-only --color never -o "$out_file")
      [ -n "$model" ] && args+=(-m "$model")
      printf 'コミット一覧:\n%s\n\n差分:\n%s' "$log" "$diff" \
        | codex "${args[@]}" "$_git_ai_pr_prompt" >/dev/null 2>"$err_file"
      rc=$?
      if [ "$rc" -eq 0 ] && [ -s "$out_file" ]; then
        cat "$out_file"
      fi
      ;;
    agy)
      args=(--disable-slash-commands --output-format text --effort "${GIT_AI_EFFORT:-low}")
      [ -n "$model" ] && args+=(--model "$model")
      full_prompt=$(printf '%s\n\nコミット一覧:\n%s\n\n差分:\n%s' "$_git_ai_pr_prompt" "$log" "$diff")
      agy "${args[@]}" -p "$full_prompt" 2>"$err_file"
      rc=$?
      ;;
  esac

  if [ "$rc" -ne 0 ]; then
    echo "PR の説明生成に失敗しました ($agent, exit $rc)" >&2
    [ -s "$err_file" ] && cat "$err_file" >&2
  fi
  rm -f "$err_file" "$out_file"
  return "$rc"
}
