#!/usr/bin/env bash
# build_map.sh — reverse-coverage map for the muta-cr prototype.
# For each covered line of sample/src/calc.cr, list which spec file(s) hit it.
# Input: kcov cobertura.xml, one per compiled spec binary (see RESULT.md).
# Usage: ./build_map.sh   (run from proto/coverage/). No non-coreutils deps.
set -euo pipefail
cd "$(dirname "$0")/sample"
SRC="src/calc.cr"

# kcov output dir  ->  spec file it was produced from
RUN_DIRS=(kcov-add kcov-sub)
RUN_SPECS=(spec/add_spec.cr spec/sub_spec.cr)

declare -A MAP
for i in "${!RUN_DIRS[@]}"; do
  d="${RUN_DIRS[$i]}"; spec="${RUN_SPECS[$i]}"
  xml=$(ls "$d"/*.????????/cobertura.xml)          # kcov's hashed run dir
  # Pull the calc.cr <class> block, keep <line ...> rows with hits>0.
  block=$(sed -n '/filename=".*calc.cr"/,/<\/class>/p' "$xml")
  while read -r row; do
    ln=$(echo "$row"   | grep -oE 'number="[0-9]+"' | grep -oE '[0-9]+')
    hits=$(echo "$row" | grep -oE 'hits="[0-9]+"'   | grep -oE '[0-9]+')
    [ -n "${ln:-}" ] && [ "${hits:-0}" -gt 0 ] || continue
    MAP[$ln]="${MAP[$ln]:-}${MAP[$ln]:+ }$spec"
  done < <(echo "$block" | grep '<line ')
done

echo "line-to-spec map for $SRC"
echo "-------------------------------------"
nl -ba "$SRC" | while read -r n code; do
  printf 'L%-3s covered-by: %-24s | %s\n' "$n" "${MAP[$n]:-(none)}" "$code"
done
