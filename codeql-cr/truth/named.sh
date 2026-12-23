#!/usr/bin/env bash
# named.sh: whether a mutant turned a case its row names.
#
#   named.sh GUARDS TESTS_LOG TRUTH_LOG
#
# GUARDS is the row's `guards` text. A row names a bench case by its id
# (path/check_after_use, or fixed/path/check_after_use), and a fixture by
# its folder under ql/test/security (LocalTaint) or by a method of that
# folder's test.cr. What turned is read from the two logs: a fixture whose
# test FAILED, a case of a FAIL line of the bench, and for an unlisted
# result every case of the file it is in.
#
# Prints "named: <what>" and exits 0 when one thing that turned is named;
# prints "turned: <everything that turned>" and exits 1 when none is.
set -euo pipefail

truth=$(cd "$(dirname "$0")" && pwd)
fixtures=$(dirname "$truth")/ql/test/security
guards=$1 tests=$2 bench=$3

words=$(grep -oE '[A-Za-z0-9_?!/]+' <<<"$guards" | sed -E 's#^(flawed|fixed)/##' | sort -u)

turned=""
while IFS= read -r dir; do
  [ -n "$dir" ] || continue
  turned="$turned fixture:$dir"
  grep -qxF -- "$dir" <<<"$words" && { echo "named: fixture $dir"; exit 0; }
  while IFS= read -r method; do
    grep -qxF -- "$method" <<<"$words" && { echo "named: fixture $dir ($method)"; exit 0; }
  done < <(sed -nE 's/^[[:space:]]*(private )?def (self\.)?([A-Za-z_?!]+).*/\3/p' "$fixtures/$dir/test.cr" 2>/dev/null)
done < <(grep -oE 'FAILED[^/]*/.*/ql/test/security/[A-Za-z]+/' "$tests" 2>/dev/null | sed -E 's#.*/security/([A-Za-z]+)/#\1#' | sort -u)

while IFS= read -r line; do
  case "$line" in
    "FAIL unlisted result: "*)
      file=$(sed -E 's/.* at ([^:]+):[0-9]+$/\1/' <<<"$line")
      cases=$(awk -F'\t' -v f="$file" '$2 == f { print $1 }' "$truth/cases.tsv" | sort -u)
      ;;
    FAIL*) cases=$(sed -E 's/.*: ([^ ]+) \([^)]*\)$/\1/' <<<"$line") ;;
    *) continue ;;
  esac
  for c in $cases; do
    turned="$turned case:$c"
    grep -qxF -- "$c" <<<"$words" && { echo "named: case $c"; exit 0; }
  done
done < <(grep '^FAIL' "$bench" 2>/dev/null || true)

echo "turned:${turned:- nothing the logs name}"
exit 1
