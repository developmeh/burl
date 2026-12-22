#!/usr/bin/env bash
# check-manifest.sh: the ground-truth manifest is whole and in step with
# its files. Needs no CodeQL CLI.
#
#   codeql-cr/truth/check-manifest.sh
#
# Refuses, naming each row or file:
#   - a cases.tsv row without eleven columns, or with a value the columns do
#     not allow, or a known-miss or known-false with no cause from the list;
#   - a row whose line does not hold its anchor, or whose anchor is not on
#     exactly one line of its file (an edit above it moved the line);
#   - a .cr file under flawed/ or fixed/ that no row names;
#   - a case file that names the project this set was written in;
#   - a mutants.tsv row without six columns, or whose `before` line is not
#     on exactly one line of its library file, or equals its `after` line (an
#     edit to the library moved it, and the mutant would change nothing);
#   - a method of ql/test/security/*/test.cr named missed... or
#     false_positive... that fixture-misses.tsv does not list, or a listed
#     method that is gone, or a listed truth case cases.tsv does not hold.
# So a miss a fixture records is always counted somewhere, never only left
# out of an .expected file.
#
# Exit 0 clean, 1 refused.
set -euo pipefail

truth=$(cd "$(dirname "$0")" && pwd)
fixtures=$(dirname "$truth")/ql/test/security
bad=0
fail() { echo "check-manifest: $*" >&2; bad=1; }

header=$'case\tfile\tline\tanchor\tclass\tsource_kind\tsyntax\ttaint\tengine\tcause\treason'
[ "$(head -1 "$truth/cases.tsv")" = "$header" ] || fail "cases.tsv: the header is not: $header"

# The causes a known-miss or known-false row may give, one per family that
# has one; README.md says what each means.
miss_causes=" one-call other-object block source sink test-rule stop-too-wide same-name-constant later-write "
false_causes=" bound-value-as-sql no-check-stop no-stop-through-local check-on-call check-on-result one-sided-basename table-lookup false-source name-match-build by-design-syntax check-in-callee taint-lacks-syntax-stop wrong-kind same-name-constant call-keeps-argument "

