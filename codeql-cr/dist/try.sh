#!/usr/bin/env bash
# The README of the pack for others, followed by a program instead of a
# person (plan 2459, slice 7): builds the pack, goes to an empty directory
# outside the repository, and runs every command the README gives, in the
# order it gives them. Then it compares each file the README shows with
# the file those commands wrote.
#
#   just codeql-dist-try                 # in a temp dir, deleted at the end
#   TRY_WORK=/some/dir codeql-cr/dist/try.sh   # kept: the log is in it
#
# It needs the CLI, so it is a recipe and never a check, like
# demo/security.sh.
#
# What it reads from dist/README.md:
#
#   ```sh            a block of commands. All of them run as one script.
#   ```csv NAME      what the file NAME holds after those commands.
#   ```csv NAME N    the same for the first N lines of NAME.
#
# Two things in the commands are replaced, because the README is written
# for someone else's machine. `github:developmeh/burl` becomes this
# checkout, so the pack under test is the one this tree builds. Nix copies
# it to its store, and the commands read only that copy, as they would
# after a build from GitHub. `path/to/your/project` becomes the pack's own
# sample.
#
# Exit 1 if a command fails or a file differs from what the README shows,
# 2 if it could not start.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
repo=$(dirname "$root")
readme=$here/README.md

# The same two preparations as demo/security.sh, for the same reasons: nix
# reads git's tracked set, and the dev shell's PATH has the CLI.
unknown=$(git -C "$root" ls-files --others --exclude-standard .)
if [ -n "$unknown" ]; then
  echo "try.sh: git does not know these files, so nix would leave them out; git add them first:" >&2
  echo "$unknown" >&2
  exit 2
fi
nixq=(--option warn-dirty false)
shell_path=$(nix develop "${nixq[@]}" "$repo#codeql-cr" -c sh -c 'printf %s "$PATH"' 2>/dev/null) || {
  echo "try.sh: could not enter devShells.codeql-cr; run: nix develop .#codeql-cr" >&2
  exit 2
}
export PATH=$shell_path

if [ -n "${TRY_WORK:-}" ]; then
  work=$TRY_WORK
  mkdir -p "$work"
  [ -z "$(ls -A "$work")" ] || { echo "try.sh: $work is not empty" >&2; exit 2; }
else
  work=$(mktemp -d)
  trap 'chmod -R u+w "$work"; rm -rf "$work"' EXIT
fi
work=$(cd "$work" && pwd -P)
case "$work/" in
  "$(cd "$repo" && pwd -P)"/*) echo "try.sh: $work is inside the repository; the README is for someone with no checkout" >&2; exit 2 ;;
esac

step() { printf '\n== %s\n' "$*"; }

step "1. the README's commands"
# Every line between ```sh and the next ```.
awk '/^```sh$/ { on = 1; next } /^```$/ { on = 0 } on' "$readme" >"$work/readme-commands.sh"
count=$(grep -c '^```sh$' "$readme" || true)
[ "$count" -gt 0 ] || { echo "try.sh: dist/README.md has no \`\`\`sh block" >&2; exit 2; }
for needle in 'github:developmeh/burl' 'path/to/your/project'; do
  grep -qF "$needle" "$work/readme-commands.sh" || {
    echo "try.sh: the README's commands no longer say $needle, which this script replaces" >&2
    exit 2
  }
done
sed -i -e "s|github:developmeh/burl|$repo|g" -e 's|path/to/your/project|"$pack/sample"|g' "$work/readme-commands.sh"
echo "$count blocks, $(grep -c . "$work/readme-commands.sh") lines"

step "2. run them in an empty directory outside the repository"
rc=0
(cd "$work" && bash -euo pipefail readme-commands.sh) >"$work/log.txt" 2>&1 || rc=$?
if [ "$rc" != 0 ]; then
  echo "a command failed: exit $rc. The end of its output:"
  tail -n 15 "$work/log.txt"
  exit 1
fi
pack=$(readlink -f "$work/codeql-cr")
grep -o 'codeql-cr-extractor: .*' "$work/log.txt" || true
grep -E '^All [0-9]+ tests passed' "$work/log.txt" || { echo "the fixtures' test run did not say that all tests passed"; exit 1; }
cmp -s "$readme" "$pack/README.md" || { echo "the pack's README.md is not dist/README.md"; exit 1; }
echo "every command ran: exit 0"

step "3. the files the README shows"
# A ```csv NAME [N] line, then the lines NAME must hold.
shown=$(grep -c '^```csv ' "$readme" || true)
[ "$shown" -gt 0 ] || { echo "try.sh: dist/README.md shows no file" >&2; exit 2; }
bad=0
while read -r _ name lines; do
  awk -v name="$name" '$0 ~ "^```csv " name "( |$)" { on = 1; next } /^```$/ { on = 0 } on' "$readme" >"$work/shown-$name"
  if [ ! -f "$work/$name" ]; then
    echo "$name: the commands wrote no such file"
    bad=1
    continue
  fi
  if [ -n "$lines" ]; then
    sed -n "1,${lines}p" "$work/$name" >"$work/got-$name"
  else
    cp "$work/$name" "$work/got-$name"
  fi
  if diff "$work/shown-$name" "$work/got-$name" >"$work/diff-$name"; then
    echo "$name: ${lines:+the first }$(wc -l <"$work/shown-$name") lines, as the README shows them"
  else
    echo "$name: DIFFERS FROM THE README (< the README, > the file)"
    sed -n 1,10p "$work/diff-$name"
    bad=1
  fi
done < <(grep '^```csv ' "$readme")
[ "$bad" = 0 ] || exit 1

step "done"
[ -z "${TRY_WORK:-}" ] || echo "the log and the files are in $work"
