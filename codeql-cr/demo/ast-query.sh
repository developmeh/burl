#!/usr/bin/env bash
# Slice 3's query, run with the CodeQL CLI (plan 2459): the CLI reads the
# AST tables of burl's backend as the extractor wrote them, and a query
# returns one class's nodes in file and line order.
#
#   just codeql-ast-query                # in a temp dir, deleted at the end
#   AST_QUERY_WORK=/some/dir codeql-cr/demo/ast-query.sh   # kept, to look inside
#
# It needs the CLI, so it is a recipe and never a check, like run.sh.
# checks.codeql-cr-ast-control already holds the extractor's TRAP against
# a second walker without the CLI. This script adds the step that check
# cannot take: the same TRAP, loaded into a database by the CLI and read
# back through ql/lib/Ast.qll, has the same number of nodes of every class.
#
# Exit 1 if a count differs, if a node has no location, if the Def rows
# are out of order, or if a Def row points at source text that does not
# start a method or a proc.
set -euo pipefail

demo=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$demo")
repo=$(dirname "$root")

# The same two preparations as run.sh, for the same reasons: nix reads
# git's tracked set, and the dev shell's PATH has burl's crystal and codeql.
unknown=$(git -C "$root" ls-files --others --exclude-standard .)
if [ -n "$unknown" ]; then
  echo "ast-query.sh: git does not know these files, so nix would leave them out; git add them first:" >&2
  echo "$unknown" >&2
  exit 2
fi
nixq=(--option warn-dirty false)
shell_path=$(nix develop "${nixq[@]}" "$repo#codeql-cr" -c sh -c 'printf %s "$PATH"' 2>/dev/null) || {
  echo "ast-query.sh: could not enter devShells.codeql-cr; run: nix develop .#codeql-cr" >&2
  exit 2
}
export PATH=$shell_path

if [ -n "${AST_QUERY_WORK:-}" ]; then
  work=$AST_QUERY_WORK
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
# The CLI does not scan a symlinked pack root, so pass the store path.
pack=$(readlink -f "$work/pack")
echo "pack built"

step "2. extract backend/src without the CLI, and count each class's rows in the TRAP"
# A node of class Call is one `crystal_call_def(` row, and no other table's
# name ends in `_def`, so counting those lines counts the nodes.
(cd "$repo/backend/src" && find . -name '*.cr' | sed 's|^\./||' | sort) >"$work/files.lst"
rm -rf "$work/trap" "$work/archive"
(cd "$repo/backend/src" && "$pack/tools/linux64/codeql-cr-extractor" extract --file-list "$work/files.lst" \
  --source-archive-dir "$work/archive" --output-dir "$work/trap") >>"$log" 2>&1
# -a: a string literal's bytes can make grep take the TRAP for a binary
# file, and it then stops printing matches.
find "$work/trap" -name '*.trap' -print0 | xargs -0 cat |
  grep -a -o '^crystal_[a-z0-9_]*_def(' | sed 's/^crystal_//; s/_def($//' |
  sort | uniq -c | awk '{print $2 "," $1}' | sort >"$work/trap-counts.csv"
echo "$(wc -l <"$work/files.lst") files, $(awk -F, '{n += $2} END {print n}' "$work/trap-counts.csv") nodes of $(wc -l <"$work/trap-counts.csv") classes in the TRAP"

step "3. make a database of backend/src with the CLI"
rm -rf "$work/db"
rc=0
codeql database create "$work/db" --language=crystal --search-path="$pack" \
  --source-root="$repo/backend/src" >"$work/create.out" 2>&1 || rc=$?
cat "$work/create.out" >>"$log"
grep -o 'codeql-cr-extractor: .*' "$work/create.out"
echo "codeql database create: exit $rc"
[ "$rc" = 0 ] || exit 1
rc=0
codeql dataset check "$work/db/db-crystal" >"$work/check.out" 2>&1 || rc=$?
cat "$work/check.out" >>"$log"
echo "codeql dataset check: exit $rc (the rows keep every \`unique\` and \`#keyset\` the dbscheme declares)"
[ "$rc" = 0 ] || exit 1

query() {
  codeql query run --database="$work/db" --additional-packs="$root/ql" \
    --output="$work/$1.bqrs" "$root/ql/src/$1.ql" >>"$log" 2>&1
  codeql bqrs decode --format=csv --no-titles "$work/$1.bqrs" >"$work/$1.csv"
}

# A class's table is its name in snake case, as Crystal's `underscore`
# writes it: OpAssign is op_assign, and CStructOrUnionDef is
# c_struct_or_union_def.
snake() { sed -E 's/([A-Z])([A-Z][a-z])/\1_\2/g; s/([a-z0-9])([A-Z])/\1_\2/g' | tr '[:upper:]' '[:lower:]'; }

