#!/usr/bin/env bash
# Runs `render-rules` against two real frames to pin the arms of the
# "exactly one row is selected" invariant (plan 285, BUG TREEJUMP, (d)).
#
#   selection-rule-selftest.sh <render-rules> <offscreen.json> <offscreen.png> <onscreen.json> <onscreen.png>
#
# ## What the invariant says
#
# A frame that draws the selected row highlights exactly one row. A tree the
# wheel has scrolled away from its selection draws the selected row nowhere,
# which is a legitimate state, and then NO row may be highlighted. Before
# this the rule said "exactly one" for every frame, so no scenario could
# show a scrolled-away tree at all, which is the state the nav tree's
# keep-my-place rule exists to preserve. The relaxed half must not become a
# hole, so each arm of the rule has a frame here that exercises it.
#
# ## The fixtures
#
# Both are real renders (the build box, 1280x800) of corpus scenarios:
#   selection-offscreen  keep-place-insert-above: row 11 is selected, rows
#                        31-65 are drawn, nothing is highlighted;
#   selection-onscreen   keep-place-delete-selected-onscreen: row 10 is
#                        selected and drawn, and highlighted.
# The arms that need a wrong frame change one field of the manifest
# (`selected`) and nothing else, counted before and after as the overlay
# selftest does, so each failure is the field's doing.
#
#   A pass-offscreen   the as-rendered scrolled-away frame passes everything.
#   B fail-drawn       `selected` moved to a row that IS drawn (31), with
#                      nothing highlighted: "exactly one row is selected
#                      (got 0)".
#   C fail-highlighted `selected` moved to a row that is NOT drawn (50), with
#                      a row highlighted: "no row is highlighted while the
#                      selection (row 50) is scrolled out of view (got 1)".
#   D fail-painted     the as-rendered scrolled-away frame with row 35's band
#                      PAINTED in the selection colour and no manifest flag
#                      changed: the flag is derived from the same index as
#                      `selected`, so only the ink can tell (burl-support's
#                      read of this rule): "row 35 is painted with the
#                      selection fill but the selection (row 11) is scrolled out of view".
#   E fail-second-band the as-rendered ON-SCREEN frame (row 10 selected and
#                      highlighted) with row 20's band painted in the selection
#                      colour too: the manifest still names one row, the ink has
#                      two, and the rule says so: "row 20 is painted with the
#                      selection fill but is not the selected row (row 10)".
#
# ## When this goes red for no reason you can see
#
# Most likely the manifest schema gained a field `rules.cr` requires and the
# fixtures predate it, so an arm fails to parse. Regenerate them: render the
# two scenarios named above (`just box-render --out DIR NAME...`, a scenario
# with no golden is copied back) and copy `<name>.{json,png}` over them.
set -uo pipefail

rules="${1:?usage: selection-rule-selftest.sh <render-rules> <offscreen.json> <offscreen.png> <onscreen.json> <onscreen.png>}"
off_json="${2:?}"
off_png="${3:?}"
on_json="${4:?}"
on_png="${5:?}"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
magick "$off_png" "$work/off.ppm" || { echo "FAIL: could not convert $off_png"; exit 1; }
magick "$on_png" "$work/on.ppm" || { echo "FAIL: could not convert $on_png"; exit 1; }

failed=0
fail() { echo "FAIL: $*"; failed=1; }

# The manifest's own `selected`, which is the only top-level one: a row's is
# `"selected": false`/`true`. Set it, counting before and after.
set_selected() { # json from to out
  local before after
  before="$(grep -cE "^  \"selected\":[[:space:]]*$2," "$1")"
  sed -E "s/^(  \"selected\":[[:space:]]*)$2,/\1$3,/" "$1" >"$4"
  after="$(grep -cE "^  \"selected\":[[:space:]]*$3," "$4")"
  if [ "$before" -ne 1 ] || [ "$after" -ne 1 ]; then
    fail "could not move selected from $2 to $3 (found $before before, $after after)"
    return 1
  fi
}

