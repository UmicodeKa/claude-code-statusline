#!/usr/bin/env bash
# git hooks (.githooks/)、hook を有効にする scripts/setup-hooks.mjs、検査の対象範囲のテスト。
#
#   pre-commit:* : `npm run check` が失敗したらコミットを中断する
#   pre-push:*   : `npm run test:push` が失敗したら push を中断する。リモートブランチの削除だけなら実行しない
#   setup:*      : 壊れた core.hooksPath を .githooks に直し、独自の設定は上書きしない
#   scope:*      : 検査は Git の index にあるファイルだけを見て、整形は issues/ の下書きも対象にする
#
# 実行権限の欠落 (git は hook を無視して続行する) も検出できるよう、hook は直接起動せず、一時リポジトリで
# 本物の git から動かす。npm と shellcheck は、引数を記録する偽物に差し替える。
# このテスト自体が pre-push から起動されるため、継承した GIT_* を消し、global / system の設定も隔離する。
# 消さないと、このリポジトリや開発者の ~/.gitconfig を書き換えうる。

set -euo pipefail

TESTS_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$TESTS_DIR/.." && pwd)"

for var in $(compgen -e); do
  case "$var" in GIT_*) unset "$var" ;; esac
done
# pre-push が渡す変数も消し、テスト内の hook が自分で設定したことを確かめられるようにする。
unset STATUSLINE_TEST_SKIP_DEBIAN_ON_MACOS

TMP_ROOT="$(cd "$(mktemp -d -t claude-statusline-hooks.XXXXXX)" && pwd -P)"
# git のオブジェクトは読み取り専用のため、stdin が端末だと rm が確認を求めて止まる。stdin を外して防ぐ。
trap 'rm -r "$TMP_ROOT" </dev/null 2>/dev/null || true' EXIT

export GIT_CONFIG_NOSYSTEM=1
export FAKE_LOG="$TMP_ROOT/fake.log"
export FAKE_NPM_STATUS=0

red()   { printf '\033[31m%s\033[0m' "$*"; }
green() { printf '\033[32m%s\033[0m' "$*"; }

total=0
failed=0

# $1=ケース名 $2=期待値 $3=実際の値
expect_eq() {
  total=$((total + 1))
  if [ "$2" = "$3" ]; then
    printf '  %s %s\n' "$(green ok)" "$1"
  else
    failed=$((failed + 1))
    printf '  %s %s\n    expected: %s\n    actual:   %s\n' "$(red FAIL)" "$1" "$2" "$3" >&2
  fi
}

# $1=ケース名 $2=含まれるべき文字列 $3=全体
expect_contains() {
  if [[ "$3" == *"$2"* ]]; then
    expect_eq "$1" "$2" "$2"
  else
    expect_eq "$1" "*$2*" "$3"
  fi
}

# コマンドを実行し、結果を rc と out (stdout + stderr) に入れる。
run() {
  rc=0
  out="$("$@" 2>&1)" || rc=$?
}

# npm を失敗させて実行する。
run_npm_fails() {
  export FAKE_NPM_STATUS=1
  run "$@"
  export FAKE_NPM_STATUS=0
}

# 成功なら 0、失敗なら 1 に丸める (失敗の終了コードはツールによって違う)。
ok() { if [ "$rc" -eq 0 ]; then printf 0; else printf 1; fi; }

hooks_path() { git -C "${1:-$repo}" config --get core.hooksPath || true; }

