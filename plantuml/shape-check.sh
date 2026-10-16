#!/usr/bin/env bash
# Plan 318 slice C: the PDF and PNG shape a run Java shapes from the Noto
# faces' own tables (`src/plantuml/pdf/shape.cr`, formal-spec 10). This
# holds the two inputs that shaping copies from the oracle's JVM to it:
#
# - the script table, regenerated from that JVM's source
#   (openjdk-21.0.12+8, `tools/script_runs.cr`), must equal the
#   committed `src/plantuml/pdf/script_runs.cr`;
# - HarfBuzz itself: every line of `spec/fixtures/shape/` is shaped by
#   `PDF::Shape.harfbuzz` and by the `hb-shape` of the HarfBuzz that JVM
#   links (13.2.1), with `-kern,-liga` in the default language as Java
#   asks for, and every glyph id and position must agree (T7).
#
# Its control: the same lines through `hb-shape` with `mark` turned off
# must DIFFER from the shard, or the comparison is blind. (`kern` left on
# is not a control: the common-script lines have no kerning pairs.)
#
#     shape-check.sh HB_SHAPE NOTO_DIR JDK_SRC WORK_DIR
set -euo pipefail
hb=$1 noto=$2 jdk=$3 work=$4
mkdir -p "$work"
crystal run tools/script_runs.cr -- "$jdk" > "$work/script_runs.cr"
diff -u src/plantuml/pdf/script_runs.cr "$work/script_runs.cr"
echo "script table: equal to openjdk-21.0.12+8's"
crystal build tools/shape_diff.cr -o "$work/shape_diff"
fail=0
total=0
for lines in spec/fixtures/shape/*.txt; do
  name=$(basename "$lines" .txt)
  script=${name%-*} face=${name#*-}
  font=$noto/NotoSans.ttf
  [ "$face" = italic ] && font=$noto/NotoSans-Italic.ttf
  flag=--script=$script
  [ "$script" = zyyy ] && flag=--script=Zyyy
  "$work/shape_diff" text < "$lines" > "$work/$name.utf8"
  "$work/shape_diff" shard "$face" "$script" < "$lines" > "$work/$name.shard"
  "$hb" --features=-kern,-liga --language=dflt "$flag" --font-size=1000 --no-glyph-names \
    --text-file="$work/$name.utf8" "$font" | "$work/shape_diff" hb > "$work/$name.hb"
  "$hb" --features=-kern,-liga,-mark --language=dflt "$flag" --font-size=1000 --no-glyph-names \
    --text-file="$work/$name.utf8" "$font" | "$work/shape_diff" hb > "$work/$name.nomark"
  n=$(wc -l < "$lines")
  bad=$(paste -d'\t' "$work/$name.shard" "$work/$name.hb" | awk -F'\t' '$1 != $2' | wc -l)
  nomark=$(paste -d'\t' "$work/$name.shard" "$work/$name.nomark" | awk -F'\t' '$1 != $2' | wc -l)
  echo "$name: $n lines, $bad differ from hb-shape; control (mark off): $nomark differ"
  if [ "$bad" -ne 0 ]; then
    paste -d'\t' "$lines" "$work/$name.shard" "$work/$name.hb" | awk -F'\t' '$2 != $3' | head -5
    fail=1
  fi
  [ "$nomark" -gt 0 ] || { echo "$name: BLIND -- mark off changes nothing"; fail=1; }
  total=$((total + n))
done
echo "shape: $total lines, $([ $fail = 0 ] && echo 'all equal to hb-shape' || echo FAILED)"
exit $fail
