#!/usr/bin/env bash
# readme-check.sh <dist>: the README of the pack for others names what the
# pack holds, and nothing else (plan 2459, slice 7).
#
# <dist> is the directory packages.codeql-cr-dist builds, or a copy of it.
# A person installs it and follows its README with no checkout to look
# things up in, so three things about that README must be true:
#
#   - every path written `$pack/...` exists in <dist>;
#   - every path in the first column of "What is in the pack" exists;
#   - the queries its two tables name are the .ql files under ql/src, each
#     once: a query with no row and a row with no query are both refused.
#
# It needs no CodeQL CLI, so checks.codeql-cr-dist runs it. Whether the
# README's commands work is `just codeql-dist-try`, which needs the CLI.
#
# Exit 0 clean, 1 refused, 2 when <dist> is not a pack.
set -uo pipefail
dist="${1:?usage: readme-check.sh <dist>}"
readme="$dist/README.md"
[ -f "$readme" ] && [ -d "$dist/ql/src" ] || {
  echo "readme-check: $dist has no README.md or no ql/src" >&2
  exit 2
}
bad=0
refuse() { echo "readme-check: $*" >&2; bad=1; }

# `$pack/ql/src/security/` and `$pack/sample` alike; a trailing full stop
# or comma belongs to the sentence.
while IFS= read -r path; do
  path="${path%[.,]}"
  [ -e "$dist/$path" ] || refuse "README.md names \$pack/$path, which the pack does not hold"
done < <(grep -o '\$pack/[A-Za-z0-9_./-]*' "$readme" | sed 's/^\$pack\///' | sort -u)

# The section's table rows: | `path` | text |
section() { sed -n "/^## $1\$/,/^## /p" "$readme"; }
first_column() { sed -n 's/^| `\([^`]*\)` |.*/\1/p'; }
held="$(section "What is in the pack" | first_column)"
[ -n "$held" ] || refuse "README.md has no table under \"What is in the pack\""
while IFS= read -r path; do
  [ -z "$path" ] || [ -e "$dist/$path" ] || refuse "\"What is in the pack\" lists $path, which the pack does not hold"
done <<<"$held"

named="$(section "The queries" | first_column | sort)"
shipped="$(find "$dist/ql/src" -name '*.ql' -exec basename {} .ql \; | sort)"
[ -n "$named" ] || refuse "README.md has no table under \"The queries\""
while IFS= read -r q; do
  [ -z "$q" ] || refuse "ql/src has $q.ql, and \"The queries\" has no row for it"
done < <(comm -13 <(printf '%s\n' "$named") <(printf '%s\n' "$shipped"))
while IFS= read -r q; do
  [ -z "$q" ] || refuse "\"The queries\" has a row for $q, and ql/src has no $q.ql"
done < <(comm -23 <(printf '%s\n' "$named") <(printf '%s\n' "$shipped"))
twice="$(printf '%s\n' "$named" "$shipped" | sort | uniq -c | awk '$1 > 2 { print $2 }')"
[ -z "$twice" ] || refuse "named or shipped more than once: $twice"

[ "$bad" = 0 ] || exit 1
echo "readme-check: $(grep -c . <<<"$shipped") queries, each with a row; $(grep -o '\$pack/[A-Za-z0-9_./-]*' "$readme" | sort -u | wc -l) \$pack paths and $(grep -c . <<<"$held") listed paths, all in the pack"
