#!/usr/bin/env bash
# Git の index にある Markdown だけを markdownlint にかける (検査のみ)。
#
# .gitignore で除外したファイル (issues/ の下書きなど) や未追跡のファイルの違反で、コミットを止めないため。
# 自動修正 (npm run lint:fix) は、それらも含むすべての Markdown を対象にする。
# markdownlint の設定ファイルの ignores で除外すると自動修正まで効かなくなるので、ここで対象を絞る。
#
# macOS の /usr/bin/env bash は 3.2 のことがあるため、mapfile などの bash 4 の機能は使わない。
set -euo pipefail

cd "$(dirname "$0")/.."

# 削除したがステージしていないファイルは index に残って列挙されるため、通常のファイルだけを渡す。
# 先頭の : は、パスを glob ではなくそのままのファイル名として扱わせる指定。
files=()
while IFS= read -r -d '' f; do
  [ -f "$f" ] || continue
  files+=(":$f")
done < <(git ls-files -z --cached -- '*.md' ':!.github/pull_request_template.md')

if ((${#files[@]} == 0)); then
  printf 'error: Markdown の対象ファイルが 1 件も見つかりません。git ls-files のパターンを確かめてください。\n' >&2
  exit 1
fi

node_modules/.bin/markdownlint-cli2 "${files[@]}"
