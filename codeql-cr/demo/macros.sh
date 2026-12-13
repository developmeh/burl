#!/usr/bin/env bash
# The macro queries of ql/src/macros, run with the CodeQL CLI (plan 2459,
# slice 9): first on the control program of ql/test/macros, then, when
# asked, over one of burl's trees.
#
#   just codeql-macros                   # in a temp dir, deleted at the end
#   MACROS_WORK=/some/dir codeql-cr/demo/macros.sh       # kept: the rows are in it
#   MACROS_TREE=backend MACROS_EXPANSIONS=/dir/of/jsonl codeql-cr/demo/macros.sh
#
# It needs the CLI, so it is a recipe and never a check, like run.sh. It
# does not need the compiler: the expansions it loads are files that
# expanded/run.sh printed earlier.
#
# Step 2 is the control. `codeql test run` makes a database of
# ql/test/macros with the two *.expansions.jsonl files there loaded, and
# compares each query's rows with the .expected file beside it.
#
# Step 3 makes two databases of the same program, one with no expansions
# and one with them, and runs the queries that read written code on both.
# The rows must be the same: loading expansions adds to a database and
# changes nothing a query over `Ast::` sees.
#
# Step 4 runs only with MACROS_TREE and MACROS_EXPANSIONS set. It makes a
# database of burl's MACROS_TREE/src with the expansions in
# MACROS_EXPANSIONS, prints how many rows each macro query has, and writes
# them to rows/ in the work dir. It does not judge them.
#
# Exit 1 if a control's rows differ, or if a database cannot be made.
set -euo pipefail

demo=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$demo")
repo=$(dirname "$root")

# The same two preparations as run.sh, for the same reasons: nix reads
# git's tracked set, and the dev shell's PATH has burl's crystal and codeql.
unknown=$(git -C "$root" ls-files --others --exclude-standard .)
if [ -n "$unknown" ]; then
  echo "macros.sh: git does not know these files, so nix would leave them out; git add them first:" >&2
  echo "$unknown" >&2
  exit 2
fi
nixq=(--option warn-dirty false)
shell_path=$(nix develop "${nixq[@]}" "$repo#codeql-cr" -c sh -c 'printf %s "$PATH"' 2>/dev/null) || {
  echo "macros.sh: could not enter devShells.codeql-cr; run: nix develop .#codeql-cr" >&2
  exit 2
}
export PATH=$shell_path

if [ -n "${MACROS_WORK:-}" ]; then
  work=$MACROS_WORK
  mkdir -p "$work"
else
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
fi
log=$work/log.txt
: >"$log"

step() { printf '\n== %s\n' "$*"; }
# The queries that read the parser's tree alone, and the ones that read
# the expansion pass.
written=(AstNodeCounts DefNodes TopLevelDefs macros/MacroDefinitions macros/InlineMacros macros/PossibleMacroCalls)
expanded=(macros/MacroExpansions macros/ExpandedDefs macros/OneSystemOnly macros/NeverExpanded)

step "1. build the extractor pack (nix)"
nix build "${nixq[@]}" "$repo#codeql-cr-pack" --out-link "$work/pack" >>"$log" 2>&1
# The CLI does not scan a symlinked pack root, so pass the store path.
pack=$(readlink -f "$work/pack")
echo "pack built"

