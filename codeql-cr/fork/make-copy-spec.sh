#!/usr/bin/env bash
# make-copy-spec.sh: make-copy.sh on a small stand-in for burl's tree: a new
# copy, a second copy added to the first, and the folders it must leave
# alone.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export GIT_AUTHOR_NAME=spec GIT_AUTHOR_EMAIL=spec GIT_COMMITTER_NAME=spec GIT_COMMITTER_EMAIL=spec
export GIT_CONFIG_GLOBAL=/dev/null
failed=0

ok() { echo "ok   $1"; }
fail() { echo "FAIL $1"; sed 's/^/     /' "$work/out" 2>/dev/null || true; failed=1; }
# expect LABEL TEST...: the test command holds.
expect() { local label=$1; shift; if "$@"; then ok "$label"; else fail "$label"; fi; }

src=$work/burl
cr=$src/codeql-cr
mkdir -p "$cr/demo" "$cr/fork" "$cr/replay"
for d in src spec tools fixtures ql pack kemal-names truth demo/app demo/broken expanded replay/unseen; do
  mkdir -p "$cr/$d"
  echo "a file of $d" >"$cr/$d/file"
done
echo 'name: codeql-cr' >"$cr/shard.yml"
echo 'true' >"$cr/demo/app-check.sh"
cp "$here/make-copy.sh" "$here/check.sh" "$cr/fork/"
for f in README.md CONTRIBUTING.md flake.nix; do echo "$f" >"$cr/fork/$f"; done
echo '{}' >"$cr/fork/crystal-lock.json"
printf 'result-*\n' >"$cr/fork/gitignore"
printf 'MIT License\n\nCopyright (c) 2026 spec\n' >"$src/LICENSE"
echo '{"nodes":{"nixpkgs":{}},"version":7}' >"$src/flake.lock"
git -C "$src" init -q -b main

commit() { git -C "$src" add -A && git -C "$src" commit -qm "$1" && git -C "$src" rev-parse HEAD; }
# copy DEST: runs the script, keeping its output and status.
copy() { status=0; bash "$cr/fork/make-copy.sh" "$1" >"$work/out" 2>&1 || status=$?; }
count() { git -C "$1" rev-list --count HEAD; }
subject() { git -C "$1" log -1 --format=%s; }

first=$(commit one)
dest=$work/copy
copy "$dest"
expect 'a new copy: exit 0' test "$status" = 0
expect 'a new copy: one commit' test "$(count "$dest")" = 1
expect 'a new copy: names the sha' test "$(subject "$dest")" = "codeql-cr, copied from burl at $first"
first_copy=$(git -C "$dest" rev-parse HEAD)

echo changed >"$cr/src/file"
echo new >"$cr/src/added"
rm "$cr/tools/file"
echo kept >"$cr/tools/other"
second=$(commit two)
mkdir "$dest/result-x" && echo built >"$dest/result-x/output"
copy "$dest"
expect 'a second copy: exit 0' test "$status" = 0
expect 'a second copy: one commit more' test "$(count "$dest")" = 2
expect 'a second copy: on top of the first' test "$(git -C "$dest" rev-parse HEAD~1)" = "$first_copy"
expect 'a second copy: names the new sha' test "$(subject "$dest")" = "codeql-cr, copied from burl at $second"
expect 'a second copy: a changed file' test "$(cat "$dest/src/file")" = changed
expect 'a second copy: an added file' git -C "$dest" cat-file -e HEAD:src/added
expect 'a second copy: a removed file is gone' test ! -e "$dest/tools/file"
expect 'a second copy: an ignored file stays' test -e "$dest/result-x/output"
expect 'a second copy: and is not committed' test -z "$(git -C "$dest" ls-files result-x)"
expect 'a second copy: the folder is clean' test -z "$(git -C "$dest" status --porcelain)"

commit 'no change to codeql-cr' >/dev/null 2>&1 || git -C "$src" commit -qm 'no change to codeql-cr' --allow-empty
copy "$dest"
expect 'nothing changed: exit 0 and no commit' test "$status" = 0 -a "$(count "$dest")" = 2

# The commit message is the script's own line, whatever this machine's git
# would add to a commit.
mkdir -p "$work/hooks" "$work/template/hooks"
for h in prepare-commit-msg commit-msg; do
  printf '#!/bin/sh\necho "Added-By: a hook" >>"$1"\n' >"$work/hooks/$h"
  chmod +x "$work/hooks/$h"
  cp "$work/hooks/$h" "$work/template/hooks/$h"
done
printf 'Added-By: a template\n' >"$work/message-template"
printf '[core]\n\thooksPath = %s\n[commit]\n\ttemplate = %s\n' "$work/hooks" "$work/message-template" >"$work/config-hooks"
printf '[init]\n\ttemplateDir = %s\n' "$work/template" >"$work/config-template"
for config in hooks template; do
  export GIT_CONFIG_GLOBAL="$work/config-$config"
  d=$work/with-$config
  copy "$d"
  expect "$config of the machine, new copy: the message is one line" \
    test "$(git -C "$d" log -1 --format=%B)" = "codeql-cr, copied from burl at $(git -C "$src" rev-parse HEAD)"
  echo "$config" >"$cr/src/file"
  git -C "$src" -c core.hooksPath=/dev/null commit -qam "$config"
  copy "$d"
  expect "$config of the machine, later copy: the message is one line" \
    test "$(git -C "$d" log -1 --format=%B)" = "codeql-cr, copied from burl at $(git -C "$src" rev-parse HEAD)"
done
export GIT_CONFIG_GLOBAL=/dev/null