# same_counts TRAP_COUNTS CLI_COUNTS: exit 0 when both name the same
# classes with the same counts, otherwise 1 with the first ten differences.
same_counts() {
  diff <(cat "$1") <(cut -d, -f1,2 "$2" | tr -d '"' | snake | sort) >"$work/counts.diff" && return 0
  sed -n 's/^< \(.*\),\(.*\)$/  \1: the TRAP has \2/p; s/^> \(.*\),\(.*\)$/  \1: the CLI counts \2/p' "$work/counts.diff" >"$work/counts.txt"
  sed -n 1,10p "$work/counts.txt"
  [ "$(wc -l <"$work/counts.txt")" -le 10 ] || echo "  ... and $(($(wc -l <"$work/counts.txt") - 10)) more lines"
  return 1
}

bad=0
step "4. count each class's nodes with the CLI (ql/src/AstNodeCounts.ql) and compare"
query AstNodeCounts
if same_counts "$work/trap-counts.csv" "$work/AstNodeCounts.csv"; then
  echo "the CLI counts $(awk -F, '{n += $2} END {print n}' "$work/AstNodeCounts.csv") nodes of $(wc -l <"$work/AstNodeCounts.csv") classes: per class, as many as the TRAP has rows"
else
  echo "THE COUNTS DIFFER"
  bad=1
fi
unlocated=$(awk -F, '$2 != $3' "$work/AstNodeCounts.csv" | wc -l)
if [ "$unlocated" = 0 ]; then
  echo "locations: every node of every class has one, read through Ast.qll"
else
  echo "NODES OF $unlocated CLASSES HAVE NO LOCATION:"
  awk -F, '$2 != $3 {print "  " $1 ": " $2 " nodes, " $3 " with a location"}' "$work/AstNodeCounts.csv" | sed -n 1,10p
  bad=1
fi
# The comparison, shown to refuse: one node fewer of one class.
awk -F, 'BEGIN {OFS = ","} $1 == "\"Call\"" {$2 -= 1} {print}' "$work/AstNodeCounts.csv" >"$work/planted-counts.csv"
if same_counts "$work/trap-counts.csv" "$work/planted-counts.csv" >"$work/planted.out"; then
  echo "A PLANTED COUNT WAS NOT REFUSED"
  bad=1
else
  echo "planted: one Call fewer in the CLI's counts is refused, naming the class:"
  sed 's/[0-9][0-9]*$/N/' "$work/planted.out"
fi

step "5. one class's nodes in file and line order (ql/src/DefNodes.ql)"
query DefNodes
defs=$(wc -l <"$work/DefNodes.csv")
echo "the first rows of $defs:"
sed -n 1,5p "$work/DefNodes.csv"
want=$(sed -n 's/^def,//p' "$work/trap-counts.csv")
if [ "$defs" = "$want" ]; then
  echo "rows: as many as the TRAP has Def nodes"
else
  echo "ROWS: $defs, AND THE TRAP HAS $want Def NODES"
  bad=1
fi

# in_order CSV: exit 0 when the rows are sorted by file, then line, then
# column, the two numbers compared as numbers.
in_order() { LC_ALL=C sort -c -t, -k1,1 -k2,2n -k3,3n "$1" 2>/dev/null; }
if in_order "$work/DefNodes.csv"; then
  echo "order: by file, then line, then column"
else
  echo "THE ROWS ARE OUT OF ORDER"
  bad=1
fi
# The order test, shown to refuse: the first two rows changed places.
{ sed -n 2p "$work/DefNodes.csv"; sed -n 1p "$work/DefNodes.csv"; sed 1,2d "$work/DefNodes.csv"; } >"$work/planted-order.csv"
if in_order "$work/planted-order.csv"; then
  echo "A PLANTED ORDER WAS NOT REFUSED"
  bad=1
else
  echo "planted: the first two rows changed places is refused"
fi

# Each row against the source file, which the CLI never saw as text: the
# compiler makes a Def for a method (`def`, `abstract def`) and one for a
# proc literal (`->`), and nothing else.
elsewhere=0
while IFS=, read -r file line column _; do
  file=${file//\"/}
  text=$(sed -n "${line}p" "$repo/backend/src/$file" | cut -c"$column"-)
  case $text in
    "def "* | "abstract def "* | "->"*) ;;
    *)
      elsewhere=$((elsewhere + 1))
      [ "$elsewhere" -gt 5 ] || echo "  $file:$line:$column is not the start of a method or a proc: $text"
      ;;
  esac
done <"$work/DefNodes.csv"
if [ "$elsewhere" = 0 ]; then
  echo "places: every row's line and column is where the source starts a method (def, abstract def) or a proc (->)"
else
  echo "$elsewhere ROWS POINT ELSEWHERE"
  bad=1
fi

step "done"
if [ "$bad" = 0 ]; then echo "the CLI reads the AST tables as the extractor wrote them"; else echo "SOMETHING DIFFERED"; fi
echo "(set AST_QUERY_WORK=<dir> to keep the database, the TRAP and the full CLI output)"
exit "$bad"
