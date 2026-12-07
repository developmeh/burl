#!/usr/bin/env bash
# Selftest for nix/dist/release-models.sh, on throwaway git repositories.
#
#   bash nix/dist/release-models-selftest.sh
#   BURL_RELEASE_MODELS_SCRIPT=/path/to/mutant.sh bash nix/dist/release-models-selftest.sh
#
# The second form runs the same examples against another copy of the
# script; checks.burl-release-models-selftest uses it to show that each
# refusal is tested, by removing it in a copy and requiring the run to go
# red. Each refusal below is paired with an example that differs only in
# the thing refused, and passes.
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
script=${BURL_RELEASE_MODELS_SCRIPT:-$here/release-models.sh}
[ -f "$script" ] || { echo "no script to test at $script" >&2; exit 1; }

work=$(mktemp -d "${TMPDIR:-/tmp}/release-models-selftest.XXXXXX")
trap 'rm -rf "$work"' EXIT

export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export GIT_CONFIG_NOSYSTEM=1 HOME=$work

failures=0
pass() { echo "PASS  $1"; }
fail() { echo "FAIL  $1"; failures=$((failures + 1)); }

T=$(printf '\t')

# A repository with CONTRIBUTING's table listing Opus and Sonnet, a
# ledger holding $1 (rows, already tab-separated) at tag v1.0.0, then
# $2 added on top in a later commit. $1 empty means no ledger at the tag.
repo() {
  local r=$work/$1 at_tag=$2 after=$3
  rm -rf "$r"; mkdir -p "$r/docs/release"
  git -C "$r" init -q
  printf '| Model | Commits naming it | First | Last |\n|---|---|---|---|\n| Claude Opus 5.5 | 1 | x | x |\n| Claude Sonnet 5.5 | 1 | x | x |\n' > "$r/CONTRIBUTING.md"
  git -C "$r" add . && git -C "$r" commit -qm base
  if [ -n "$at_tag" ]; then
    { printf 'merged\tunit\tmodel\n# a comment\n'; printf '%s\n' "$at_tag"; } > "$r/docs/release/models.tsv"
    git -C "$r" add . && git -C "$r" commit -qm ledger
  fi
  git -C "$r" tag -a v1.0.0 -m v1.0.0
  [ -f "$r/docs/release/models.tsv" ] || printf 'merged\tunit\tmodel\n' > "$r/docs/release/models.tsv"
  [ -n "$after" ] && printf '%s\n' "$after" >> "$r/docs/release/models.tsv"
  git -C "$r" add . && git -C "$r" commit -q --allow-empty -m after >/dev/null
  echo "$r"
}

notes() { # notes FILE LINE... : a notes file whose models block is the lines given
  local f=$1; shift
  { printf 'v1.1.0\n\nSome text.\n\nMODELS THAT BUILT THIS RELEASE\n\n'; printf '%s\n' "$@"; printf '\nINSTALL\n\nmore\n'; } > "$f"
}

expect() { # expect NAME WANT_RC WANT_TEXT -- cmd...
  local name=$1 want_rc=$2 want_text=$3; shift 4
  local out rc=0
  out=$("$@" 2>&1) || rc=$?
  if [ "$rc" = "$want_rc" ] && printf '%s\n' "$out" | grep -qF -- "$want_text"; then
    pass "$name"
  else
    fail "$name"
    printf '%s\n' "$out" | sed 's/^/      /'
    echo "      (exit $rc, wanted $want_rc and the text: $want_text)"
  fi
}

# 1. Only rows added since the previous tag count; rows at the tag do not.
r=$(repo since "2026-01-01${T}OLD${T}Claude Sonnet 5.5" "2026-02-01${T}A${T}Claude Opus 5.5
2026-02-02${T}B${T}Claude Opus 5.5")
expect "rows at the previous tag are not this release's" 0 "- Claude Opus 5.5 -- 2 changes" -- bash "$script" print "$r"
out=$(bash "$script" print "$r" 2>&1)
if printf '%s\n' "$out" | grep -q Sonnet; then fail "the tag's own Sonnet row is left out"; printf '%s\n' "$out" | sed 's/^/      /'; else pass "the tag's own Sonnet row is left out"; fi

# 2. Notes that match pass; the same notes with a wrong count refuse.
notes "$work/good.md" "- Claude Opus 5.5 -- 2 changes"
expect "notes carrying the section: passes" 0 "names 1 model(s), from 2 ledger row(s) since v1.0.0" -- bash "$script" check "$work/good.md" "$r"
notes "$work/count.md" "- Claude Opus 5.5 -- 3 changes"
expect "notes with a wrong count: refuses" 1 "does not carry this release's models section" -- bash "$script" check "$work/count.md" "$r"

# 3. Notes with no section refuse, and print the block to paste.
printf 'v1.1.0\n\nSome text.\n' > "$work/none.md"
expect "notes with no section: refuses and shows the block" 1 "    - Claude Opus 5.5 -- 2 changes" -- bash "$script" check "$work/none.md" "$r"

# 4. No ledger rows since the tag refuse; the pair above, with rows, passed.
r=$(repo empty "2026-01-01${T}OLD${T}Claude Opus 5.5" "")
notes "$work/empty.md" "- Claude Opus 5.5 -- 1 change"
expect "no ledger rows since the tag: refuses" 1 "has no rows since v1.0.0" -- bash "$script" check "$work/empty.md" "$r"

# 5. A model CONTRIBUTING's table lacks refuses; one it has passes (2).
r=$(repo newmodel "" "2026-02-01${T}A${T}Claude Haiku 9")
notes "$work/haiku.md" "- Claude Haiku 9 -- 1 change"
expect "a model missing from CONTRIBUTING's table: refuses" 1 "has no row for:" -- bash "$script" check "$work/haiku.md" "$r"

# 6. `none` needs no table row; a unit with two models counts in both;
#    a repeated row counts once; most changes first.
r=$(repo mixed "" "2026-02-01${T}A${T}Claude Opus 5.5
2026-02-01${T}A${T}Claude Sonnet 5.5
2026-02-02${T}B${T}Claude Opus 5.5
2026-02-02${T}B${T}Claude Opus 5.5
2026-02-03${T}C${T}none")
notes "$work/mixed.md" "- Claude Opus 5.5 -- 2 changes" "- Claude Sonnet 5.5 -- 1 change" "- none -- 1 change"
expect "none, two models on one unit, a repeated row: passes" 0 "names 3 model(s)" -- bash "$script" check "$work/mixed.md" "$r"

# 7. With no ledger at the previous tag, every row is this release's.
expect "no ledger at the previous tag: every row counts" 0 "- Claude Opus 5.5 -- 2 changes" -- bash "$script" print "$r"

# 8. A ledger that lost its header line refuses; the same ledger with it
#    passed in 7.
sed -i 1d "$r/docs/release/models.tsv"
expect "a ledger without its header line: refuses" 1 "does not start with its header line" -- bash "$script" print "$r"

echo
if [ "$failures" -gt 0 ]; then
  echo "release-models selftest: $failures example(s) failed"
  exit 1
fi
echo "release-models selftest: every example passed"
