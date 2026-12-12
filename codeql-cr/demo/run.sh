#!/usr/bin/env bash
# The codeql-cr demo in one command: build the extractor pack, build and
# run the toy app, make a CodeQL database of it and of a file that does
# not parse, run every query, and check each planted case.
#
#   just codeql-demo                 # in a temp dir, deleted at the end
#   DEMO_WORK=/some/dir codeql-cr/demo/run.sh   # kept, to look inside
#
# The work dir holds the pack link, the app binary, the Crystal cache,
# the databases and the full CLI output in log.txt; nothing is written in
# the source tree. The output is meant to match demo/EXPECTED.txt line for
# line. Exit 1 if any planted case comes out other than its DEMO comment
# says.
set -euo pipefail

demo=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$demo")
repo=$(dirname "$root")

# burl's flake is read from git's tracked set, so a file git does not
# know is left out of the pack without a word. Refuse instead, as
# `just check` does.
unknown=$(git -C "$root" ls-files --others --exclude-standard .)
if [ -n "$unknown" ]; then
  echo "run.sh: git does not know these files, so nix would leave them out; git add them first:" >&2
  echo "$unknown" >&2
  exit 2
fi

# Use devShells.codeql-cr's PATH, which has burl's crystal and codeql,
# whatever crystal is on the caller's. It is read quietly: nix prints
# "building ..." only the first time, and warnings about burl's flake
# settings every time, and either would make the output differ.
nixq=(--option warn-dirty false)
shell_path=$(nix develop "${nixq[@]}" "$repo#codeql-cr" -c sh -c 'printf %s "$PATH"' 2>/dev/null) || {
  echo "run.sh: could not enter devShells.codeql-cr; run: nix develop .#codeql-cr" >&2
  exit 2
}
export PATH=$shell_path

if [ -n "${DEMO_WORK:-}" ]; then
  work=$DEMO_WORK
  mkdir -p "$work"
else
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
fi
log=$work/log.txt
: >"$log"
export CRYSTAL_CACHE_DIR=$work/crystal-cache

step() { printf '\n== %s\n' "$*"; }

step "1. build the extractor pack (nix)"
nix build "${nixq[@]}" "$repo#codeql-cr-pack" --out-link "$work/pack" >>"$log" 2>&1
# The CLI does not scan a symlinked pack root, so pass the store path.
pack=$(readlink -f "$work/pack")
echo "pack built; $(find "$root/src" -name '*.cr' | sort | xargs cat | wc -l) lines of extractor, $(wc -l <"$root/ql/lib/crystal.dbscheme") lines of dbscheme"

step "2. build and run the app (crystal $(crystal env CRYSTAL_VERSION))"
(cd "$demo/app" && crystal build src/pingnote.cr -o "$work/pingnote") >>"$log" 2>&1
echo "built $(cat "$demo"/app/src/*.cr "$demo"/app/src/pingnote/*.cr | wc -l) lines in $(ls "$demo"/app/src/*.cr "$demo"/app/src/pingnote/*.cr | wc -l) files"
notes=$work/notes
rm -rf "$notes"
mkdir -p "$notes/notes"
echo "water the plants" >"$notes/notes/todo"
echo "this file is outside the notes directory" >"$notes/secret.txt"
run() {
  echo "\$ pingnote notes $1 \"$2\""
  (cd "$notes" && "$work/pingnote" notes "$@" 2>&1) || echo "(exit $?)"
}
run ping 'a.test; echo INJECTED'
run ping-argv 'a.test; echo INJECTED'
run ping-quoted 'a.test; echo INJECTED'
run ping-twice 'a.test; echo INJECTED'
run echo 'hi; echo INJECTED'
run find "x' OR '1'='1"
run find-param "x' OR '1'='1"
run recent 3
run read ../secret.txt
run read-checked ../secret.txt
run read-visible ../secret.txt

# database create prints timestamps; keep only the lines that say what
# the extractor did, with this checkout's path shortened to demo/.
create() {
  local db=$1 src=$2 rc=0
  rm -rf "$db"
  codeql database create "$db" --language=crystal --search-path="$pack" \
    --source-root="$src" >"$work/create.out" 2>&1 || rc=$?
  cat "$work/create.out" >>"$log"
  grep -o 'codeql-cr-extractor: .*' "$work/create.out" | sed "s|$demo/|demo/|g"
  grep -E '^Successfully created' "$work/create.out" | sed "s| at .*||"
  echo "codeql database create: exit $rc"
}

# Prints a query's source the first time it runs, then its result.
declare -A shown=()
query() {
  local db=$1 q=$2
  if [ -z "${shown[$q]:-}" ]; then
    shown[$q]=1
    echo "-- ql/src/$q.ql"
    cat "$root/ql/src/$q.ql"
    echo "-- result"
  else
    echo "-- $q (source above), result"
  fi
  codeql query run --database="$db" --additional-packs="$root/ql" \
    --output="$work/$q.bqrs" "$root/ql/src/$q.ql" >>"$log" 2>&1
  codeql bqrs decode --format=text "$work/$q.bqrs"
}

step "3. make a database of demo/app"
create "$work/db-app" "$demo/app"

step "4. run the queries on demo/app"
for q in TopLevelDefs ShellOutInterpolation SqlInterpolation UncheckedPath ParseErrors; do
  query "$work/db-app" "$q"
done

step "5. check every planted case (the DEMO comments in demo/app)"
# A DEMO comment says what the query should do on its line:
#   found          vulnerable, and the query flags it (positive control)
#   safe           safe, and the query does not flag it (negative control)
#   missed         vulnerable, and the query does not see it (false negative)
#   false-positive safe, and the query flags it anyway
declare -A query_for=([shell]=ShellOutInterpolation [sql]=SqlInterpolation [path]=UncheckedPath)
bad=0
printf '%-28s %-6s %-15s %s\n' "line" "query" "planted as" "result"
while IFS=: read -r file line rest; do
  kind=$(sed -E 's/.*# DEMO ([a-z]+) .*/\1/' <<<"$rest")
  expect=$(sed -E 's/.*# DEMO [a-z]+ ([a-z-]+).*/\1/' <<<"$rest")
  q=${query_for[$kind]}
  codeql bqrs decode --format=csv --no-titles "$work/$q.bqrs" >"$work/$q.csv"
  if grep -q "^\"$file\",$line," "$work/$q.csv"; then got=flagged; else got="not flagged"; fi
  case $expect in found | false-positive) want=flagged ;; *) want="not flagged" ;; esac
  verdict="as planted"
  if [ "$got" != "$want" ]; then verdict="UNEXPECTED"; bad=1; fi
  printf '%-28s %-6s %-15s %s (%s)\n' "$file:$line" "$kind" "$expect" "$got" "$verdict"
done < <(cd "$demo/app" && grep -rn --include='*.cr' '# DEMO ' src | sort -t: -k1,1 -k2,2n)

step "6. a file that does not parse: demo/broken"
create "$work/db-broken" "$demo/broken"
echo "-- what the CLI reports (codeql database export-diagnostics)"
codeql database export-diagnostics "$work/db-broken" --format=text 2>>"$log" |
  grep -v '^$' | sed "s|$demo/|demo/|g"
for q in ParseErrors TopLevelDefs ShellOutInterpolation; do
  query "$work/db-broken" "$q"
done

step "done"
if [ "$bad" = 0 ]; then echo "every planted case came out as planted"; else echo "SOME PLANTED CASES DID NOT"; fi
echo "(set DEMO_WORK=<dir> to keep the databases and the full CLI output)"
exit "$bad"
