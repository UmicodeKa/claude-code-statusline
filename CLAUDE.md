# CLAUDE.md

このファイルは、このリポジトリで作業するコーディングエージェント向けの案内です。

## このリポジトリについて

Claude Code の statusline を描画するシェルスクリプトです。macOS 版 (`statusline-macos.sh`) と Linux 版 (`statusline-linux.sh`) は仕様を共有し、実装はプラットフォーム依存の部分 (ロック機構、`stat` の書式など) だけが異なります。両者は同じ入力に対して同一の出力を返すことが要件です。片方だけを編集すると出力が食い違いやすいため、これは人間とエージェントのどちらが編集する場合にも当てはまります。

| ドキュメント | 内容 |
| --- | --- |
| [docs/SPEC.md](docs/SPEC.md) | 出力仕様 (構造、各フィールド、色の閾値、設定項目) |
| [docs/DESIGN.md](docs/DESIGN.md) | 設計判断、変更時の注意点、採用しなかった案 |
| [tests/README.md](tests/README.md) | テストハーネスの構成と規約 |
| [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) | 開発環境と変更の手順 |

## 参照する Claude Code の公式ドキュメント

この statusline の仕様は Claude Code 側の仕様 (stdin の JSON、更新のタイミング、settings、テーマなど) に依存します。それらの正本は公式ドキュメントです。内容は転記せず、確かめたいときに次のページを開きます。

| ページ | URL | 主に参照する内容 |
| --- | --- | --- |
| Customize your status line | <https://code.claude.com/docs/en/statusline> | stdin の JSON の全フィールドとスキーマ、更新のタイミング (300ms の debounce、実行中のスクリプトの取り消し)、`COLUMNS` / `LINES`、ANSI 色や OSC 8 リンクの扱い |
| Settings files and precedence | <https://code.claude.com/docs/en/settings> | settings ファイルの場所と優先順位、`CLAUDE_CONFIG_DIR` |
| All settings | <https://code.claude.com/docs/en/settings-reference> | `statusLine` や `theme` などの各キーの仕様 |
| Configure your terminal | <https://code.claude.com/docs/en/terminal-config#match-the-color-theme> | テーマ (`theme`) の値、`auto` の挙動、custom テーマ (`~/.claude/themes/`) の形式と `base` |
| Environment variables | <https://code.claude.com/docs/en/env-vars> | Claude Code が読む環境変数 |
| ドキュメントの索引 | <https://code.claude.com/docs/llms.txt> | 上記にないページを探すときの一覧 |

## 変更の進め方

1. 編集前に `npm test` と `npm run check` を実行し、green であることを確認する (ベースライン)。失敗していたら、作業の前に報告する。
2. 共通仕様に関わる変更は macOS 版と Linux 版の両方に入れる。
3. 出力が変わる変更では、[docs/SPEC.md](docs/SPEC.md) と `tests/assertions/` の期待値を同じ変更で更新する。
4. 出力を変えないリファクタでは、既存のアサーションを書き換えない。既存ケースがそのまま pass することで出力不変を確認する。
5. 英語版のある日本語のドキュメント (`README.md`、`docs/SPEC.md`、`docs/DESIGN.md`、`docs/DEVELOPMENT.md`、`tests/README.md`) を変えたら、対応する `*.en.md` も同じ変更で更新する。日本語版が正本。見出し･表の行数･コードスパン･箇条書きの入れ子の食い違いは `tests/translation-parity.sh` が検出する。`CLAUDE.md` は英語版を作らない。
   `statusline.conf` のコメントは日英併記で、自動検出がないため、コメントを変えたら日本語と英語の両方の行を更新する。
