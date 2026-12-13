#!/usr/bin/env bash
# The security queries of ql/src/security, run with the CodeQL CLI (plan
# 2459, slices 4 and 6): first on their own fixtures, then over burl's
# backend/src and ui/src.
#
#   just codeql-security                 # in a temp dir, deleted at the end
#   SECURITY_WORK=/some/dir codeql-cr/demo/security.sh   # kept: the findings are in it
#
# It needs the CLI, so it is a recipe and never a check, like run.sh.
#
# Step 2 is the control. `codeql test run` makes a database of each
# directory under ql/test, runs the query its .qlref names, and compares
# the rows with the .expected file beside it. Each test.cr says which of
# its lines must be a row and which must not.
#
# Step 3 prints how many rows each query has on each tree and writes them
# to findings/<tree>-<query>.csv in the work dir. It does not judge them:
# a finding is a place to read, and the count changes as burl does.
#
# Exit 1 if a fixture's rows differ from its .expected file, or if a
# database cannot be made.
set -euo pipefail

demo=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$demo")
repo=$(dirname "$root")

# The same two preparations as run.sh, for the same reasons: nix reads
# git's tracked set, and the dev shell's PATH has burl's crystal and codeql.
unknown=$(git -C "$root" ls-files --others --exclude-standard .)
if [ -n "$unknown" ]; then
  echo "security.sh: git does not know these files, so nix would leave them out; git add them first:" >&2
  echo "$unknown" >&2
  exit 2
fi
nixq=(--option warn-dirty false)
shell_path=$(nix develop "${nixq[@]}" "$repo#codeql-cr" -c sh -c 'printf %s "$PATH"' 2>/dev/null) || {
  echo "security.sh: could not enter devShells.codeql-cr; run: nix develop .#codeql-cr" >&2
  exit 2
}
export PATH=$shell_path

if [ -n "${SECURITY_WORK:-}" ]; then
  work=$SECURITY_WORK
  mkdir -p "$work"
else
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
fi
log=$work/log.txt
: >"$log"

step() { printf '\n== %s\n' "$*"; }
queries=(ShellInterpolation SqlInterpolation UncheckedPathJoin LocalTaint UnboundedRead WorkBeforeAdmission SecretCompare SqlBuiltEarlier WireToSink LooseFileMode VerdictDropped RescueAdmits SecretPrinted Listeners SizeFromWire UnescapedHtml)

step "1. build the extractor pack (nix)"
nix build "${nixq[@]}" "$repo#codeql-cr-pack" --out-link "$work/pack" >>"$log" 2>&1
# The CLI does not scan a symlinked pack root, so pass the store path.
pack=$(readlink -f "$work/pack")
echo "pack built"

step "2. the controls: each query on its own fixture (codeql test run)"
# The tests run on a copy, because a test run writes beside the fixtures:
# a database while it runs, and an .actual file when the rows differ.
rm -rf "$work/ql"
cp -r "$root/ql" "$work/ql"
chmod -R u+w "$work/ql"
rc=0
codeql test run --search-path="$pack" --additional-packs="$work/ql" "$work/ql/test" >"$work/test.out" 2>&1 || rc=$?
cat "$work/test.out" >>"$log"
# Each fixture is read by its table query and by the same query as a
# code-scanning alert (*Alert.qlref, ql/src/security/code-scanning/).
for t in "${queries[@]}"; do
  for q in "$t" "${t}Alert"; do
    dir=$work/ql/test/security/$t
    # A query with no alert form has no *Alert.qlref: read its table rows only.
    [ -e "$dir/$q.qlref" ] || continue
    want=$(grep -c '^|' "$dir/$q.expected" || true)
    if [ -e "$dir/$q.actual" ]; then
      echo "$q: THE ROWS DIFFER FROM $q.expected"
      diff "$dir/$q.expected" "$dir/$q.actual" | sed -n 1,10p || true
    else
      echo "$q: $want rows on test.cr, as $q.expected has them"
    fi
  done
done
grep -E '^(All [0-9]+ tests passed|[0-9]+ tests passed; [0-9]+ tests failed)' "$work/test.out" || true
echo "codeql test run: exit $rc"
[ "$rc" = 0 ] || exit 1

mkdir -p "$work/findings"
# over TREE: makes a database of burl's TREE/src and runs each query on it.
over() {
  local tree=$1 rc=0
  rm -rf "$work/db-$tree"
  codeql database create "$work/db-$tree" --language=crystal --search-path="$pack" \
    --source-root="$repo/$tree/src" >"$work/create.out" 2>&1 || rc=$?
  cat "$work/create.out" >>"$log"
  grep -o 'codeql-cr-extractor: .*' "$work/create.out"
  if [ "$rc" != 0 ]; then
    echo "codeql database create: exit $rc"
    exit 1
  fi
  for q in "${queries[@]}"; do
    codeql query run --database="$work/db-$tree" --additional-packs="$root/ql" \
      --output="$work/$tree-$q.bqrs" "$root/ql/src/security/$q.ql" >>"$log" 2>&1
    codeql bqrs decode --format=csv --no-titles "$work/$tree-$q.bqrs" >"$work/findings/$tree-$q.csv"
    # A row is one value. The places are the distinct file and line pairs.
    printf '%-20s %4d rows at %4d places\n' "$q" "$(wc -l <"$work/findings/$tree-$q.csv")" \
      "$(cut -d, -f1,2 "$work/findings/$tree-$q.csv" | sort -u | wc -l)"
  done
}

step "3. the queries over burl's backend/src"
over backend

step "4. the queries over burl's ui/src"
over ui

step "done"
if [ -n "${SECURITY_WORK:-}" ]; then
  echo "the rows are in $work/findings"
else
  echo "(set SECURITY_WORK=<dir> to keep the rows, the databases and the full CLI output)"
fi
