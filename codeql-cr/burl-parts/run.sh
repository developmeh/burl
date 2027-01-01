#!/usr/bin/env bash
# Which part of burl's App uses which, with the CodeQL CLI. A part is what
# `@[Part("name")]` above `class App` says.
#
#   just codeql-parts                   # in a temp dir, deleted at the end
#   PARTS_WORK=/some/dir codeql-cr/burl-parts/run.sh   # kept: the rows are in it
#
# It needs the CLI, so it is a recipe and never a check. The rows are a list
# to read, not a gate.
#
# Step 2 is the control: src/PartUses.ql on test/PartUses/test.cr, compared
# with PartUses.expected. Step 3 runs it over ui/src, prints how many places
# each part uses another's, and writes the rows to part-uses.csv.
#
# Exit 1 if the fixture's rows differ, or if the database cannot be made.
set -euo pipefail

parts=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$parts")
repo=$(dirname "$root")

# As demo/security.sh: nix reads git's tracked set, and the dev shell's PATH
# has burl's crystal and codeql.
unknown=$(git -C "$root" ls-files --others --exclude-standard .)
if [ -n "$unknown" ]; then
  echo "run.sh: git does not know these files, so nix would leave them out; git add them first:" >&2
  echo "$unknown" >&2
  exit 2
fi
nixq=(--option warn-dirty false)
shell_path=$(nix develop "${nixq[@]}" "$repo#codeql-cr" -c sh -c 'printf %s "$PATH"' 2>/dev/null) || {
  echo "run.sh: could not enter devShells.codeql-cr; run: nix develop .#codeql-cr" >&2
  exit 2
}
export PATH=$shell_path

if [ -n "${PARTS_WORK:-}" ]; then
  work=$PARTS_WORK
  mkdir -p "$work"
else
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
fi
log=$work/log.txt
: >"$log"

step() { printf '\n== %s\n' "$*"; }

step "1. build the extractor pack (nix)"
nix build "${nixq[@]}" "$repo#codeql-cr-pack" --out-link "$work/pack" >>"$log" 2>&1
pack=$(readlink -f "$work/pack")
echo "pack built"

step "2. the control: the query on its fixture (codeql test run)"
# On copies, because a test run writes beside the fixtures.
rm -rf "$work/ql" "$work/parts"
cp -r "$root/ql" "$work/ql"
cp -r "$parts" "$work/parts"
chmod -R u+w "$work/ql" "$work/parts"
rc=0
codeql test run --search-path="$pack" --additional-packs="$work/ql:$work/parts" "$work/parts/test" >"$work/test.out" 2>&1 || rc=$?
cat "$work/test.out" >>"$log"
echo "codeql test run: exit $rc"
if [ "$rc" != 0 ]; then
  diff "$work/parts/test/PartUses/PartUses.expected" "$work/parts/test/PartUses/PartUses.actual" || true
  exit 1
fi

step "3. the query over burl's ui/src"
rm -rf "$work/db-ui"
codeql database create "$work/db-ui" --language=crystal --search-path="$pack" \
  --source-root="$repo/ui/src" >"$work/create.out" 2>&1 || {
  cat "$work/create.out"
  exit 1
}
cat "$work/create.out" >>"$log"
codeql query run --database="$work/db-ui" --additional-packs="$root/ql:$parts" \
  --output="$work/part-uses.bqrs" "$parts/src/PartUses.ql" >>"$log" 2>&1
codeql bqrs decode --format=csv --no-titles "$work/part-uses.bqrs" >"$work/part-uses.csv"
echo 'places  user -> owner'
awk -F, '{ gsub(/"/, ""); n[$2 " -> " $3]++ } END { for (k in n) printf "%6d  %s\n", n[k], k }' "$work/part-uses.csv" | sort -rn

if [ -n "${PARTS_WORK:-}" ]; then
  echo "the rows are in $work/part-uses.csv (kind,user,owner,name,file,line)"
else
  echo "(set PARTS_WORK=<dir> to keep the rows)"
fi
