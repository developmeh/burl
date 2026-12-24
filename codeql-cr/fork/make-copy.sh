#!/usr/bin/env bash
# make-copy.sh DEST [COMMIT]: writes the copy of codeql-cr that is kept
# outside burl into DEST, a git repository. COMMIT is the burl commit to
# copy, HEAD by default; uncommitted work is never read.
#
# DEST is a folder that does not exist or is empty, which gets a new
# repository of one commit, or a copy made earlier, which gets one commit on
# top. An earlier copy must have nothing uncommitted and end in a commit this
# script made, so that nothing done there by hand is written over.
#
# check.sh runs on the copy first, and when it refuses anything, DEST is left
# as it was. This script adds no remote and pushes nothing.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
[ $# -ge 1 ] && [ $# -le 2 ] || { echo "usage: make-copy.sh DEST [COMMIT]" >&2; exit 2; }
dest=$1
repo=$(git -C "$here" rev-parse --show-toplevel)
sha=$(git -C "$repo" rev-parse --verify "${2:-HEAD}^{commit}")
command -v jq >/dev/null || { echo "make-copy.sh: jq is needed" >&2; exit 2; }
refuse() {
  echo "make-copy.sh: $dest $1" >&2
  exit 2
}
said='codeql-cr, copied from burl at '
earlier=
if [ -e "$dest" ] && { [ ! -d "$dest" ] || [ -n "$(ls -A "$dest")" ]; }; then
  [ -d "$dest/.git" ] || refuse 'is there, is not empty and is not the top of a repository'
  [[ "$(git -C "$dest" log -1 --format=%s 2>/dev/null)" == "$said"* ]] \
    || refuse 'does not end in a commit this script made'
  [ -z "$(git -C "$dest" status --porcelain)" ] || refuse 'has uncommitted work'
  earlier=yes
fi

# What is copied, under codeql-cr/. A new file or folder stays out until it
# is named here.
paths=(shard.yml src spec tools fixtures ql pack kemal-names truth
  demo/app demo/app-check.sh demo/broken expanded replay/unseen)

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/from" "$work/copy"
git -C "$repo" archive "$sha" -- "${paths[@]/#/codeql-cr/}" codeql-cr/fork LICENSE flake.lock \
  | tar -x -C "$work/from"
copy=$work/copy
for p in "${paths[@]}"; do
  mkdir -p "$copy/$(dirname "$p")"
  cp -a "$work/from/codeql-cr/$p" "$copy/$p"
done
for f in README.md CONTRIBUTING.md flake.nix gitignore; do
  cp "$work/from/codeql-cr/fork/$f" "$copy/$f"
done
mv "$copy/gitignore" "$copy/.gitignore"
cp "$work/from/LICENSE" "$copy/LICENSE"
# The copy builds with the nixpkgs burl builds with, and takes its Crystal
# from the one revision crystal-lock.json locks.
jq --slurpfile c "$work/from/codeql-cr/fork/crystal-lock.json" '.nodes.nixpkgs as $n
    | {nodes: {nixpkgs: $n, "nixpkgs-crystal": $c[0],
        root: {inputs: {nixpkgs: "nixpkgs", "nixpkgs-crystal": "nixpkgs-crystal"}}},
      root: "root", version: .version}' \
  "$work/from/flake.lock" >"$copy/flake.lock"

echo "$said$sha" >"$work/message"
bash "$here/check.sh" "$copy" "$work/message" || {
  echo "make-copy.sh: refused; nothing written to $dest" >&2
  exit 1
}

# The bench, the fixtures and the mutants can hold the shape of a flaw, so a
# person reads what is new in them before a later copy is published.
if [ -n "$earlier" ]; then
  mkdir "$work/old"
  git -C "$dest" archive HEAD | tar -x -C "$work/old"
  mkdir -p "$work/old/truth" "$work/old/ql/test" "$copy/truth" "$copy/ql/test"
  new=$(for d in truth ql/test; do
    # diff exits 1 when the folders differ.
    git diff --no-index --no-color --no-renames -U0 "$work/old/$d" "$copy/$d" || [ $? = 1 ]
  done | awk -v root="$copy/" '
    /^diff --git / { header = 1; next }
    header && /^\+\+\+ / { file = substr($0, 7); sub("^" substr(root, 2), "", file); next }
    /^@@/ { header = 0; next }
    !header && /^\+/ { print "  " file ": " substr($0, 2) }')
  if [ -n "$new" ]; then
    echo "make-copy.sh: new since the last copy, to be read before this one is published:"
    printf '%s\n' "$new"
  else
    echo "make-copy.sh: no truth, fixture or mutant line is new since the last copy"
  fi
fi

mkdir -p "$dest"
if [ -n "$earlier" ]; then
  # Out with what the last copy had; files git ignores there are not its own.
  git -C "$dest" rm -r -q .
else
  git -C "$dest" init -q -b main
fi
cp -a "$copy/." "$dest/"
# By name, so that nothing else lying in DEST is committed.
(cd "$copy" && find . -type f -o -type l) | git -C "$dest" add -f --pathspec-from-file=-
if [ -n "$earlier" ] && git -C "$dest" diff --cached --quiet; then
  echo "make-copy.sh: $dest already holds what burl $sha has; no commit added"
  exit 0
fi
git -C "$dest" commit -q -F "$work/message"
echo "make-copy.sh: $(git -C "$dest" ls-files | wc -l) files in $dest, commit $(git -C "$dest" rev-parse --short HEAD), from burl $sha"