declare -A cases=() named=()
n=0
while IFS=$'\t' read -r -a f; do
  n=$((n + 1))
  [ "$n" -eq 1 ] && continue
  where="cases.tsv row $n"
  [ "${#f[@]}" -eq 11 ] || { fail "$where: ${#f[@]} columns, not 11"; continue; }
  c=${f[0]} file=${f[1]} line=${f[2]} anchor=${f[3]} class=${f[4]} kind=${f[5]} cause=${f[9]}
  cases[$c]=1
  named[$file]=1
  case "$class" in sql | shell | path | url | tls | hash) ;; *) fail "$where: class '$class'" ;; esac
  case "$kind" in remote | local | none | pending:link) ;;
  *) fail "$where: source_kind '$kind'" ;;
  esac
  declare -A given=()
  if [ "$cause" != "-" ]; then
    for part in $cause; do given[${part%%:*}]=${part#*:}; done
  fi
  i=6
  for fam in syntax taint engine; do
    w=${f[$i]}
    i=$((i + 1))
    case "$w" in must | must-not | known-miss | known-false | -) ;; *) fail "$where: expectation '$w'" ;; esac
    why=${given[$fam]:-}
    case "$w" in
      known-miss) [[ "$miss_causes" == *" $why "* ]] || fail "$where: $fam is known-miss, and its cause '$why' is not one of:$miss_causes" ;;
      known-false) [[ "$false_causes" == *" $why "* ]] || fail "$where: $fam is known-false, and its cause '$why' is not one of:$false_causes" ;;
      *) [ -z "$why" ] || fail "$where: $fam is $w, and gives a cause" ;;
    esac
  done
  unset given
  case "$file" in flawed/*.cr | fixed/*.cr) ;; *) fail "$where: file '$file' is not under flawed/ or fixed/" ;; esac
  [ -f "$truth/$file" ] || { fail "$where: no file $file"; continue; }
  [[ "$line" =~ ^[0-9]+$ ]] || { fail "$where: line '$line'"; continue; }
  got=$(grep -cF -- "$anchor" "$truth/$file" || true)
  [ "$got" = 1 ] || fail "$where: the anchor is on $got lines of $file, not one"
  sed -n "${line}p" "$truth/$file" | grep -qF -- "$anchor" || fail "$where: $file:$line does not hold its anchor"
done <"$truth/cases.tsv"

while IFS= read -r file; do
  rel=${file#"$truth"/}
  [ -n "${named[$rel]:-}" ] || fail "$rel: no row of cases.tsv names it"
  if grep -qi 'burl' "$file"; then fail "$rel: names the project this set was written in"; fi
done < <(find "$truth/flawed" "$truth/fixed" -name '*.cr' | sort)

declare -A listed=()
n=0
while IFS=$'\t' read -r fixture method kind truth_cases note; do
  n=$((n + 1))
  [ "$n" -eq 1 ] && continue
  listed["$fixture $method"]=1
  case "$kind" in missed | false_positive) ;; *) fail "fixture-misses.tsv row $n: kind '$kind'" ;; esac
  grep -qE "^[[:space:]]*(private )?def (self\.)?${method//\?/\\?}([(]|[[:space:]]*$)" "$fixtures/$fixture" 2>/dev/null ||
    fail "fixture-misses.tsv row $n: no def $method in $fixture"
  [ "$truth_cases" = "-" ] && continue
  for c in $truth_cases; do
    [ -n "${cases[$c]:-}" ] || fail "fixture-misses.tsv row $n: no case $c in cases.tsv"
  done
done <"$truth/fixture-misses.tsv"

while IFS=: read -r path _ text; do
  method=$(sed -E 's/^[[:space:]]*(private )?def (self\.)?([A-Za-z_?!]+).*/\3/' <<<"$text")
  fixture=${path#"$fixtures"/}
  [ -n "${listed["$fixture $method"]:-}" ] || fail "$fixture: def $method is not in fixture-misses.tsv"
done < <(grep -nE '^[[:space:]]*(private )?def (self\.)?(handle_)?(missed|false_positive)[A-Za-z_?]*' "$fixtures"/*/test.cr)

# Every mutant still names one line of the library. mutants.sh refuses such
# a row too, but only when that row is run, and a run of some ids never
# reads the others.
ql=$(dirname "$truth")/ql
tab=$'\t'
applied=$(awk -F'\t' -v id="${TRUTH_MUTANT_APPLIED:-}" 'NR > 1 && $1 == id { print $2 "\t" $3 }' "$truth/mutants.tsv")
n=0
while IFS= read -r row; do
  n=$((n + 1))
  [ "$n" -eq 1 ] && continue
  IFS=$'\t' read -r -a m <<<"$row"
  where="mutants.tsv row $n"
  [ "${#m[@]}" -eq 6 ] || { fail "$where: ${#m[@]} columns, not 6"; continue; }
  # mutants.sh runs the bench on a copy with one row applied, and names it:
  # that row's line is gone there by design, for every row that names it.
  [ "${m[1]}$tab${m[2]}" != "$applied" ] || continue
  [ -f "$ql/${m[1]}" ] || { fail "$where (${m[0]}): no file ql/${m[1]}"; continue; }
  got=$(grep -cxF -- "${m[2]}" "$ql/${m[1]}" || true)
  [ "$got" = 1 ] || fail "$where (${m[0]}): its line is on $got lines of ql/${m[1]}, not one"
  [ "${m[2]}" != "${m[3]}" ] || fail "$where (${m[0]}): the line and its replacement are the same"
done <"$truth/mutants.tsv"

if [ "$bad" -ne 0 ]; then
  echo "check-manifest: REFUSED" >&2
  exit 1
fi
echo "check-manifest: $(($(wc -l <"$truth/cases.tsv") - 1)) rows, every case file named, every fixture miss counted, $(($(wc -l <"$truth/mutants.tsv") - 1)) mutants each on one line"