6. コミットの前に毎回 `npm test` と `npm run check` を実行し、両方が成功してからコミットする。失敗したら出力を `tail` や `grep` で絞らずに読み、失敗したタスクをすべて直す。仕上げに `npm run preview` (ANSI 色を含む実出力の目視確認) も実行する。
   git hook も `pre-commit` で `npm run check`、`pre-push` で `npm run test:push` を実行し、失敗したら中断する。原因を直してやり直し、`--no-verify` で回避しない。`npm run check` は Git の index にあるファイルだけを見るため、新しいファイルは `git add` してから実行する。([詳細](docs/DEVELOPMENT.md#コミットと-push-の自動チェック))
7. PR の説明には、影響する SPEC のセクションと、出力が変わるかどうかを書く。

CI は Linux 版のみを実行します。macOS 版の変更はローカルの `npm test` で確認してください。回帰テストは実行できる側のスクリプトだけを検証するため、両版のドリフトは `npm test` に含まれる `tests/script-parity.sh` (OS 非依存、CI でも実行) で検出します。

## コードの書き方の原則

statusline 本体 (`statusline-*.sh`) は、一般的なシェルスクリプトの書き方と次の点で異なります。テスト (`tests/`) とスクリプト (`scripts/`) は対象外です。

- 描画は statusline の更新のたびに走るため、｢fork (外部コマンドの起動と `$(...)`) を増やさない｣｢異常があっても表示は続ける｣を、読みやすさより優先する。ネットワーク I/O については下の｢変更時に特に注意が要る箇所｣を参照。([詳細](docs/DESIGN.md#全体の構成))
- `set -e` / `set -u` を使わない。1 つのコマンドの失敗や未設定の変数の参照で描画全体が止まる。`set -o pipefail` も、パイプの終了ステータスが変わって `||` による既定値への切り替えが意図せず働くため使わない。テスト (`tests/*.sh`) は `set -euo pipefail` を使う。([詳細](docs/DESIGN.md#set--e-を使わない))
- 新しく足す関数の結果は `$(...)` で受けず、`printf -v` で呼び出し側の変数に書くか、グローバル変数 (`token_value`、`hl_out` など) で返す。
  `printf -v` で書く関数のローカル変数には関数ごとの接頭辞 (`_so_`、`_ci_` など) を付ける。bash の変数は動的スコープのため、呼び出し側と同じ名前だと関数自身のローカル変数に書いてしまう。既存の `$(...)` の呼び出し (`_fg`、`paint`、`truncate_branch` / `truncate_label`、`format_limit` など) は書き換えの対象にしない。([詳細](docs/DESIGN.md#スパークと残量の計算を-fork-せずに行う))
- 描画経路に新しく足す文字列の加工は、`sed` / `awk` / `cut` などの外部コマンドではなく、パラメータ展開 (`${var##*/}`、`${var:0:N}` など) で行う。既存の `awk` (`git_diff_stat` の numstat の集計、`spark_of` の小数の計算) は、パラメータ展開で置き換えられないためそのまま残す。
- 両版に共通のコードは、macOS の `/bin/bash` 3.2 で動く書き方にする。連想配列 (`declare -A`)、`mapfile` / `readarray`、`${var,,}` / `${var^^}`、負の添字 (`${arr[-1]}`)、`local -n`、`printf '%(...)T'`、`$EPOCHSECONDS` は使わない。
  この一覧は網羅的ではないため、共通部分を変えたら macOS で `npm test` (macOS 版を `/bin/bash` で実行する) を通して確かめる。named fd (`exec {fd}>...`) は Linux 版のロック処理でだけ使う。([詳細](docs/DESIGN.md#macos-版と-linux-版の差分))

## 変更時に特に注意が要る箇所

背景と守っているテストは [docs/DESIGN.md](docs/DESIGN.md) にまとめています。

- `maybe_git_fetch` の `>/dev/null 2>&1 </dev/null`: 外すと描画の command substitution がバックグラウンド fetch の完了を待ち、描画が数秒以上ブロックする。([詳細](docs/DESIGN.md#fetch-子プロセスの-fd-付け替え))
- `maybe_git_fetch` の 4 変数 (`GIT_TERMINAL_PROMPT=0` / `GIT_ASKPASS=/bin/true` / `SSH_ASKPASS=/bin/true` / `SSH_ASKPASS_REQUIRE=force`): 1 つでも外すと、SSH のパスフレーズやホスト鍵の確認が Claude Code の TUI に表示されてキー入力を奪う。([詳細](docs/DESIGN.md#認証プロンプトを抑える-4-つの環境変数))
- `maybe_git_fetch` の｢マーカー書き込み → ロック解放 → fetch 起動｣の順序: 入れ替えると Linux 版では fetch の子プロセスにロックの fd が引き継がれ、fetch 完了までロックが残る。([詳細](docs/DESIGN.md#marker--unlock--spawn-の順序))
- マーカー書き込み失敗時に fetch を起動しないガード: 外すと間引きの基点が残らず、描画のたびに fetch が起動する。([詳細](docs/DESIGN.md#マーカー書き込み失敗時に-fetch-しない))
- PR の状態表示の取得 (`maybe_pr_refresh` / `pr_spawn_refresh`) も `maybe_git_fetch` と同じ約束事 (fd の付け替え、git 用の 4 変数、marker → unlock → spawn、マーカー書き込み失敗時に起動しない) を守る。加えて gh 用の 3 変数と `unset GH_REPO GH_FORCE_TTY CLICOLOR_FORCE` を外さない。([詳細](docs/DESIGN.md#pr-子プロセスの-fd-付け替えと環境変数))
- `pr` の `.inflight` の後始末を EXIT の `trap` に移さない。bash 3.2 では `&` で起動したサブシェルの EXIT trap が走らず、印が残って 90 秒間取得が止まる。([詳細](docs/DESIGN.md#pr-の-inflight-の後始末を-trap-にしない))
- PR の取得の前倒し (`pr_refresh_claim`) は `.seen` → マーカーの順に書き、`.seen` を書けなければ前倒しで起動しない。入れ替えると `.seen` を書けない間に通常の取得まで先送りされ続け、ガードを外すと描画のたびに起動する。([詳細](docs/DESIGN.md#pr-の前倒しの-seen--マーカーの順序と保存失敗))
- 前倒しの判定 (`pr_early_due`) は stdin の `pr` の署名を前回の署名とだけ比べ、キャッシュとは比べない。比べると、両者が食い違ったまま続く間 (既定のブランチ、ブランチの切り替えの後など) 描画のたびに取得が起動する。判定は組み込みの `read` だけで行い、fork を足さない。([詳細](docs/DESIGN.md#pr-の前倒しは署名の変化だけを見る))
- 描画経路 (`git_ahead_behind` など) に同期 `git fetch` や追加の `git` / `gh` 呼び出しを足すと、ネットワーク I/O や fork が増えて描画が遅くなる。commit 列のハッシュ (`rev-parse --short HEAD`) と変更行数は、`layout_token` の `commit` で列を組み立てるときにだけ取る。([詳細](docs/DESIGN.md#描画経路にネットワーク-io-と余分な-git-呼び出しを入れない))
- 2 行目のトークンは値が空でも積む (`build_layout` の第 3 引数 `1`)。空なら省く扱いにすると｢2 行目は常に出力する｣が崩れるが、既存ケースでは表面化しない。([詳細](docs/DESIGN.md#2-行目のトークンは空でも積む))
- 設定ファイルの読み込み位置は、内部定数と clamp ブロックより前。後ろに移すと conf の不正値が丸められず、内部定数も conf で書き換えられるようになる。([詳細](docs/DESIGN.md#設定ファイルの読み込みブロック))
- clamp の順序は `RATE_CHART_LEN` → `POLL_INTERVAL_MAX_SEC` の計算 → `POLL_INTERVAL_SEC`。`POLL_INTERVAL_SEC` の上限は丸めた後のチャート長から決まるため、入れ替えると丸める前の値で上限を求めてしまう。([詳細](docs/DESIGN.md#間引き間隔の-clamp))
- rate の `rate-now` の読み書き (`rate_now_resolve`) は `history_push` のロックの中から呼び、履歴の追記と 1 つのロックで行う。ロックを分けると取り合いの待ちが 2 回分になり、ロックの外で決めた採用値で、ほかのセッションが書いた低い値を上書きしうる。追記するのは入力ではなく採用値。([詳細](docs/DESIGN.md#rate-now-と履歴を-1-つのロックで扱う))
- `rate-now` が読めるとき、`resets_at` が欠落した入力と保存値より古い窓の入力は、`rate-now` にも履歴にも書かない (`rate_record=0`)。書くと待機中のセッションの古い残量が履歴の枠を取り、チャートが戻る。例外は、`rate-now` が無い･読めないときと、欠落した入力で `rate-now` の窓が既に終わっているときで、どちらも履歴には書く。`rate-now` の値は `^[0-9]+$` で検査してから算術式に渡す。([詳細](docs/DESIGN.md#比べられない-rate-の入力を履歴に書かない))
- `HISTORY_DIR` の安全性チェック (symlink、所有 uid、mode 700): 外すと `/tmp` 上で他ユーザーが用意したディレクトリやリンクに書き込みうる。([詳細](docs/DESIGN.md#履歴ディレクトリの安全性チェック))
- `COLOR_SCHEME=auto` の判定 (`resolve_color_scheme`) を描画のたびに `jq` で行わない。OS の外観 (`defaults`) は端末のテーマと一致するとは限らないので見ない。判定結果を `${HISTORY_DIR}/color-scheme` に置き、`[[ cache -nt src ]]` がすべてのファイルで真のときだけ使う。
  `src -nt cache` に逆にすると同じ秒の変更を取りこぼす。読む前に作った一時ファイルの mtime を印にし、読んだファイルが印より厳密に古いときだけ書く。外すと、読んでからキャッシュを書くまでに秒をまたいだ変更を取りこぼす。
  キャッシュに settings.json のパスを持たせないと、`CLAUDE_CONFIG_DIR` の異なるセッションが判定結果を取り違える。`COLORFGBG` はキャッシュしない。([詳細](docs/DESIGN.md#color_schemeauto-の判定とキャッシュ))
- 色定義ブロック (`_fg` と `case "$COLOR_SCHEME"`) は両スクリプトで同一に保つ。`npm test` は実行できる側のスクリプトだけを検証するため、ドリフトは `tests/script-parity.sh` で検出する。([詳細](docs/DESIGN.md#色定義ブロックの両版一致))
- 冒頭の `export LC_ALL=C.UTF-8`: 外すと `${#var}` がバイト数換算になり、トリム位置が変わる。([詳細](docs/DESIGN.md#ロケール固定))
- 値の出力は `printf '%s'` を使い、`echo` は使わない。`echo` は値が `-n` や `-e` のとき出力が変わる。([詳細](docs/DESIGN.md#printf-s-の統一))
- Linux 版冒頭の bash 4.1+ チェック: named fd (`exec {fd}>...`) を使うため、外すと古い bash でパースエラーになる。([詳細](docs/DESIGN.md#linux-版の-bash-41-ゲート))
- `highlight` は空の文字列を塗らない: 外すと空の列が ESC だけの値になり、1 行目に余分な ` | ` が出る。`163-highlight-empty-columns` / `164-highlight-empty-line1` が検出する。([詳細](docs/DESIGN.md#highlight-は空の文字列を塗らない))
- トリムしてから `highlight` に通す: 逆にすると ANSI エスケープが文字数に数えられ、トリム位置が変わる。`152`〜`154` の `highlight-*-trim*` が検出する。([詳細](docs/DESIGN.md#トリムしてから-highlight-に通す))
- rate 表示の区切りはハイフン (`chart NN% - HH:MM`) で、括弧は使わない。weekly (`spark NN% - Mon`) も同じ `format_limit` で組み立てる。([詳細](docs/DESIGN.md#rate-のハイフン区切り))

## 公開リポジトリとしての注意

- 秘密情報やトークンをコミットしない。
- `/Users/<名前>/...` のような個人環境のパスを書かない。
- 非公開のリポジトリ、Issue、セッションへの参照を書かない。
- Claude Code 内部の関数名を書かない。配色の出典は｢Claude Code の light/dark テーマに合わせた配色｣と書く。
- 例には `my-project` や `my-session` のような架空の名前を使う。
- ドキュメントやコメントには、経緯よりも｢何が起きるか、なぜか｣を書く。

## コマンド

| コマンド | 内容 |
| --- | --- |
| `npm test` | 回帰テスト (`tests/regression.sh`) 、fetch 挙動テスト (`tests/git-fetch-behavior.sh`)、PR 取得の挙動テスト (`tests/pr-status-behavior.sh`)、rate 履歴の挙動テスト (`tests/rate-history-behavior.sh`)、カラースキームの自動判定の挙動テスト (`tests/color-scheme-behavior.sh`)、テストハーネスの起動環境の隔離チェック (`tests/harness-isolation.sh`)、両版の静的一致チェック (`tests/script-parity.sh`)、日英ドキュメントの同期チェック (`tests/translation-parity.sh`)、git hooks と検査対象の範囲のテスト (`tests/git-hooks.sh`) |
| `npm run test:push` | `npm test` のうち `test:isolation` 以外を並列に実行する (`pre-push` が使う) |
| `npm run preview` | ANSI 色付きの実出力を端末に表示する (`tests/e2e-preview.sh`) |
| `npm run check` | Markdown の整形チェック、markdownlint、ShellCheck |
| `npm run fix` | Markdown の整形と markdownlint の自動修正 |
