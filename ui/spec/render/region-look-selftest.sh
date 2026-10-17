#!/usr/bin/env bash
# The `region_look` rule against frames built here, so its verdicts do
# not depend on a golden (plan 285 backlog, burl-fb on lane-disabledlook).
#
# The rule compares a rectangle's fill and ink with a reference's, and
# "ink" is the pixel furthest from the fill. A rectangle with no ink at
# all has an ink equal to its fill, so before this selftest a blank
# reference and a blank rectangle agreed with each other, and the rule
# passed on two empty boxes. Each case below draws its rectangles into
# one frame and asserts which `region_look` lines fail:
#
#   blank-ref     a blank reference, an inked rectangle      fails
#   blank-name    an inked reference, a blank rectangle      fails
#   both-blank    two blank boxes, which used to pass        fails
#   same          two boxes with the same fill and ink       passes
#   other-ink     the same fill, a different ink             fails
#
# The manifest's other fields come from the overlay fixture, because
# render-rules requires them; the frame is synthetic, so its built-in
# invariants fail and are ignored here. Only `region_look` lines count.
#
#   bash region-look-selftest.sh <render-rules> <manifest.json>
set -uo pipefail

rules="${1:?usage: $0 <render-rules> <manifest.json>}"
base="${2:?usage: $0 <render-rules> <manifest.json>}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
rc=0

# A 500x300 frame of 245 grey. Each box is 40x20 of fill 200 at a fixed
# x; an inked box carries a 10x6 block of its ink in the middle.
#   box 1 at x 20   blank
#   box 2 at x 80   blank
#   box 3 at x 140  ink 130
#   box 4 at x 200  ink 130
#   box 5 at x 260  ink 104
LC_ALL=C awk 'BEGIN {
  w = 500; h = 300
  printf "P6\n%d %d\n255\n", w, h
  split("20 80 140 200 260", bx, " ")
  split("0 0 130 130 104", ink, " ")
  for (y = 0; y < h; y++) for (x = 0; x < w; x++) {
    v = 245
    for (i = 1; i <= 5; i++) if (x >= bx[i] && x < bx[i] + 40 && y >= 40 && y < 60) {
      v = 200
      if (ink[i] && x >= bx[i] + 15 && x < bx[i] + 25 && y >= 47 && y < 53) v = ink[i]
    }
    printf "%c%c%c", v, v, v
  }
}' >"$work/frame.ppm"

region() { printf '{"name": "%s", "bbox": [%d, 40, 40, 20]},' "$1" "$2"; }
sed "s/\"regions\": \[/\"regions\": [$(region look.b1 20)$(region look.b2 80)$(region look.b3 140)$(region look.b4 200)$(region look.b5 260)/" \
  "$base" >"$work/manifest.json"
[ "$(grep -c '"look.b5"' "$work/manifest.json")" = 1 ] \
  || { echo "FAIL: could not add the boxes to the manifest"; exit 1; }

case_() { # name, rules line, pass|fail, [a failure message that must appear]
  printf '%s\n' "$2" >"$work/$1.rules"
  "$rules" "$work/manifest.json" "$work/frame.ppm" "$work/$1.rules" >"$work/$1.out" 2>&1
  local failed got named=yes
  failed="$(grep -c 'RULE FAIL: region_look' "$work/$1.out")"
  [ "$failed" -eq 0 ] && got=pass || got=fail
  if [ -n "${4:-}" ] && [ "$(grep -cF "RULE FAIL: $4" "$work/$1.out")" -ne 1 ]; then
    named=no
  fi
  if [ "$got" = "$3" ] && [ "$named" = yes ]; then
    echo "  PASS $1: $2 -> $got${4:+, by \"$4\"}"
  else
    echo "  FAIL $1: $2 -> $got, expected $3${4:+ by \"$4\"}"
    grep 'region_look' "$work/$1.out" | sed 's/^/      /'
    rc=1
  fi
}

# The two blank arms each name the one check that has to catch them.
# A blank box under the other name also fails the fill-and-ink compare,
# so a verdict alone would still read `fail` with either check deleted.
case_ blank-ref  "region_look look.b3 look.b1" fail \
  "region_look look.b1 at [20, 40, 40, 20]: no ink on its fill rgb(200,200,200)"
case_ blank-name "region_look look.b2 look.b3" fail \
  "region_look look.b2 at [80, 40, 40, 20]: no ink on its fill rgb(200,200,200)"
case_ both-blank "region_look look.b2 look.b1" fail
case_ same       "region_look look.b4 look.b3" pass
case_ other-ink  "region_look look.b5 look.b3" fail

[ "$rc" -eq 0 ] && echo "region-look-selftest: ok" || echo "region-look-selftest: FAILED"
exit "$rc"
