# git-ai-flow

`claude` / `codex` / `agy` を git に噛ませて、コミットメッセージ（日本語）とブランチ名（英語 kebab-case）の
入力を省くための小さな仕掛けです。

## 中身

```
git-ai-flow/
├── install.sh                  ~/.git-hooks に配置するインストーラ
├── hooks/prepare-commit-msg    コミットメッセージの下書きを自動生成する git フック
└── shell/git-ai.sh             gnb / gnbi / gprd のシェル関数
```

## 前提

- 使うエージェントの CLI にログイン済みであること（`claude` / `codex` / `agy` のいずれか。既定は `claude`）
- `jq`（ブランチ名生成の JSON パースに使用）— `brew install jq`
- `gh`（`gnbi` を使う場合のみ）

## インストール

```bash
unzip git-ai-flow.zip
cd git-ai-flow
bash install.sh
```

`~/.git-hooks/` にファイルを置くだけで、シェル設定ファイルは書き換えません。
最後に表示される 2 つのコマンドを自分で実行してください。

```bash
# 全リポジトリでフックを有効化（.git/hooks/ は無効になる点に注意）
git config --global core.hooksPath ~/.git-hooks

# シェル関数の読み込み（~/.zshrc に追記）
source ~/.git-hooks/git-ai.sh
```

まず 1 リポジトリだけで試すなら、グローバル設定ではなくそのリポジトリで
`git config core.hooksPath ~/.git-hooks` を実行してください。

## 使い方

### コミットメッセージ

いつも通り `git commit` と打つだけです。エディタが生成済みの下書きで開きます。

```
feat: 配車APIのレスポンスにETAを追加

# ^^^ 上の下書きは自動生成です。自由に書き換えてください。
# 生成を止めたいときは GIT_AI_SKIP=1 git commit
```

`git commit -m "..."` のようにメッセージを直接指定した場合、merge、squash、
`--amend` のときは生成されません。1 回だけ止めたいときは `GIT_AI_SKIP=1 git commit`。

### ブランチ名

```bash
$ gnb 配車APIのレスポンスにETAを追加する
ブランチ名を生成中...
→ feat/add-eta-to-dispatch-response
このブランチを作成しますか? [Y/n] y
Switched to a new branch 'feat/add-eta-to-dispatch-response'

$ gnbi 42          # GitHub Issue #42 の内容からブランチ名を生成
```

### PR の説明

```bash
$ gprd                      # main との差分から PR タイトル・本文を標準出力に
$ GIT_AI_BASE=develop gprd  # 比較先を変える
$ gprd > /tmp/pr.md && gh pr create --body-file /tmp/pr.md
```

`gprd` は出力するだけで PR は作りません。内容を確認してから `gh pr create` に渡してください。

## 環境変数

| 変数 | 説明 |
| --- | --- |
| `GIT_AI_AGENT` | 使うエージェント（`claude` / `codex` / `agy`、既定 `claude`） |
| `GIT_AI_SKIP=1` | そのコミットだけ生成をスキップ |
| `GIT_AI_MODEL` | 全エージェント共通でモデルを上書き（未指定なら `GIT_AI_AGENT` に応じた軽量モデルを自動選択。空文字 `GIT_AI_MODEL=""` で各CLIの既定モデルを使用） |
| `GIT_AI_MODEL_CLAUDE` | `claude` 用の既定モデル（既定 `haiku`） |
| `GIT_AI_MODEL_CODEX` | `codex` 用の既定モデル（既定 `gpt-6-luna`） |
| `GIT_AI_MODEL_AGY` | `agy` 用の既定モデル（既定 `gemini-4-hydrogen`） |
| `GIT_AI_EFFORT` | `agy` の推論強度（`low` / `medium` / `high` など、既定 `low`） |
| `GIT_AI_TIMEOUT` | 生成のタイムアウト秒数（既定 30） |
| `GIT_AI_MAX_BYTES` | フックに渡す diff の最大バイト数（既定 60000） |
| `GIT_AI_BARE=1` | `claude` に `--bare` を付けて高速起動（下記の注意あり） |
| `GIT_AI_BASE` | `gprd` の比較先ブランチ（既定 `main`） |

