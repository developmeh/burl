#!/usr/bin/env bash
# check-spec.sh: check.sh passes a clean tree and refuses each planted fault
# by its rule's name.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failed=0

clean() {
  rm -rf "$work/tree"
  mkdir -p "$work/tree/truth/flawed" "$work/tree/replay/unseen" "$work/tree/src"
  printf 'MIT License\n\nCopyright (c) 2026 Paul Scarrone\n' >"$work/tree/LICENSE"
  printf 'puts "hello"\n# The source is burl, github.com/developmeh/burl.\n' >"$work/tree/src/main.cr"
  printf 'case\treason\nsql/a\tbuilt with +\n' >"$work/tree/truth/cases.tsv"
  printf 'name: burl/crystal-kemal-names\n' >"$work/tree/truth/run.sh"
  printf '| Q | missed | not counted: no fixed version to compare with | |\n' >"$work/tree/replay/unseen/TABLE.md"
  echo 'codeql-cr, copied from burl at 0123abc' >"$work/message"
}

passes() {
  if bash "$here/check.sh" "$work/tree" "$work/message" >"$work/out" 2>&1; then
    echo "ok   passes: $1"
  else
    echo "FAIL refused: $1"; sed 's/^/     /' "$work/out"; failed=1
  fi
}

# refuses LABEL RULE FILE TEXT: TEXT appended to FILE of a clean tree.
refuses() {
  clean
  mkdir -p "$(dirname "$work/tree/$3")"
  printf '%b\n' "$4" >>"$work/tree/$3"
  refused "$1" "$2"
}

refused() {
  if bash "$here/check.sh" "$work/tree" "$work/message" >"$work/out" 2>&1; then
    echo "FAIL passed: $1"; failed=1
  elif grep -q "^refused \[$2\]" "$work/out"; then
    echo "ok   refuses: $1"
  else
    echo "FAIL refused, not as $2: $1"; sed 's/^/     /' "$work/out"; failed=1
  fi
}

clean
passes 'the clean tree'

refuses 'a path under /home' home-path src/main.cr '# see /home/someone/x'
refuses 'a note number' note-number src/main.cr '# as note 12 says'
refuses 'a REVIEW number' note-number src/main.cr '# REVIEW 843'
refuses 'a numbered ruling' note-number truth/cases.tsv 'sql/b\t(2710 ruling, item 2)'
refuses 'a ruling with no number' note-number truth/cases.tsv 'sql/b\ta link is remote by ruling'
refuses 'a step of a plan' plan-number src/main.cr '# read since fix step 3a'
refuses 'a burl link' burl-link src/main.cr '# burl://note/abc'
refuses 'a plan number' plan-number src/main.cr '# (plan 2459, slice 3)'
refuses 'a plan number in capitals' plan-number src/main.cr '# PLAN 12'
refuses 'a person' person src/main.cr '# Paul said so'
refuses 'a person in LICENSE, off the copyright line' person LICENSE 'ask Paul'
refuses 'a machine' machine src/main.cr '# run on deskbox'
refuses 'a fleet role' machine src/main.cr '# the coordinator runs it'
refuses 'an email address' email src/main.cr '# someone@example.org'
refuses 'words of a finding' finding src/main.cr '# under embargo until then'
refuses 'the build cache' cache src/main.cr '# cachix use some-cache'
refuses 'the build cache by name' cache src/main.cr '# from ninjapanzer-builds'
refuses 'a folder that stays in burl' left-out src/main.cr '# see burl-names/'
refuses 'another folder that stays in burl' left-out src/main.cr '# see resolved/README.md'
refuses 'a longer not-counted cell' not-counted replay/unseen/TABLE.md '| R | missed | not counted: see below | |'
refuses 'a truth row naming burl code' burl-flaw truth/cases.tsv 'sql/c\tas burl did before'
refuses 'a truth program naming burl code' burl-flaw truth/flawed/a.cr '# from backend/src/serve.cr'
refuses 'a mutant naming burl code' burl-flaw truth/mutants.tsv 'm\tlib/x\tBurl::Serve'
clean
mkdir -p "$work/tree/truth"
printf "  if grep -qi 'burl' \"\$file\"; then fail; fi\n" >"$work/tree/truth/check-manifest.sh"
passes 'the bench'\''s own search for the word'


refuses 'a co-author line naming Claude' attribution src/main.cr 'Co-Authored-By: Claude <x>'
refuses 'a session line' attribution src/main.cr 'Claude-Session: abc'
refuses 'a generated-with line' attribution src/main.cr 'Generated with [Claude Code]'

clean
printf 'codeql-cr, copied from burl at 0123abc\n\nCo-Authored-By: Claude <x>\n' >"$work/message"
refused 'a co-author line in the commit message' attribution

clean
printf 'codeql-cr, copied from burl at 0123abc\n\nCo-Authored-By: A Contributor <a@contributor.example>\n' >"$work/message"
passes "a person's co-author line, with an address, in the commit message"

refuses 'a generated-with line naming no tool' attribution src/main.cr 'Generated with something'
refuses 'an Anthropic co-author' attribution src/main.cr 'Co-Authored-By: X <noreply@anthropic.com>'

clean
printf '# Co-Authored-By: A Contributor\n' >>"$work/tree/src/main.cr"
passes "a person's co-author line"

clean
echo x >"$work/tree/src/plan 12.cr"
refused 'a plan number in a file name' plan-number

clean
ln -s /etc/hostname "$work/tree/src/link"
refused 'a symbolic link' link

clean
echo 'codeql-cr, plan 12' >"$work/message"
refused 'a plan number in the commit message' plan-number

[ "$failed" = 0 ] || exit 1
echo "check-spec: all ok"