step "2. the control: each macro query on ql/test/macros (codeql test run)"
# The tests run on a copy, because a test run writes beside the program:
# a database while it runs, and an .actual file when the rows differ.
rm -rf "$work/ql"
cp -r "$root/ql" "$work/ql"
chmod -R u+w "$work/ql"
rc=0
codeql test run --search-path="$pack" --additional-packs="$work/ql" "$work/ql/test/macros" >"$work/test.out" 2>&1 || rc=$?
cat "$work/test.out" >>"$log"
grep -o 'codeql-cr-extractor: [0-9]* expansion.*' "$work/test.out" || true
for expected in "$work"/ql/test/macros/*.expected; do
  q=$(basename "$expected" .expected)
  if [ -e "$work/ql/test/macros/$q.actual" ]; then
    echo "$q: THE ROWS DIFFER FROM $q.expected"
    diff "$expected" "$work/ql/test/macros/$q.actual" | sed -n 1,10p || true
  else
    echo "$q: $(grep -c '^|' "$expected" || true) rows, as $q.expected has them"
  fi
done
grep -E '^(All [0-9]+ tests passed|[0-9]+ tests passed; [0-9]+ tests failed)' "$work/test.out" || true
echo "codeql test run: exit $rc"
[ "$rc" = 0 ] || exit 1

mkdir -p "$work/rows"
# database NAME SOURCE_ROOT [EXPANSIONS]: makes the database db-NAME.
database() {
  local name=$1 source=$2 rc=0
  local option=()
  [ $# -lt 3 ] || option=(--extractor-option "crystal.expansions=$3")
  rm -rf "$work/db-$name"
  codeql database create "$work/db-$name" --language=crystal --search-path="$pack" \
    --source-root="$source" "${option[@]}" >"$work/create.out" 2>&1 || rc=$?
  cat "$work/create.out" >>"$log"
  grep -o 'codeql-cr-extractor: .*' "$work/create.out"
  if [ "$rc" != 0 ]; then
    echo "codeql database create: exit $rc"
    exit 1
  fi
}
# rows NAME QUERY: runs QUERY on db-NAME and writes rows/NAME-QUERY.csv.
rows() {
  local name=$1 q=$2
  local out=$work/rows/$name-${q##*/}
  codeql query run --database="$work/db-$name" --additional-packs="$root/ql" \
    --output="$out.bqrs" "$root/ql/src/$q.ql" >>"$log" 2>&1
  codeql bqrs decode --format=csv --no-titles "$out.bqrs" >"$out.csv"
}

step "3. the same program with and without expansions: written code reads the same"
database plain "$root/ql/test/macros"
database loaded "$root/ql/test/macros" "$root/ql/test/macros"
same=0
for q in "${written[@]}"; do
  rows plain "$q"
  rows loaded "$q"
  n=$(wc -l <"$work/rows/plain-${q##*/}.csv")
  if cmp -s "$work/rows/plain-${q##*/}.csv" "$work/rows/loaded-${q##*/}.csv"; then
    printf '%-20s %4d rows, the same with expansions loaded\n' "${q##*/}" "$n"
  else
    printf '%-20s THE ROWS DIFFER WITH EXPANSIONS LOADED\n' "${q##*/}"
    diff "$work/rows/plain-${q##*/}.csv" "$work/rows/loaded-${q##*/}.csv" | sed -n 1,10p || true
    same=1
  fi
done
for q in "${expanded[@]}"; do
  rows plain "$q"
  rows loaded "$q"
  printf '%-20s %4d rows without expansions, %4d with\n' "${q##*/}" \
    "$(wc -l <"$work/rows/plain-${q##*/}.csv")" "$(wc -l <"$work/rows/loaded-${q##*/}.csv")"
  if [ -s "$work/rows/plain-${q##*/}.csv" ]; then
    echo "${q##*/}: A DATABASE WITH NO EXPANSIONS HAS ROWS"
    same=1
  fi
done
[ "$same" = 0 ] || exit 1

if [ -n "${MACROS_TREE:-}" ] && [ -n "${MACROS_EXPANSIONS:-}" ]; then
  step "4. the queries over burl's $MACROS_TREE/src, with the expansions in $MACROS_EXPANSIONS"
  database "$MACROS_TREE" "$repo/$MACROS_TREE/src" "$MACROS_EXPANSIONS"
  for q in "${written[@]:3}" "${expanded[@]}"; do
    rows "$MACROS_TREE" "$q"
    printf '%-20s %5d rows\n' "${q##*/}" "$(wc -l <"$work/rows/$MACROS_TREE-${q##*/}.csv")"
  done
else
  step "4. skipped: set MACROS_TREE and MACROS_EXPANSIONS to run the queries over one of burl's trees"
fi

step "done"
if [ -n "${MACROS_WORK:-}" ]; then
  echo "the rows are in $work/rows"
else
  echo "(set MACROS_WORK=<dir> to keep the rows, the databases and the full CLI output)"
fi
