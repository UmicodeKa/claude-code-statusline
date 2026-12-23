日本語 | [🌍 English version here](./DEVELOPMENT.en.md)

# 開発ガイド

このドキュメントは、オーナーとコーディングエージェント向けに、開発環境の準備と変更の進め方をまとめたものです。このリポジトリは Issue や Pull Request を受け付けていません (方針は [README.md](../README.md#開発者向け) を参照)。

## 関連ドキュメント

| ドキュメント | 内容 |
| --- | --- |
| [README.md](../README.md) | 利用者向けの導入方法と設定 |
| [SPEC.md](SPEC.md) | 出力仕様 (区切り、並び、トリム、色など観測できる振る舞い) |
| [DESIGN.md](DESIGN.md) | 設計判断の理由と、外すと不具合につながる実装上の注意点 |
| [tests/README.md](../tests/README.md) | テストハーネスの構成と fixture･assertion の書き方 |

## 基本の考え方

このリポジトリには macOS 版 (`statusline-macos.sh`) と Linux 版 (`statusline-linux.sh`) の 2 本のスクリプトがあります。

- 2 本は**仕様を共有し、実装はプラットフォーム依存の部分だけが異なります** (日付･ファイル時刻の取得コマンド、排他制御の方式など)。
- 同じ入力に対して 2 本は同一の出力を返すことが要件です。片方だけを変更すると出力がずれやすいため、共通の仕様に関わる変更は両方のスクリプトに入れます。
- リファクタリングや堅牢化など出力を変えない変更では、既存の assertion (`tests/assertions/*`) を書き換えません。既存のテストがそのまま通ることが、出力が変わっていないことの確認になります。
- 出力を変える変更では、[SPEC.md](SPEC.md) と該当する assertion を同じ変更で更新します。
- 判断の基準は変更範囲の広さではなく、既存ケースが 1 つも落ちないかどうかです。既存の assertion を変えずに `npm test` が通るリファクタは、機能追加と同じ変更に含めてかまいません。範囲が小さくても出力が変わる変更は、単独で確認します。

## 開発環境の準備

### 必要なもの

- bash と `jq` (スクリプトの実行とテストに必要)
- `git`
- Node.js と npm
- ShellCheck 0.11.0 以上 (`npm run check` に必要。macOS は `brew install shellcheck`。Linux は apt の版が古いことがあるため、[GitHub Releases](https://github.com/koalaman/shellcheck/releases) のバイナリを入れる)

Node.js は Markdown の lint (`markdownlint-cli2`) と整形、npm スクリプトの並列･直列実行 (`npm-run-all2`) のためだけに使います。statusline スクリプト本体は Node.js に依存しません。

### セットアップ

```sh
git clone https://github.com/UmicodeKa/claude-code-statusline.git
cd claude-code-statusline
npm ci
```

`npm ci` を実行すると `prepare` スクリプト (`scripts/setup-hooks.mjs`) が走り、`git config core.hooksPath .githooks` を設定して同梱の git hooks を有効にします。

- リポジトリ固有 (local スコープ) の `core.hooksPath` が、存在しない場所か、このリポジトリの `.githooks` を絶対パスなど別の表記で指している場合は、相対パスの `.githooks` に直します。絶対パスのままだと、ディレクトリ名を変えたときに hooks が警告なしに動かなくなるためです。
- 実在する別のディレクトリや global スコープの値など、独自の設定は上書きせず、警告を表示します。その場合に hooks を有効にするには `git config --local --replace-all core.hooksPath .githooks` を手動で実行します。
- `.git` が無い環境や `git` が無い環境では何もせず、インストール自体は失敗しません。

### ブランチ名の規則

`.githooks/reference-transaction` がブランチ作成時に名前を確認し、規則に合わない名前のブランチ作成を拒否します。許可されているのは次のとおりです。

- 接頭辞 `feature/`、`release/`、`hotfix/`、`dependabot/` で始まる名前
- `main`

確認対象は新規作成のみで、既存ブランチへのコミットやリネーム (`git branch -m`) は対象外です。

```sh
git switch -c feature/your-topic
```

### コミットと push の自動チェック

git hooks が次のコマンドを実行し、失敗したらコミットや push を中断します。

| hook | 実行内容 |
| --- | --- |
| `pre-commit` | `npm run check` |
| `pre-push` | `npm run test:push` (リモートブランチを削除するだけの push では省く) |

- hook は検査だけを行い、ファイルを書き換えません。違反を直したら、ステージし直してからコミットします。
- `npm run check` の対象は、Git の index にあるファイルだけです。`issues/` の下書きのように `.gitignore` で除外したファイルや、まだ `git add` していないファイルの違反では止まりません。
- `npm run fix` と編集時の自動整形 (`scripts/format-file.mjs`) は、`issues/` の下書きや未追跡の Markdown も対象にします。
- 検査するのはコミットや push の内容ではなく、作業ツリーにあるファイルの内容です。管理下のファイルは、ステージしていない変更の違反でも止まります。逆に、修正のステージ漏れや、チェックアウトしていないブランチの push では違反を見逃します。
- `npm run test:push` は、`npm test` から時間のかかる `test:isolation` を除き、残りを並列に実行します。`test:isolation` は CI と、コミット前に手で実行する `npm test` で確認します。
- `node_modules` が必要です。新しい worktree では先に `npm ci` を実行します。
- `--no-verify` で回避しません。macOS 版のテストは CI で実行されないため、`pre-push` が唯一の自動チェックです。

### コミットメッセージのテンプレート

コミットメッセージは `.gitmessage` のテンプレートに沿って、`<種類>[(スコープ)]: <内容>` の形式で書きます。種類には絵文字付きの接頭辞を使います (例 `🐛fix`、`✨feat`、`📝docs`、`♻️refactor`、`💚test`、`🔧ci`、`🧹chore`)。一覧と書き方の例はテンプレート内にあります。

テンプレートを有効にするには次を実行します。

```sh
git config commit.template .gitmessage
```

## よく使うコマンド

| コマンド | 内容 |
| --- | --- |
| `npm test` | 回帰テスト (`tests/regression.sh`) 、バックグラウンド fetch の挙動テスト (`tests/git-fetch-behavior.sh`)、PR の状態表示の取得の挙動テスト (`tests/pr-status-behavior.sh`)、rate 履歴の挙動テスト (`tests/rate-history-behavior.sh`)、カラースキームの自動判定の挙動テスト (`tests/color-scheme-behavior.sh`)、テストハーネスの起動環境の隔離チェック (`tests/harness-isolation.sh`)、両版の静的一致チェック (`tests/script-parity.sh`)、日本語版と英語版のドキュメントの同期チェック (`tests/translation-parity.sh`)、git hooks と検査対象の範囲のテスト (`tests/git-hooks.sh`) を順に実行 |
| `npm run test:push` | `npm test` のうち `test:isolation` 以外を並列に実行 (`pre-push` が使う) |
| `npm run preview` | 各 fixture の実出力を ANSI 色付きのまま端末に表示 (`tests/e2e-preview.sh`)。`--macos` / `--linux` で片方だけ表示できる (`bash tests/e2e-preview.sh --linux`) |
| `npm run check` | Markdown の整形チェックと lint、シェルスクリプトの ShellCheck (`scripts/lint-shell.sh`) を実行 |
| `npm run fix` | Markdown の整形と lint の自動修正を実行 |

テストの構成や fixture の追加方法は [tests/README.md](../tests/README.md) を参照してください。

## 変更の進め方

1. 変更を始める前に `npm test` を実行し、すべて通ることを確認します (ベースラインの確認)。
2. 変更する箇所に関係する [SPEC.md](SPEC.md) の節と [DESIGN.md](DESIGN.md) の注意点を確認します。
3. 両方のスクリプトに変更を入れます。
4. 出力を変える場合は、[SPEC.md](SPEC.md) と assertion を更新し、必要に応じて fixture を追加します。
5. 英語版のある日本語のドキュメント (`README.md`、`docs/SPEC.md`、`docs/DESIGN.md`、`docs/DEVELOPMENT.md`、`tests/README.md`) を変えたら、対応する `*.en.md` も同じ変更で更新します。日本語版が正本で、食い違ったときは日本語版を正とします。見出し･表の行数･コードスパン･箇条書きの入れ子の食い違いは `tests/translation-parity.sh` (`npm test` に含まれる) が検出します。
   `statusline.conf` のコメントは日英併記で、自動検出がないため、コメントを変えたら日本語と英語の両方の行を更新します。
6. 次の 3 つで確認します。
   - `npm test` がすべて通る
   - `npm run check` が通る (Markdown のエラーは `npm run fix` で直せるものが大半です。ShellCheck の指摘は手で直します)
   - `npm run preview` で、色を含む実際の表示を目で確認する

### macOS と Linux での確認

テストハーネスは、実行環境で動かせないほうのスクリプトのケースを skip します。skip の条件や CI 用の設定は [tests/README.md](../tests/README.md#実行環境と-skip) にまとめています。

- GitHub Actions (`.github/workflows/ci.yml`) は ubuntu 上で `lint` (`npm run check:ci`) と `test` (`npm test`) を実行します。CI で実行されるテストは Linux 版だけです。macOS 版は CI では skip されるため、macOS 版に関わる変更は手元の macOS で `npm test` を実行して確認します。
- macOS でも `brew install bash flock` で bash 4.1 以上と `flock` を入れると、ハーネスは Linux 版のケースも実行します。
  ただし Linux 版は GNU coreutils の `stat -c` と `date -d` を使い、macOS に入っている BSD 版の `stat` / `date` はこれらのオプションを受け付けません。
  そのため履歴ディレクトリの確認やリセット時刻 (`HH:MM`) の表示が成り立たず、Linux 版のケースは macOS 上では大半が失敗します。
- Linux 版の確認は CI か、Linux のコンテナや仮想マシン上で `npm test` を実行して行います。

## Markdown の整形

`npm run fix` は Markdown の句読点や括弧などの表記を統一します (半角の句読点を全角に、全角の括弧･英数字を半角に、といった変換)。変換規則は `scripts/format-markdown.mjs` にあります。

表記ゆれを手で直す必要はありません。気になったら `npm run fix` を実行します。

## シェルスクリプトの静的解析 (ShellCheck)

`npm run check` (`npm run lint:sh`) は、`scripts/lint-shell.sh` を通してリポジトリのシェルスクリプトを ShellCheck にかけます。`shellcheck` が見つからないときは、インストール方法を表示して失敗します。

- 対象は `git ls-files` で列挙する `*.sh`、テスト用の shim (`tests/lib/*-shim/*`)、git hooks (`.githooks/*`) です。まだ `git add` していないファイルと、`.gitignore` で除外したファイルは含みません。新しいスクリプトは、これらのパターンに合えば `git add` した時点で対象に入ります。`statusline.conf` は単純代入だけの雛形で、全行が未使用の変数の指摘 (SC2034) になるため対象外です。
- リポジトリのルートの `.shellcheckrc` が、`# shellcheck source=...` をそのファイルのディレクトリからの相対パスとして解決し (`source-path=SCRIPTDIR`)、`source` 先も追って検査する (`external-sources=true`) ように設定します。ShellCheck は検査するファイルのディレクトリから上にたどってこのファイルを探すため、エディタの拡張機能からも同じ設定で検査されます。
- 指摘は原則として直します。直すと挙動が変わる場合や、statusline 本体の描画経路の fork が増える場合に限り、`# shellcheck disable=SC2086 # <理由>` のように行単位で抑制し、同じ行に理由を書きます。`.shellcheckrc` での全体の抑制は使いません。
- ShellCheck は 0.11.0 以上を使います。0.10 以前は、0.11.0 で出なくなった指摘 (`A && B || C` の B が test コマンドのときの SC2015 など) を出し、テストの抑制に使っている SC2329 を知りません。CI はリリースのバイナリの v0.11.0 を sha256 で検証して入れます (`.github/workflows/ci.yml`)。
  手元と CI で版が違うと、結果が食い違うことがあります。`scripts/lint-shell.sh` は最初にバージョンを表示するので、それを比べ、CI の版を上げるか、両方で通るように直します。

## Pull Request の書き方

Pull Request の説明は、テンプレート (`.github/pull_request_template.md`) に沿って書きます。あわせて記載する内容は [CLAUDE.md](../CLAUDE.md) の｢変更の進め方｣を参照してください。

履歴サンプリングや間引きの定数 (`RATE_CHART_LEN` / `RATE_CHART_LEN_MAX` / `POLL_INTERVAL_SEC` / `LOCK_TIMEOUT_SEC` / `GIT_FETCH_INTERVAL_SEC` の既定値や推奨レンジ) を変える場合は、先に Issue で目的を整理します。

## ライセンス

このリポジトリは [0BSD](../LICENSE) ライセンスで公開されています。