# Author and committer are those of the burl commit, not this machine's.
GIT_AUTHOR_NAME=other GIT_AUTHOR_EMAIL=other GIT_COMMITTER_NAME=other GIT_COMMITTER_EMAIL=other copy "$work/identity"
expect 'identity: exit 0' test "$status" = 0
expect 'identity: author and committer from the burl commit' \
  test "$(git -C "$work/identity" log -1 --format='%an %ae %cn %ce')" = 'spec spec spec spec'

echo else >"$cr/src/file"
git -C "$src" add -A && GIT_AUTHOR_NAME=other git -C "$src" commit -qm 'by somebody else'
copy "$work/by-other"
expect 'a burl commit by another author: refused' test "$status" != 0 -a ! -e "$work/by-other"

# A person whose patch is under codeql-cr since the last copy is credited in
# the next one; no other line is.
who='Co-Authored-By: A Contributor <a@contributor.example>'
trailers() { printf '%s\n\n%s\nCo-Authored-By: Claude <noreply@anthropic.com>\nCo-Authored-By: spec <spec>\n' "$1" "$2"; }
echo patched >"$cr/src/file"
git -C "$src" add -A && git -C "$src" commit -qm "$(trailers patch "$who")"
first_credit=$work/credit-first
copy "$first_credit"
expect 'the first copy credits nobody' test "$(git -C "$first_credit" log -1 --format=%B)" = "codeql-cr, copied from burl at $(git -C "$src" rev-parse HEAD)"
credit=$work/credit
copy "$credit"
echo patched-again >"$cr/src/file"
git -C "$src" add -A && git -C "$src" commit -qm "$(trailers patch "$who")"
echo x >"$src/outside"
git -C "$src" add -A && git -C "$src" commit -qm "$(trailers outside 'Co-Authored-By: Elsewhere <e@else.example>')"
copy "$credit"
expect 'credit: exit 0' test "$status" = 0
expect 'credit: listed' grep -qxF "  $who" "$work/out"
expect 'credit: the message has that line and no other' test "$(git -C "$credit" log -1 --format=%B)" = \
  "$(printf 'codeql-cr, copied from burl at %s\n\n%s' "$(git -C "$src" rev-parse HEAD)" "$who")"
echo later >"$cr/src/file"
git -C "$src" commit -qam later
copy "$credit"
expect 'credit: not given twice' test "$(git -C "$credit" log -1 --format=%B)" = "codeql-cr, copied from burl at $(git -C "$src" rev-parse HEAD)"

# untouched LABEL DIR: the script refuses DIR and writes nothing in it.
untouched() {
  local before after
  before=$(cd "$2" && find . -path '*/.git' -prune -o -type f -exec cksum {} + | sort; git -C "$2" rev-parse -q --verify HEAD 2>/dev/null || true)
  copy "$2"
  after=$(cd "$2" && find . -path '*/.git' -prune -o -type f -exec cksum {} + | sort; git -C "$2" rev-parse -q --verify HEAD 2>/dev/null || true)
  expect "$1: refused" test "$status" != 0
  expect "$1: left as it was" test "$before" = "$after"
}

# A later copy says which truth, fixture and mutant rows are new, for a
# person to read.
printf 'old row\n' >"$cr/truth/cases.tsv"
commit rows >/dev/null
copy "$dest"
printf 'old row\nnew row\n' >"$cr/truth/cases.tsv"
echo 'a mutant' >"$cr/truth/mutants.tsv"
mkdir -p "$cr/ql/test/security/Q" && echo 'def fixture' >"$cr/ql/test/security/Q/test.cr"
commit more-rows >/dev/null
copy "$dest"
expect 'new rows: exit 0' test "$status" = 0
expect 'new rows: a new row of a file' grep -qxF '  truth/cases.tsv: new row' "$work/out"
expect 'new rows: a new mutant file' grep -qxF '  truth/mutants.tsv: a mutant' "$work/out"
expect 'new rows: a new fixture' grep -qxF '  ql/test/security/Q/test.cr: def fixture' "$work/out"
expect 'new rows: not an old row' test -z "$(grep -F 'old row' "$work/out")"
echo other >"$cr/src/file"
commit no-rows >/dev/null
copy "$dest"
expect 'no new rows: says so' grep -q 'no truth, fixture or mutant line is new' "$work/out"

echo again >"$cr/src/file"
commit three >/dev/null

mkdir "$work/plain" && echo x >"$work/plain/x"
untouched 'a folder that is no repository' "$work/plain"

git init -q -b main "$work/other"
echo x >"$work/other/x"
git -C "$work/other" add x && git -C "$work/other" commit -qm 'something else'
untouched 'a repository that is no copy' "$work/other"

cp -a "$dest" "$work/dirty"
echo mine >>"$work/dirty/src/file"
untouched 'a copy with uncommitted work' "$work/dirty"

cp -a "$dest" "$work/edited"
echo mine >"$work/edited/mine"
git -C "$work/edited" add mine && git -C "$work/edited" commit -qm 'made by hand'
untouched 'a copy with a commit made by hand on top' "$work/edited"

mkdir "$work/inside" && cp -a "$dest" "$work/inside/outer"
untouched 'a folder inside a copy' "$work/inside/outer/src"

echo '# plan 12' >"$cr/src/file"
commit four >/dev/null
untouched 'a red check on an existing copy' "$dest"
expect 'a red check on an existing copy: says which rule' grep -q "^refused \[plan-number\]" "$work/out"

[ "$failed" = 0 ] || exit 1
echo "make-copy-spec: all ok"
