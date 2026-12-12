#!/usr/bin/env bash
# muta-cr's sites against the bash tool's, fixture by fixture.
#
#   sites-parity.sh <muta-cr> <mutation-dir> <fixtures-dir> [<tree> <files>]
#
# Each fixture is run through `muta-cr sites` and through mask.awk plus
# sites.awk. The rows only one side lists must be exactly the fixture's
# rows in <fixtures-dir>/awk-parity.tsv, each naming the awk defect it
# shows; a fixture with no rows there must agree row for row. A fixture
# listed there but missing, or a row that no longer differs, fails too:
# an explanation nothing exercises proves nothing.
#
# muta-cr lists no site inside a `macro` definition's body, and the bash
# tool does. A fixture row is explained as `macro body` exactly when
# `muta-cr sites --macro-bodies` puts its line inside one. With <tree>
# (a project with a muta-cr.yml) and <files> (its sources, one per line),
# every such site in the tree is named too and counted in the verdict,
# so what the rule leaves out of a run is printed by the check and never
# only absent from a list.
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
  ( cd "$work/p" && "$muta" sites --macro-bodies "sites/$f" ) | cut -d: -f2- > "$work/ranges"
  while IFS=$'\t' read -r row why; do
    inside="$(awk -F: -v l="${row%%:*}" '$1 <= l && l <= $2 { n++ } END { print n ? "yes" : "no" }' "$work/ranges")"
    case "$why" in "macro body"*) said=yes ;; *) said=no ;; esac
    if [ "$inside" != "$said" ]; then
      echo "sites-parity: $f: $row is explained as \"$why\", and inside a macro definition: $inside" >&2
      fail=1
    fi
  done < <(awk -F'\t' -v f="$f" '$1 == f && $2 == "awk" { print $3 "\t" $4 }' "$work/table")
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

tree_part=""
if [ -n "${4:-}" ]; then
  tree="$(cd "$4" && pwd)"
  files="$(cd "$(dirname "$5")" && pwd)/$(basename "$5")"
  ( cd "$tree" && "$muta" sites --config muta-cr.yml --rev tree --files "$files" ) | tail -n +2 | LC_ALL=C sort > "$work/tm"
  ( cd "$tree" && xargs grep -Hn '' < "$files" | awk -f "$awkdir/mask.awk" -f "$awkdir/sites.awk" ) | LC_ALL=C sort > "$work/ta"
  ( cd "$tree" && "$muta" sites --macro-bodies --config muta-cr.yml --files "$files" ) > "$work/tranges"
  LC_ALL=C comm -13 "$work/tm" "$work/ta" |
    awk -F: 'NR == FNR { n[$1]++; a[$1, n[$1]] = $2; b[$1, n[$1]] = $3; next }
             { for (i = 1; i <= n[$1]; i++) if ($2 + 0 >= a[$1, i] + 0 && $2 + 0 <= b[$1, i] + 0) { print; break } }' \
      "$work/tranges" - > "$work/tinside"
  sed 's/^/sites-parity: tree: /; s/$/ -- only the bash tool lists it: it is inside a macro definition, whose body muta-cr does not list/' "$work/tinside"
  tree_part="; tree: $(wc -l < "$work/tranges") macro definitions, $(wc -l < "$work/tinside") site(s) inside them that only the bash tool lists"
fi
[ "$fail" = 0 ] || exit 1
echo "sites-parity: $fixtures fixtures, $rows differing rows, each explained$tree_part"