# --- A. a scrolled-away selection with nothing highlighted passes --------
out="$("$rules" "$off_json" "$work/off.ppm" 2>&1)"
status=$?
if [ "$status" -ne 0 ] || ! printf '%s\n' "$out" | grep -q 'rule(s) passed'; then
  fail "A: the scrolled-away frame should pass everything (exit $status)"
  printf '%s\n' "$out" | sed 's/^/    /'
else
  echo "ok   A: a selection scrolled out of view, nothing highlighted, passes"
fi

# --- B. a drawn selection that is not highlighted fails ------------------
# The offscreen frame's selected row is 11; 31 is its first drawn row.
if set_selected "$off_json" 11 31 "$work/b.json"; then
  out="$("$rules" "$work/b.json" "$work/off.ppm" 2>&1)"
  status=$?
  if [ "$status" -ne 1 ]; then
    fail "B: render-rules exited $status, expected 1"
  elif ! printf '%s\n' "$out" | grep -qF 'RULE FAIL: exactly one row is selected (got 0)'; then
    fail "B: the drawn-but-unhighlighted selection did not fail by name"
    printf '%s\n' "$out" | sed 's/^/    /'
  else
    echo "ok   B: a drawn selection with nothing highlighted fails, by name"
  fi
fi

# --- C. a highlight while the selection is off screen fails --------------
# The onscreen frame's selected row is 10, drawn and highlighted; 50 is not
# drawn (rows 0-34 are).
if set_selected "$on_json" 10 50 "$work/c.json"; then
  out="$("$rules" "$work/c.json" "$work/on.ppm" 2>&1)"
  status=$?
  want='RULE FAIL: no row is highlighted while the selection (row 50) is scrolled out of view (got 1)'
  if [ "$status" -ne 1 ]; then
    fail "C: render-rules exited $status, expected 1"
  elif ! printf '%s\n' "$out" | grep -qF "$want"; then
    fail "C: a highlight with the selection off screen did not fail by name"
    printf '%s\n' "$out" | sed 's/^/    /'
  else
    echo "ok   C: a highlighted row while the selection is off screen fails, by name"
  fi
fi

# --- D. a selection band painted on a drawn row while the selection is off
# screen fails ----------------------------------------------------------
# The manifest says no row is selected (arm A passes it); here the PIXELS of
# row 35's band, x 4-375, y 96-117 (row 31 is the first drawn, 22 px a row,
# the first band at y 8), are filled with the selection colour #66bfff.
magick "$off_png" -fill "#66bfff" -draw "rectangle 4,96 375,117" "$work/d.ppm" ||
  { fail "D: could not paint the band"; exit 1; }
out="$("$rules" "$off_json" "$work/d.ppm" 2>&1)"
status=$?
want='RULE FAIL: row 35 is painted with the selection fill but the selection (row 11) is scrolled out of view'
if [ "$status" -ne 1 ]; then
  fail "D: render-rules exited $status, expected 1"
elif ! printf '%s\n' "$out" | grep -qF "$want"; then
  fail "D: a selection band painted while the selection is off screen did not fail by name"
  printf '%s\n' "$out" | sed 's/^/    /'
else
  echo "ok   D: a selection band painted on a drawn row while the selection is off screen fails, by name"
fi

# --- E. a second band painted while the selection is on screen fails ------
# Row 10 is selected and highlighted in the onscreen frame (arm C starts from
# it); row 20's band, x 4-375, y 448-469, is filled with the selection colour.
magick "$on_png" -fill "#66bfff" -draw "rectangle 4,448 375,469" "$work/e.ppm" ||
  { fail "E: could not paint the band"; exit 1; }
out="$("$rules" "$on_json" "$work/e.ppm" 2>&1)"
status=$?
want='RULE FAIL: row 20 is painted with the selection fill but is not the selected row (row 10)'
if [ "$status" -ne 1 ]; then
  fail "E: render-rules exited $status, expected 1"
elif ! printf '%s\n' "$out" | grep -qF "$want"; then
  fail "E: a second selection-coloured band did not fail by name"
  printf '%s\n' "$out" | sed 's/^/    /'
else
  echo "ok   E: a second band painted in the selection fill, with the selection on screen, fails, by name"
fi

exit "$failed"
