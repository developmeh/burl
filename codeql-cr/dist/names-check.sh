#!/usr/bin/env bash
# names-check.sh <dist>: the pack for others holds the rule that reads a
# framework's request context, switched off.
#
# ql/lib/LocalFlow.qll reads three lists of names (requestParamsPart,
# requestBlockCall, requestContextParameter) and matches nothing while
# they are empty. Kemal's rows for them are in codeql-cr/kemal-names, a
# model pack the ground-truth bench passes and this pack does not hold.
# A row moved into ql/lib/ext/names.model.yml changes what the taint
# queries report on other people's programs, so this refuses it until
# the move is meant and this file is changed with it:
#
#   - each of the three lists is in <dist>/ql/lib/ext/names.model.yml,
#     once, as `data: []`;
#   - <dist> holds no model pack named burl/crystal-kemal-names.
#
# It needs no CodeQL CLI, so checks.codeql-cr-dist runs it.
#
# Exit 0 clean, 1 refused, 2 when <dist> has no names file.
set -uo pipefail
dist="${1:?usage: names-check.sh <dist>}"
names="$dist/ql/lib/ext/names.model.yml"
[ -f "$names" ] || { echo "names-check: $dist has no ql/lib/ext/names.model.yml" >&2; exit 2; }
bad=0
refuse() { echo "names-check: $*" >&2; bad=1; }

for list in requestParamsPart requestBlockCall requestContextParameter; do
  n=$(grep -c "^      extensible: $list\$" "$names" || true)
  [ "$n" = 1 ] || { refuse "$list is in names.model.yml $n times, not once"; continue; }
  data=$(awk -v want="      extensible: $list" '$0 == want { getline; print; exit }' "$names")
  [ "$data" = "    data: []" ] || refuse "$list has rows in the pack for others (its data line reads '$data'), so the rule is switched on for everyone"
done

if grep -rlsx 'name: burl/crystal-kemal-names' "$dist" --include=qlpack.yml >/dev/null; then
  refuse "the pack for others holds the model pack burl/crystal-kemal-names"
fi

[ "$bad" = 0 ] || { echo "names-check: REFUSED" >&2; exit 1; }
echo "names-check: the three request-context lists are empty in the pack for others"
