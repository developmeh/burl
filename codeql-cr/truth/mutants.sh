#!/usr/bin/env bash
# mutants.sh: how strong the tests are, as T of U.
#
#   CODEQL_CR_PACK=<built pack> codeql-cr/truth/mutants.sh WORKDIR [ID...]
#
# For each row of mutants.tsv (or only the ids given): copies ql/ and
# truth/ into WORKDIR/<id>, replaces the row's `before` line with its
# `after` line in that copy (refusing unless exactly one line matches and
# exactly one line changes), then runs the fixture tests and run.sh on the
# copy. The mutant is red when a fixture or a bench case its row names in
# `guards` turns (named.sh says which); "RED, NOT AS NAMED" when something
# else turns; "DID NOT RUN" when the queries or the bench could not run;
# and green when both pass. Only red counts in T. A
# green mutant is a source, sink, receiver or stop the tests would not
# miss: it gets a case, or a written reason in its row's `guards`.
#
# One CodeQL job at a time; a run of the whole list takes about a minute
# and a half a row on the laptop. Exit 0 when every mutant run was red,
# 1 when any stayed green or did not run, 2 for a setup problem.
set -euo pipefail

truth=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$truth")
codeql=${CODEQL:-codeql}
pack=${CODEQL_CR_PACK:?set CODEQL_CR_PACK to a built codeql-cr-pack}
work=${1:?usage: mutants.sh WORKDIR [ID...]}
shift
mkdir -p "$work"
want=" $* "

T=0 U=0 green="" broken="" unnamed=""
while IFS=$'\t' read -r id file before after guards measured; do
  [ "$id" = id ] && continue
  [ "$want" = "  " ] || [[ "$want" == *" $id "* ]] || continue
  d=$work/$id
  rm -rf "$d"
  mkdir -p "$d/codeql-cr"
  cp -r "$root/ql" "$truth" "$root/kemal-names" "$d/codeql-cr/"
  target=$d/codeql-cr/ql/$file
  matches=$(grep -cxF -- "$before" "$target" || true)
  [ "$matches" = 1 ] || { echo "mutants.sh: $id: the line is on $matches lines of $file, not one" >&2; exit 2; }
  BEFORE=$before AFTER=$after awk '$0 == ENVIRON["BEFORE"] { print ENVIRON["AFTER"]; next } { print }' "$target" >"$target.new"
  mv "$target.new" "$target"
  changed=$(diff "$root/ql/$file" "$target" | grep -c '^>' || true)
  [ "$changed" = 1 ] || { echo "mutants.sh: $id: $changed lines changed, not one" >&2; exit 2; }
  U=$((U + 1))
  red=no
  "$codeql" test run --search-path="$pack" --additional-packs="$d/codeql-cr/ql" "$d/codeql-cr/ql/test" </dev/null >"$d/tests.log" 2>&1 || red=yes
  bench=0
  TRUTH_MUTANT_APPLIED=$id "$d/codeql-cr/truth/run.sh" "$d/truth-work" </dev/null >"$d/truth.log" 2>&1 || bench=$?
  [ "$bench" = 0 ] || red=yes
  # A mutant whose queries do not compile or run proves nothing about the
  # tests: it is counted in U and not in T, and named apart.
  # run.sh ends with 2 when it could not run the bench at all (a manifest
  # that does not check, no CLI, a failed create): that is no verdict.
  if [ "$bench" = 2 ] || grep -qiE 'fatal|compilation failed|error: |run.sh: (database create|analyze) failed' "$d/tests.log" "$d/truth.log"; then
    broken="$broken $id"
    echo "$id DID NOT RUN"
    continue
  fi
  if [ "$red" != yes ]; then
    green="$green $id"
    echo "$id GREEN"
  elif what=$("$truth/named.sh" "$guards" "$d/tests.log" "$d/truth.log"); then
    T=$((T + 1))
    echo "$id red ($what)"
  else
    # Something turned, and nothing the row names: the row does not say
    # what guards this line, so it is not counted.
    unnamed="$unnamed $id"
    echo "$id RED, NOT AS NAMED ($what)"
  fi
done <"$truth/mutants.tsv"

echo "T $T of U $U mutants turned a test red"
[ -z "$broken" ] || echo "did not run:$broken"
[ -z "$green" ] || echo "green:$green"
[ -z "$unnamed" ] || echo "red, not as named:$unnamed"
[ -z "$green$broken$unnamed" ] || exit 1
