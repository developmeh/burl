#!/usr/bin/env bash
# muta-cr's sites against the bash tool's, fixture by fixture.
#
#   sites-parity.sh <muta-cr> <mutation-dir> <fixtures-dir>
#
# Each fixture is run through `muta-cr sites` and through mask.awk plus
# sites.awk. The rows only one side lists must be exactly the fixture's
# rows in <fixtures-dir>/awk-parity.tsv, each naming the awk defect it
# shows; a fixture with no rows there must agree row for row. A fixture
# listed there but missing, or a row that no longer differs, fails too:
# an explanation nothing exercises proves nothing.
set -euo pipefail
muta="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
awkdir="$(cd "$2" && pwd)"
fx="$(cd "$3" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# A project holding only the fixtures, with Linux's macro flags.
mkdir -p "$work/p/sites"
cp "$fx"/*.cr "$work/p/sites/"
cat > "$work/p/muta-cr.yml" <<'YAML'
version: 1
roots:
  - name: fixtures
    dir: .
    src: sites
macro_flags:
  set: [linux]
  unset: [darwin]
YAML

grep -v '^#' "$fx/awk-parity.tsv" | awk -F'\t' 'NF' > "$work/table"
awk -F'\t' '{ print $1 }' "$work/table" | sort -u | while read -r f; do
  [ -f "$fx/$f" ] || { echo "sites-parity: awk-parity.tsv names $f, which is not a fixture" >&2; exit 1; }
done

fail=0 fixtures=0 rows=0
for path in "$work"/p/sites/*.cr; do
  f="$(basename "$path")"
  fixtures=$((fixtures + 1))
  ( cd "$work/p" && "$muta" sites --rev 0 "sites/$f" ) | tail -n +2 | cut -d: -f2- | LC_ALL=C sort > "$work/m"
  ( cd "$work/p" && grep -Hn '' "sites/$f" | awk -f "$awkdir/mask.awk" -f "$awkdir/sites.awk" ) |
    cut -d: -f2- | LC_ALL=C sort > "$work/a"
  [ -s "$work/m" ] || { echo "sites-parity: $f: muta-cr lists no sites" >&2; fail=1; }
  { LC_ALL=C comm -23 "$work/m" "$work/a" | sed 's/^/muta-cr\t/'
    LC_ALL=C comm -13 "$work/m" "$work/a" | sed 's/^/awk\t/'; } | LC_ALL=C sort > "$work/got"
  awk -F'\t' -v f="$f" '$1 == f { print $2 "\t" $3 }' "$work/table" | LC_ALL=C sort > "$work/want"
  if cmp -s "$work/got" "$work/want"; then
    n="$(wc -l < "$work/want")"
    rows=$((rows + n))
    echo "sites-parity: $f: $(wc -l < "$work/m") sites, $n differing rows, as listed"
  else
    echo "sites-parity: $f: the differing rows are not the ones listed" >&2
    echo "  listed only:" >&2; LC_ALL=C comm -13 "$work/got" "$work/want" | sed 's/^/    /' >&2
    echo "  found only:" >&2; LC_ALL=C comm -23 "$work/got" "$work/want" | sed 's/^/    /' >&2
    fail=1
  fi
done
[ "$rows" = "$(wc -l < "$work/table")" ] || { echo "sites-parity: $rows rows matched, the table has $(wc -l < "$work/table")" >&2; fail=1; }
[ "$fail" = 0 ] || exit 1
echo "sites-parity: $fixtures fixtures, $rows differing rows, each explained"
