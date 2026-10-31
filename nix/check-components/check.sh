#!/usr/bin/env bash
# check.sh <checks> <plantuml> <tsv>: every flake check is in exactly one
# component, and PlantUML's checks are the plantuml component exactly.
#
# <checks> and <plantuml> are one check name per line, as the flake
# evaluates `checks.<system>` and `legacyPackages.<system>.plantumlChecks`.
# <tsv> is nix/check-components.tsv. `just check <component>` runs only
# what the TSV lists, so a check missing from it would run under no
# component, and one listed twice would run under two.
#
# The set matters as well as the row. With no argument, `just check`
# builds `checks` through `nix flake check` and builds the plantuml
# component's rows from `plantumlChecks`. So a PlantUML check filed under
# another component is built by neither and never runs. A name in both
# sets would hide one of the two.
#
# Every problem is printed before the exit, so one run names all of them.
set -euo pipefail
checks=$1 plantuml=$2 tsv=$3

allowed=$(sed -n 's/^# components: //p' "$tsv")
if [ -z "$allowed" ]; then
  echo "burl-check-components: $tsv has no '# components:' line." >&2
  exit 1
fi
rows=$(grep -v '^#' "$tsv" | grep -v '^$')

bad=0
report() { echo "burl-check-components: $*" >&2; bad=1; }

both=$(comm -12 <(sort -u "$checks") <(sort -u "$plantuml"))
for n in $both; do report "$n is in both checks and plantumlChecks"; done

while IFS=$'\t' read -r name comp extra; do
  [ -z "$extra" ] || report "row '$name' has more than two fields"
  case " $allowed " in *" $comp "*) ;; *) report "$name is under '$comp', which is not a component ($allowed)" ;; esac
  if grep -qxF -- "$name" "$plantuml"; then
    [ "$comp" = plantuml ] || report "$name is in plantumlChecks but under '$comp'; only the plantuml component builds plantumlChecks"
  elif grep -qxF -- "$name" "$checks"; then
    [ "$comp" != plantuml ] || report "$name is in checks but under 'plantuml'; the plantuml component builds only plantumlChecks"
  fi
done <<<"$rows"

dups=$(cut -f1 <<<"$rows" | sort | uniq -d)
for n in $dups; do report "$n is listed more than once"; done

missing=$(comm -23 <(sort -u "$checks" "$plantuml") <(cut -f1 <<<"$rows" | sort -u))
for n in $missing; do report "$n is a flake check in no component"; done

stale=$(comm -13 <(sort -u "$checks" "$plantuml") <(cut -f1 <<<"$rows" | sort -u))
for n in $stale; do report "$n is listed but is not a flake check"; done

[ "$bad" -eq 0 ] || exit 1
echo "burl-check-components: $(sort -u "$checks" "$plantuml" | grep -c .) checks, each in exactly one of: $allowed"
