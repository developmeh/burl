#!/usr/bin/env bash
# Runs `render-rules` against a drag held over a SCROLLED tree, for the
# drag-target check's arm that reads a drop line one past the last drawn
# row (plan 285 backlog, burl-navbar; the arm in `rules.cr` that says
# "drawn under the last row").
#
#   drop-line-rule-selftest.sh <render-rules> <fixture.json> <fixture.png>
#
# ## The fixture
#
# `tree-autoscroll-edge`'s manifest and frame, rendered on the box on
# 2026-11-18: a carry held at y 775, in the last 4 px of the tree, has
# scrolled it 7 rows, so rows 7-41 are drawn (35). The drop is into the
# last drawn row (Note 39, row 41, band [4, 756, 372, 22]), so the line
# names row 42 at y 778, that band's bottom edge, and the parent names
# row 41 at y 756. Master's rule before this arm failed the frame as
# "drag target's line names row 42, which the frame did not draw (35
# row(s))" -- measured on the same render.
#
# ## Arms
#
#   1. as drawn  -- the frame passes every rule: the line one past the
#      last drawn row, on that row's band bottom, is read as the line
#      under the last row.
#   2. two past  -- the line naming row 43 fails as a row the frame did
#      not draw: the arm reaches one row past the last drawn, no further.
#   3. off edge  -- the line at y 777, one pixel above the band's bottom,
#      fails the arm itself, naming both numbers.
#   4. on a row  -- the line naming row 41 at y 778 fails the drawn-row
#      arm (that row's band STARTS at 756): a drawn row is never read as
#      "one past".
#   5. parent    -- the parent naming row 42 fails as not drawn: the
#      one-past arm is the line's alone, since a parent is always a row.
#   6. room left -- the tree region made taller (to 900), so another row
#      would fit under row 41: the same line fails, naming both edges. A
#      tree that stopped drawing early must not read as "the last row"
#      (burl-support's break pass).
#
# Each edit is counted before and after, because a substitution that
# matches nothing exits 0 and would run the arm on the unchanged
# manifest, which arm 1 shows passes.
#
# ## When this goes red for no reason you can see
#
# Most likely the manifest schema gained a field `rules.cr` requires:
# every arm then fails to parse rather than failing the rule. Regenerate
# the fixture with `just box-render --out DIR tree-autoscroll-edge` (with
# its golden moved aside, so the render fails and copies its manifest
# back) and copy the JSON and PNG over these.
set -uo pipefail

rules="${1:?usage: drop-line-rule-selftest.sh <render-rules> <fixture.json> <fixture.png>}"
json="${2:?}"
png="${3:?}"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
magick "$png" "$work/frame.ppm" || { echo "FAIL: could not convert $png"; exit 1; }

failed=0
fail() { echo "FAIL: $*"; failed=1; }

LINE='"line": {
      "row": 42,
      "y": 778,'
PARENT='"parent": {
      "row": 41,
      "y": 756'

# edit NAME FROM TO -- write $work/NAME.json with FROM replaced by TO,
# exactly once, or say so and return 1.
edit() {
  local name="$1" from="$2" to="$3"
  FROM="$from" TO="$to" perl -0pe '$n = s/\Q$ENV{FROM}\E/$ENV{TO}/g; END { exit($n == 1 ? 0 : 3) }' \
    "$json" > "$work/$name.json"
}

# expect_one NAME WANT -- exactly one rule failure, and it is WANT.
expect_one() {
  local name="$1" want="$2" out status n
  out="$("$rules" "$work/$name.json" "$work/frame.ppm" 2>&1)"
  status=$?
  n="$(printf '%s\n' "$out" | grep -c 'RULE FAIL:')"
  if [ "$status" -ne 1 ] || [ "$n" -ne 1 ] || ! printf '%s\n' "$out" | grep -qF "RULE FAIL: $want"; then
    fail "$name: expected exactly \"$want\" (exit $status, $n failure(s))"
    printf '%s\n' "$out" | grep 'RULE FAIL' | sed 's/^/    /'
    return
  fi
  echo "ok   $name: $want"
}

# --- 1. as drawn --------------------------------------------------------
out="$("$rules" "$json" "$work/frame.ppm" 2>&1)"
status=$?
if [ "$status" -ne 0 ] || printf '%s\n' "$out" | grep -q 'RULE FAIL'; then
  fail "as drawn: the frame should pass every rule (exit $status)"
  printf '%s\n' "$out" | grep 'RULE FAIL' | sed 's/^/    /'
else
  echo "ok   as drawn: the line one past the last drawn row passes"
fi

# --- 2. two past --------------------------------------------------------
if edit two-past "$LINE" "${LINE/\"row\": 42/\"row\": 43}"; then
  expect_one two-past "drag target's line names row 43, which the frame did not draw (35 row(s))"
else
  fail "two-past: could not set the line to row 43"
fi

# --- 3. off edge --------------------------------------------------------
if edit off-edge "$LINE" "${LINE/\"y\": 778/\"y\": 777}"; then
  expect_one off-edge "drag target's line is drawn under the last row (y 777, last row's band ends at 778)"
else
  fail "off-edge: could not set the line to y 777"
fi

# --- 4. on a row --------------------------------------------------------
if edit on-row "$LINE" "${LINE/\"row\": 42/\"row\": 41}"; then
  expect_one on-row "drag target's line is drawn on row 41 (y 778, that row's band starts at 756)"
else
  fail "on-row: could not set the line to row 41"
fi

# --- 5. parent ----------------------------------------------------------
if edit parent "$PARENT" "${PARENT/\"row\": 41/\"row\": 42}"; then
  expect_one parent "drag target's parent names row 42, which the frame did not draw (35 row(s))"
else
  fail "parent: could not set the parent to row 42"
fi

# --- 6. room left -------------------------------------------------------
TREE='"name": "tree",
      "bbox": [
        0,
        0,
        380,
        780'
if edit room-left "$TREE" "${TREE/780/900}"; then
  expect_one room-left "drag target's line names row 42, one past the last drawn row, though the tree had room for it (last row's band ends at 778, the tree at 900)"
else
  fail "room-left: could not set the tree region's height to 900"
fi

exit "$failed"
