#!/usr/bin/env bash
# Measure `fixtures/render/provenance.tsv`'s origin column (plan 1354,
# backlog line "provenance.tsv's origin is attested, but it could be
# measured"). Each row says whose bytes its fixture is: `oracle-1.2026.3`
# (the 1.2026.3 jar's own drawing) or `shard` (the shard's own). This draws
# every row's source on the 1.2026.3 jar and compares it with the fixture,
# both with `<?plantuml ...?>` and `<?plantuml-src ...?>` cut, then fails on
#   - an `oracle-1.2026.3` row whose fixture the jar does not draw, and
#   - a `shard` row whose fixture the jar draws byte for byte.
# A row with no source, or a source the jar will not draw, fails too: the
# column is then attested again, not measured.
#
# Usage: provenance-origin-check.sh JAR FIXTURES_DIR
#   JAR           the 1.2026.3 `plantuml` wrapper (`nix build .#plantuml-oracle`)
#   FIXTURES_DIR  plantuml/spec/fixtures
# Environment: JOBS (default 4) bounds the concurrent jars.
#
# A row's source, first that exists:
#   1. raster/<name>.puml     the raster corpus's source of the same name
#   2. render/provenance-src/<name>.puml
#                             the body the spec draws, for a fixture with
#                             neither of the others (the oracle-only ones)
#   3. the fixture's own `<?plantuml-src ...?>`, decoded by the jar
#
# The verdict is a function of the measurements, so the controls at the end
# reuse them: the same verdict, run on the table with one origin flipped,
# must come out red. A verdict that cannot fail proves nothing.
set -u

jar=${1:?JAR}
fx=${2:?FIXTURES_DIR}
tsv=$fx/render/provenance.tsv
jobs=${JOBS:-4}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail() { echo "provenance-origin-check: $*" >&2; exit 1; }

v=$("$jar" -version 2>&1 | head -1)
case $v in
  "PlantUML version 1.2026.3 / 208af3a "*) ;;
  *) fail "the jar says: $v (want 1.2026.3 / 208af3a)" ;;
esac

# The jar's picture with its two processing instructions cut: the version
# stamp and the encoded source, the things that differ whatever is drawn.
norm() { sed -E 's/<\?plantuml-src [^?]*\?>//g; s/<\?plantuml [0-9.]+\?>//g' "$1"; }

# measure PATH: writes $work/<n>.res holding `match`, `differ` or
# `nosource` / `nodraw` with the reason after a tab.
measure() {
  local path=$1 n=${1%.svg} fixture=$fx/render/$1 src=
  n=${n#o3/}
  local key=${1//\//__}
  if [ -f "$fx/raster/$n.puml" ]; then
    src=$fx/raster/$n.puml
  elif [ -f "$fx/render/provenance-src/$n.puml" ]; then
    src=$fx/render/provenance-src/$n.puml
  elif grep -q '<?plantuml-src ' "$fixture" 2>/dev/null; then
    # -decodeurl wraps the source in one more @startuml/@enduml pair.
    local enc
    enc=$(grep -o '<?plantuml-src [^?]*' "$fixture" | head -1 | cut -d' ' -f2)
    "$jar" -decodeurl "$enc" 2>/dev/null | sed '1d;$d' > "$work/$key.puml"
    src=$work/$key.puml
  else
    printf 'nosource\tno raster/%s.puml, no provenance-src/%s.puml, no <?plantuml-src?> in %s\n' "$n" "$n" "$path" > "$work/$key.res"
    return
  fi
  if ! "$jar" -tsvg -pipe < "$src" > "$work/$key.svg" 2> "$work/$key.err" || ! grep -q '<svg' "$work/$key.svg"; then
    printf 'nodraw\tthe jar drew nothing from %s\n' "${src#"$fx"/}" > "$work/$key.res"
    return
  fi
  if cmp -s <(norm "$work/$key.svg") <(norm "$fixture"); then
    printf 'match\t%s\n' "${src#"$fx"/}" > "$work/$key.res"
  else
    printf 'differ\t%s\n' "${src#"$fx"/}" > "$work/$key.res"
  fi
}

rows=$work/rows
grep -v '^#' "$tsv" | grep -v '^$' | cut -f1,2 > "$rows"
[ -s "$rows" ] || fail "no rows in $tsv"

running=0
while IFS=$'\t' read -r path _; do
  measure "$path" &
  running=$((running + 1))
  if [ "$running" -ge "$jobs" ]; then wait -n; running=$((running - 1)); fi
done < "$rows"
wait

# verdict ROWS: prints one line per bad row, exits 1 if any. ROWS is
# `path<TAB>origin` lines.
verdict() {
  local bad=0 path origin res kind why key
  while IFS=$'\t' read -r path origin; do
    key=${path//\//__}
    IFS=$'\t' read -r kind why < "$work/$key.res"
    case "$origin:$kind" in
      oracle-1.2026.3:match | shard:differ) ;;
      oracle-1.2026.3:differ) echo "$path: origin says oracle-1.2026.3 but the 1.2026.3 jar draws it differently ($why)"; bad=1 ;;
      shard:match) echo "$path: origin says shard but the 1.2026.3 jar draws it byte for byte ($why)"; bad=1 ;;
      *:nosource | *:nodraw) echo "$path: $why"; bad=1 ;;
      *) echo "$path: origin $origin is not oracle-1.2026.3 or shard"; bad=1 ;;
    esac
  done < "$1"
  return $bad
}

count() { cut -f2 "$rows" | sort | uniq -c | tr '\n' ';'; }
echo "rows: $(wc -l < "$rows") ($(count))"
if ! verdict "$rows"; then fail "the origin column does not match what the 1.2026.3 jar draws"; fi
echo "every origin matches what the 1.2026.3 jar draws"

# Controls: the same verdict, one origin flipped each way, must be red.
flip() { # flip ROWS FROM TO: the first row with origin FROM, now TO
  awk -F'\t' -v OFS='\t' -v from="$2" -v to="$3" '!done && $2 == from { $2 = to; done = 1 } { print }' "$1"
}
flip "$rows" oracle-1.2026.3 shard > "$work/flip-oracle"
flip "$rows" shard oracle-1.2026.3 > "$work/flip-shard"
cmp -s "$rows" "$work/flip-oracle" && fail "control: no oracle-1.2026.3 row to flip"
cmp -s "$rows" "$work/flip-shard" && fail "control: no shard row to flip"
verdict "$work/flip-oracle" > /dev/null && fail "control: an oracle-1.2026.3 row relabelled shard passed"
verdict "$work/flip-shard" > /dev/null && fail "control: a shard row relabelled oracle-1.2026.3 passed"
echo "controls: a flipped origin in either direction is red"