エージェント切り替えの例（`GIT_AI_AGENT` を指定するだけで対応する軽量モデルが自動選択されます）:

```bash
GIT_AI_AGENT=codex git commit                         # gpt-6-luna を自動選択
GIT_AI_AGENT=agy gnb ログイン機能を追加                # gemini-4-hydrogen を自動選択
GIT_AI_AGENT=agy GIT_AI_MODEL=gemini-4-neon gprd      # 1回だけモデルを上書き
```

エージェントごとの既定モデルを好みに変えたい場合は、`~/.bash_profile` や `~/.zshrc` に個別の変数を書けます:

```bash
export GIT_AI_MODEL_CLAUDE=haiku
export GIT_AI_MODEL_CODEX=gpt-6.1-terra
export GIT_AI_MODEL_AGY=gemini-4-hydrogen
```

## 設計上の判断

**失敗時はエラーを出して中止する。** `claude` が無い、利用制限・認証エラー、タイムアウト、空応答などの場合はエラー内容を表示して非 0 で終了し、エディタを起動しません。手動でコミットしたいときは `GIT_AI_SKIP=1 git commit` でスキップできます。

**diff はパイプで渡す。** Claude 側に `git diff` を実行させると、ツール呼び出しのラウンド
トリップが増えて遅くなります。標準入力で渡せばツール実行ゼロ・1 ターンで完結します。

**実行は人間。** `--allowedTools "Bash(git commit *)"` で Claude 自身にコミットさせる形も
書けますが、`-p` では確認の余地がありません。生成はさせるが、確定は自分でという境界を守っています。

**識別子は訳させない。** プロンプトで明示しています。これが無いと `DispatchHandler` が
「配車ハンドラ」に訳され、`git log --grep` で引けなくなります。

**Claude Code の中では動かない。** Claude Code が `git commit` を実行するとき、
フックの中でさらに `claude` が起動して二重になります。`CLAUDECODE` 環境変数で検出して
スキップしています。

## 注意点

**`--bare` と認証。** `--bare` は CLAUDE.md・hooks・MCP・skills の読み込みを全部スキップ
するので起動が速くなりますが、**サブスクのログイン情報（OAuth）を読まなくなります**。
使うには `ANTHROPIC_API_KEY` を環境変数で渡す必要があり、課金も API 側になります。
まずは `--bare` なしで試して、遅さが気になってから検討してください。

**macOS の `timeout`。** macOS には `timeout` が無いので、フックは `gtimeout`
（`brew install coreutils`）にフォールバックします。どちらも無い場合はタイムアウトなしで動きます。

**`core.hooksPath` は全リポジトリに効く。** これを設定すると各リポジトリの
`.git/hooks/` が読まれなくなります。既に lefthook や husky を使っているリポジトリがあるなら、
グローバル設定は避けて、リポジトリ単位で設定するか、既存のフック管理ツール側から
`~/.git-hooks/prepare-commit-msg` を呼び出す形にしてください。

**コスト。** diff が大きいリポジトリでは毎コミットのトークン消費が効いてきます。
ロックファイルや生成コードは除外済みですが、必要に応じて `hooks/prepare-commit-msg` の
`':(exclude)...'` の行を足してください。

## カスタマイズしたくなる場所

- **文体** — `hooks/prepare-commit-msg` の `SYSTEM_PROMPT`。
  体言止めが好みなら、例文を「配車APIのレスポンスへのETA追加」に書き換えれば寄ります。
- **文字数** — 同じく `SYSTEM_PROMPT` の「全角35文字以内」。
  `git log --oneline` や GitHub の一覧で折り返さない幅として設定しています。
- **type の種類** — Conventional Commits を使っていないなら、`<type>: ` の指定ごと消してください。
- **ブランチ名の規則** — `shell/git-ai.sh` の `_git_ai_branch_prompt`。
  `feat/` ではなく `feature/` 派なら、ここを書き換えます。