# ケースごとの一時リポジトリを作り、repo に入れる。hook はまだ有効にしない。
new_repo() {
  case_dir="$TMP_ROOT/$1"
  repo="$case_dir/repo"
  mkdir -p "$repo/scripts"
  # GIT_CONFIG_GLOBAL は git 2.32 以降でしか効かないため、HOME も移す。
  export HOME="$case_dir" XDG_CONFIG_HOME="$case_dir/xdg" GIT_CONFIG_GLOBAL="$case_dir/.gitconfig"
  printf '[user]\n\tname = test\n\temail = test@example.com\n' > "$GIT_CONFIG_GLOBAL"
  cp -Rp "$REPO_DIR/.githooks" "$repo/"
  cp -p "$REPO_DIR"/scripts/* "$repo/scripts/"
  cp "$REPO_DIR/.gitignore" "$REPO_DIR/.markdownlint.json" "$REPO_DIR/.markdownlint-cli2.jsonc" "$repo/"
  printf '# Title\n' > "$repo/README.md"
  git -C "$repo" init -q --initial-branch=main
  git -C "$repo" add .
  git -C "$repo" commit -q -m init
  : > "$FAKE_LOG"
}

setup_hooks() { run node "${1:-$repo}/scripts/setup-hooks.mjs"; }

make_fakes() {
  mkdir -p "$TMP_ROOT/bin"
  # HOME を移すと、HOME に依存するバージョン管理ツールの node が動かないため、実体を先に解決しておく。
  ln -s "$(node -p process.execPath)" "$TMP_ROOT/bin/node"
  cat > "$TMP_ROOT/bin/npm" <<'FAKE'
#!/bin/sh
echo "npm $*${STATUSLINE_TEST_SKIP_DEBIAN_ON_MACOS:+ (skip Linux on macOS)}" >> "$FAKE_LOG"
exit "$FAKE_NPM_STATUS"
FAKE
  cat > "$TMP_ROOT/bin/shellcheck" <<'FAKE'
#!/bin/sh
[ "$1" = --version ] && { echo "version: fake"; exit 0; }
printf '%s\n' "$@" >> "$FAKE_LOG"
FAKE
  chmod +x "$TMP_ROOT/bin/npm" "$TMP_ROOT/bin/shellcheck"
  export PATH="$TMP_ROOT/bin:$PATH"
}

test_pre_commit() {
  local head
  new_repo pre-commit
  git -C "$repo" config core.hooksPath .githooks

  run git -C "$repo" commit --allow-empty -m ok
  expect_eq "pre-commit:pass" 0 "$(ok)"
  expect_eq "pre-commit:runs-check" "npm run check" "$(cat "$FAKE_LOG")"

  head="$(git -C "$repo" rev-parse HEAD)"
  run_npm_fails git -C "$repo" commit --allow-empty -m ng
  expect_eq "pre-commit:fail-aborts" 1 "$(ok)"
  expect_eq "pre-commit:fail-keeps-head" "$head" "$(git -C "$repo" rev-parse HEAD)"
  expect_contains "pre-commit:fail-message" "npm run fix" "$out"
}

remote_has() {
  if git -C "$repo" ls-remote --exit-code origin "refs/heads/$1" >/dev/null; then printf yes; else printf no; fi
}

test_pre_push() {
  new_repo pre-push
  git init -q --bare "$case_dir/remote.git"
  git -C "$repo" remote add origin "$case_dir/remote.git"
  git -C "$repo" push -q origin main main:feature/old main:feature/old2
  git -C "$repo" config core.hooksPath .githooks

  run_npm_fails git -C "$repo" push origin main:feature/new
  expect_eq "pre-push:fail-aborts" 1 "$(ok)"
  expect_eq "pre-push:fail-sends-nothing" no "$(remote_has feature/new)"

  : > "$FAKE_LOG"
  run git -C "$repo" push origin main:feature/new
  expect_eq "pre-push:pass" yes "$(remote_has feature/new)"
  expect_eq "pre-push:runs-tests" "npm run test:push (skip Linux on macOS)" "$(cat "$FAKE_LOG")"

  # テストが走れば削除も止まるよう、npm を失敗させておく。
  : > "$FAKE_LOG"
  run_npm_fails git -C "$repo" push origin --delete feature/old
  expect_eq "pre-push:delete-only-skips" "no:" "$(remote_has feature/old):$(cat "$FAKE_LOG")"

  run git -C "$repo" push origin :feature/old2 main:feature/new2
  expect_eq "pre-push:mixed-runs-tests" "npm run test:push (skip Linux on macOS)" "$(cat "$FAKE_LOG")"
}

test_setup_repairs() {
  new_repo setup-unset
  setup_hooks
  expect_eq "setup:unset" "0:.githooks" "$rc:$(hooks_path)"
  setup_hooks
  expect_eq "setup:already-set-is-silent" "0:" "$rc:$out"

  new_repo setup-renamed
  git -C "$repo" config core.hooksPath "$repo/.githooks"
  mv "$repo" "$case_dir/renamed"
  run git -C "$case_dir/renamed" branch bad-before
  expect_eq "setup:renamed-disables-hooks" 0 "$(ok)"
  setup_hooks "$case_dir/renamed"
  expect_eq "setup:renamed-repaired" "0:.githooks" "$rc:$(hooks_path "$case_dir/renamed")"
  run git -C "$case_dir/renamed" branch bad-after
  expect_eq "setup:renamed-hooks-work-again" 1 "$(ok)"

  new_repo setup-own
  git -C "$repo" config core.hooksPath .husky/_
  setup_hooks
  expect_eq "setup:dangling-relative" .githooks "$(hooks_path)"
  ln -s "$repo" "$case_dir/link"
  git -C "$repo" config core.hooksPath "$case_dir/link/.githooks"
  setup_hooks
  expect_eq "setup:own-dir-via-symlink" .githooks "$(hooks_path)"
  git -C "$repo" config --unset core.hooksPath
  git -C "$repo" config --add core.hooksPath "$case_dir/gone-1"
  git -C "$repo" config --add core.hooksPath "$case_dir/gone-2"
  setup_hooks
  expect_eq "setup:multiple-values" .githooks "$(git -C "$repo" config --get-all core.hooksPath)"

  git -C "$repo" worktree add -q -b feature/linked "$case_dir/linked"
  git -C "$repo" config core.hooksPath "$repo/.githooks"
  setup_hooks "$case_dir/linked"
  expect_eq "setup:from-linked-worktree" .githooks "$(hooks_path)"
}

test_setup_keeps() {
  new_repo setup-custom
  mkdir "$case_dir/custom"
  git -C "$repo" config core.hooksPath "$case_dir/custom"
  setup_hooks
  expect_eq "setup:custom-kept" "0:$case_dir/custom" "$rc:$(hooks_path)"
  expect_contains "setup:custom-warns" "leaving it unchanged" "$out"

  # linked worktree には無くても、本体に実在する相対パスは独自の設定として残す。
  git -C "$repo" worktree add -q -b feature/linked "$case_dir/linked"
  mkdir "$repo/my-hooks"
  git -C "$repo" config core.hooksPath my-hooks
  setup_hooks "$case_dir/linked"
  expect_eq "setup:custom-in-main-worktree-kept" my-hooks "$(hooks_path)"

  # git worktree list が作業ツリーではなく Git ディレクトリを返す配置。
  new_repo setup-separate-git-dir
  git -C "$repo" init -q --separate-git-dir "$case_dir/gitdir"
  mkdir "$repo/my-hooks"
  git -C "$repo" config core.hooksPath my-hooks
  setup_hooks
  expect_eq "setup:custom-with-separate-git-dir-kept" my-hooks "$(hooks_path)"

  new_repo setup-global
  git config --global core.hooksPath "$case_dir/gone"
  setup_hooks
  expect_eq "setup:global-kept" "0:$case_dir/gone" "$rc:$(hooks_path)"

  # 読み取れない値。git 自身も展開できず失敗するため、設定ファイルはリポジトリの外から直接読む。
  local unreadable='~no-such-user-for-test/hooks'
  new_repo setup-unreadable
  git -C "$repo" config core.hooksPath "$unreadable"
  setup_hooks
  expect_contains "setup:unreadable-warns" "could not configure" "$out"
  expect_eq "setup:unreadable-kept" "0:$unreadable" \
    "$rc:$(cd "$TMP_ROOT" && git config --file "$repo/.git/config" core.hooksPath)"

  # config.worktree の値が優先され、書き込んでも実効値が変わらない場合。
  new_repo setup-worktree-config
  git -C "$repo" config extensions.worktreeConfig true
  git -C "$repo" config --local core.hooksPath "$case_dir/gone"
  git -C "$repo" config --worktree core.hooksPath "$case_dir/gone"
  setup_hooks
  expect_contains "setup:overridden-warns" "still '$case_dir/gone'" "$out"

  new_repo setup-no-git
  mv "$repo/.git" "$case_dir/moved-git"
  setup_hooks
  expect_eq "setup:no-git-dir" "0:" "$rc:$out"
}

# 整形 (全角括弧) と lint (MD018: # の後に空白が無い) の両方に違反する内容。
write_bad_md() { printf '# Title\n\n##bad（x）\n' > "$1"; }

test_scope() {
  new_repo scope
  ln -s "$REPO_DIR/node_modules" "$repo/node_modules"
  mkdir "$repo/issues"
  write_bad_md "$repo/issues/draft.md"
  write_bad_md "$repo/untracked.md"
  printf 'echo\n' > "$repo/untracked.sh"
  cd "$repo"

  run node scripts/format-markdown.mjs --check
  expect_eq "scope:format-check-skips-unmanaged" 0 "$rc"
  run bash scripts/lint-markdown.sh
  expect_eq "scope:lint-skips-unmanaged" 0 "$(ok)"
  run bash scripts/lint-shell.sh
  expect_eq "scope:shellcheck-skips-unmanaged" "0:" "$rc:$(grep -x untracked.sh "$FAKE_LOG" || true)"

  git add untracked.md untracked.sh
  run node scripts/format-markdown.mjs --check
  expect_eq "scope:format-check-staged-fails" 1 "$rc"
  expect_contains "scope:format-check-staged" "[warn] untracked.md" "$out"
  run bash scripts/lint-markdown.sh
  expect_eq "scope:lint-staged-fails" 1 "$(ok)"
  expect_contains "scope:lint-staged" "MD018" "$out"
  run bash scripts/lint-shell.sh
  expect_eq "scope:shellcheck-staged" "untracked.sh" "$(grep -x untracked.sh "$FAKE_LOG" || true)"

  # 削除したがステージしていないファイルが index に残っていても落ちない。
  rm untracked.md
  run node scripts/format-markdown.mjs --check
  expect_eq "scope:format-check-unstaged-deletion" 0 "$rc"
  run bash scripts/lint-markdown.sh
  expect_eq "scope:lint-unstaged-deletion" 0 "$(ok)"

  # 下書きは、一括の整形と編集時の自動整形のどちらでも直る。
  run node scripts/format-markdown.mjs
  expect_contains "scope:format-includes-drafts" "bad(x)" "$(cat issues/draft.md)"
  write_bad_md issues/draft.md
  run node scripts/format-file.mjs <<<'{"tool_input":{"file_path":"issues/draft.md"}}'
  expect_contains "scope:edit-format-includes-drafts" "## bad(x)" "$(cat issues/draft.md)"

  cd "$REPO_DIR"
}

main() {
  printf 'git hooks tests\n\n'
  make_fakes
  test_pre_commit
  test_pre_push
  test_setup_repairs
  test_setup_keeps
  test_scope

  printf '\n'
  if [ "$failed" -eq 0 ]; then
    printf '%s: %d/%d passed\n' "$(green PASS)" "$total" "$total"
    exit 0
  else
    printf '%s: %d/%d failed\n' "$(red FAIL)" "$failed" "$total" >&2
    exit 1
  fi
}

main "$@"
