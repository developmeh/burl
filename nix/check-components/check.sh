#!/usr/bin/env bash
# check.sh <checks> <plantuml> <tsv> <doc>: every flake check is in exactly
# one component, PlantUML's checks are the plantuml component exactly, and
# every check has one row in the catalog a contributor reads.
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
# <doc> is docs/checks.md. A table row there that opens "| `name` |"
# describes the check `name`, and the last "## <component>" heading above
# the row is the component the page files it under. Nothing else in the
# page is read.
#
# Every problem is printed before the exit, so one run names all of them.
set -euo pipefail
checks=$1 plantuml=$2 tsv=$3 doc=$4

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

# One "name<TAB>section" line per catalog row. A heading of more than one
# word, such as "## Running one check", ends the component section.
heading_re='^##[[:space:]]+([^[:space:]]+)[[:space:]]*$'
row_re='^\|[[:space:]]*`([^`]+)`[[:space:]]*\|'
described=$(
  section=
  while IFS= read -r line; do
    if [[ $line =~ $heading_re ]]; then
      section=${BASH_REMATCH[1]}
    elif [[ $line == '## '* ]]; then
      section=
    elif [[ $line =~ $row_re ]]; then
      printf '%s\t%s\n' "${BASH_REMATCH[1]}" "${section:-no component heading}"
    fi
  done <"$doc"
)

undescribed=$(comm -23 <(sort -u "$checks" "$plantuml") <(cut -f1 <<<"$described" | sort -u))
for n in $undescribed; do report "$n is a flake check with no row in docs/checks.md"; done

ghosts=$(comm -13 <(sort -u "$checks" "$plantuml") <(cut -f1 <<<"$described" | grep . | sort -u))
for n in $ghosts; do report "docs/checks.md describes $n, which is not a flake check"; done

twice=$(cut -f1 <<<"$described" | sort | uniq -d)
for n in $twice; do report "docs/checks.md describes $n more than once"; done

declare -A component_of
while IFS=$'\t' read -r name comp _; do component_of[$name]=$comp; done <<<"$rows"
while IFS=$'\t' read -r name section; do
  [ -n "$name" ] || continue
  comp=${component_of[$name]:-}
  [ -n "$comp" ] || continue
  [ "$section" = "$comp" ] || report "docs/checks.md describes $name under '$section', but its component is $comp"
done <<<"$described"

[ "$bad" -eq 0 ] || exit 1
echo "burl-check-components: $(sort -u "$checks" "$plantuml" | grep -c .) checks, each in exactly one of: $allowed"
echo "burl-check-components: docs/checks.md describes each check once, under its component"
