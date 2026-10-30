#!/usr/bin/env bash
# Runs `render-rules` against a frame whose Decorate name tag is recorded
# before the file browser paints over it (plan 283 backlog, 2026-10-14).
#
#   covered-rule-selftest.sh <render-rules> <prefix-order.json> \
#     <shipped-order.json> <frame.png>
#
# ## The fixtures
#
# Both manifests are `decorate-frozen-file-browser`'s, rendered on
# 2026-10-30 and written through one JSON encoder, so the region ORDER is
# the only difference between them (`sort` of either file gives the
# other).
#
#   - `covered-tag-shipped-order.json` is the frame as master draws it:
#     the overlay after the browser, so `decorate.tag` comes after the
#     browser's `panel.file_browser.border` ring.
#   - `covered-tag-prefix-order.json` moves every `decorate*` region ahead
#     of that ring. That is the order the overlay recorded in before
#     lane-decorate9b drew it after `KitLayer::AboveFooter`: the tag went
#     under the browser, and every rule passed.
#
# In the pre-fix order two regions go under the browser: the tag, whole,
# and the `decorate` box, 96.8% of it. The box is a drawn region drawn
# around the browser, so it is partly covered, and with the whole overlay
# drawn under the panel that is true. Arms that are about the tag declare
# the box (`box_line`) to keep their failure count to the one they test.
#
# The browser paints over the bounding box of its ring, [400, 240, 480,
# 300], which is one pixel inside the `panel.file_browser` region on
# every side.
#
# The frame is the shipped one in every arm. `#coverings` reads only the
# regions list and `layout_regions`, and the other rules must pass on it,
# which arm 2 shows.
#
# ## Arms
#
#   1. presence  -- the pre-fix order fails, with exactly two failures:
#      `decorate.tag` entirely inside the browser's painted box, and
#      `decorate` partly inside it, with its fraction.
#   2. order     -- the shipped order passes everything. `body` and
#      `context` lie partly under the browser here and pass, because they
#      are layout regions; arm 10 shows that is why.
#   3. no ring   -- the pre-fix order with the browser's `.border` ring
#      renamed passes the covering rule: a panel that draws no ring is not
#      a covering panel (region-drawn-check rule 5's definition).
#   4. declared  -- the pre-fix order with both coverings declared passes.
#   5. stale     -- the shipped order with the tag's declaration fails,
#      naming it, because the frame covers nothing.
#   6. malformed -- a `covered_by_design` line with no count fails by
#      saying what the directive takes.
#   7. count     -- the tag declared with a count of 2 fails, saying the
#      frame covers 1: a declaration cannot absorb a second rectangle of
#      the same name going under the panel.
#   8. no panel  -- the pre-fix order with the browser's `panel.file_browser`
#      rectangle renamed fails, saying the ring is drawn with no panel
#      region, rather than skipping the panel.
#   9. straddle  -- the tag moved right to x=832, half over the browser's
#      right edge, fails with the fraction hidden (49.0%); declared, it
#      passes.
#  10. layout    -- the shipped order with `layout_regions` set to 0, so
#      every region reads as drawn, fails on `body`: arm 2 passes because
#      of the layout count, not because nothing overlaps.
#  11. no count of layout regions -- the shipped order without
#      `layout_regions` fails, saying so, rather than guessing.
#  12. slack     -- the tag moved up to end on the row between the
#      `panel.file_browser` region and its ring (y 239), which the panel
#      does not paint, passes: the browser paints its ring box, not its
#      region. One row lower (y 240), it reaches the ring and fails.
#
# ## When this goes red for no reason you can see
#
# Most likely the manifest schema gained a field `rules.cr` requires:
# arms 1 and 2 then fail to parse rather than failing the rule.
# Regenerate both from a fresh `just render <dir>` of
# `decorate-frozen-file-browser` (the commit that added this file has the
# reorder), and copy its PNG over `covered-tag.png`.
set -uo pipefail

rules="${1:?usage: covered-rule-selftest.sh <render-rules> <prefix-order.json> <shipped-order.json> <frame.png>}"
prefix="${2:?}"
shipped="${3:?}"
png="${4:?}"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
magick "$png" "$work/frame.ppm" || { echo "FAIL: could not convert $png"; exit 1; }

failed=0
fail() { echo "FAIL: $*"; failed=1; }

covering="RULE FAIL: region decorate.tag at [781, 241, 98, 16] is recorded before panel.file_browser paints and lies entirely inside it at [400, 240, 480, 300]"
box_covering="RULE FAIL: region decorate at [397, 237, 486, 306] is recorded before panel.file_browser paints and lies partly inside it at [400, 240, 480, 300] (96.8% hidden)"
declare_line="covered_by_design decorate.tag panel.file_browser 1"
box_line="covered_by_design decorate panel.file_browser 1"

# run <label> <manifest> [<rules text>]: output in $work/<label>.out,
# exit status in $status.
run() {
  local label="$1" manifest="$2"
  if [ "$#" -ge 3 ]; then
    printf '%s\n' "$3" >"$work/$label.rules"
    "$rules" "$manifest" "$work/frame.ppm" "$work/$label.rules" >"$work/$label.out" 2>&1
  else
    "$rules" "$manifest" "$work/frame.ppm" >"$work/$label.out" 2>&1
  fi
  status=$?
}
fails() { grep -c 'RULE FAIL:' "$work/$1.out"; }
show() { sed 's/^/    /' "$work/$1.out"; }

# edit <label> <source> <perl expression> <grep pattern> <want before> <want after>:
# writes $work/<label>.json, a copy of <source> with the substitution
# applied to the whole file at once (`perl -0`), after checking that <grep pattern> counted <want before> lines
# before and <want after> after. A substitution that matched nothing
# exits 0 too, and the arm would then run on the unchanged manifest.
edit() {
  local label="$1" src="$2" expr="$3" pat="$4" want_before="$5" want_after="$6" before after
  before="$(grep -c -- "$pat" "$src")"
  perl -0pe "$expr" "$src" >"$work/$label.json"
  after="$(grep -c -- "$pat" "$work/$label.json")"
  if [ "$before" -ne "$want_before" ] || [ "$after" -ne "$want_after" ]; then
    fail "$label: the edit did not land ($before line(s) matched before, $after after)"
    return 1
  fi
}

# --- 1. presence --------------------------------------------------------
run presence "$prefix"
if [ "$status" -ne 1 ] || [ "$(fails presence)" -ne 2 ] || ! grep -qF "$covering" "$work/presence.out"; then
  fail "presence: expected the decorate.tag covering failure and one other (exit $status)"; show presence
elif ! grep -qF "$box_covering" "$work/presence.out"; then
  fail "presence: the decorate box is not reported partly covered, with its fraction"; show presence
else
  echo "ok   presence: the tag and the box recorded before the browser fail, naming both regions"
fi

# --- 2. order -----------------------------------------------------------
run order "$shipped"
if [ "$status" -ne 0 ] || [ "$(fails order)" -ne 0 ]; then
  fail "order: the shipped order should pass everything (exit $status)"; show order
else
  echo "ok   order: the same regions in the shipped order pass"
fi

# --- 3. no ring ---------------------------------------------------------
if edit noring "$prefix" 's/"panel\.file_browser\.border"/"panel.file_browser.edge"/g' \
  '"panel.file_browser.border"' 4 0; then
  run noring "$work/noring.json"
  if grep -q 'is recorded before' "$work/noring.out"; then
    fail "no ring: a panel with no .border ring was treated as covering"; show noring
  else
    echo "ok   no ring: with the browser's ring renamed, nothing is reported as covered"
  fi
fi

# --- 4. declared --------------------------------------------------------
run declared "$prefix" "$declare_line
$box_line"
if [ "$status" -ne 0 ] || [ "$(fails declared)" -ne 0 ]; then
  fail "declared: declared coverings should pass (exit $status)"; show declared
else
  echo "ok   declared: the pre-fix order passes once both coverings are declared"
fi

# --- 5. stale -----------------------------------------------------------
run stale "$shipped" "$declare_line"
if [ "$status" -ne 1 ] || [ "$(fails stale)" -ne 1 ] ||
  ! grep -qF "$declare_line, but this frame draws 0 decorate.tag rectangle(s) under that panel" "$work/stale.out"; then
  fail "stale: a declaration the frame does not bear out should fail, naming it (exit $status)"; show stale
else
  echo "ok   stale: the declaration on a frame that covers nothing fails, by name"
fi

# --- 6. malformed -------------------------------------------------------
run malformed "$prefix" "covered_by_design decorate.tag panel.file_browser"
if [ "$status" -ne 1 ] || ! grep -qF 'covered_by_design takes <name> <panel> <count>' "$work/malformed.out"; then
  fail "malformed: a declaration with no count should fail by saying what it takes (exit $status)"; show malformed
else
  echo "ok   malformed: a declaration with no count fails, saying what the directive takes"
fi

# --- 7. count -----------------------------------------------------------
run count "$prefix" "covered_by_design decorate.tag panel.file_browser 2
$box_line"
if [ "$status" -ne 1 ] || [ "$(fails count)" -ne 1 ] ||
  ! grep -qF "panel.file_browser 2, but this frame draws 1 decorate.tag rectangle(s) under that panel ([781, 241, 98, 16])" "$work/count.out"; then
  fail "count: a declared count the frame does not match should fail, giving both (exit $status)"; show count
else
  echo "ok   count: a declaration of 2 on a frame that covers 1 fails, giving both"
fi

# --- 8. no panel --------------------------------------------------------
# Only the `panel.file_browser` rectangle itself, not its `.border` ring:
# the trailing quote stops the pattern at the name.
if edit nopanel "$prefix" 's/"panel\.file_browser"/"panel.file_browser_gone"/g' \
  '"panel.file_browser"' 5 0; then
  ring_after="$(grep -c '"panel.file_browser.border"' "$work/nopanel.json")"
  run nopanel "$work/nopanel.json"
  if [ "$ring_after" -ne 4 ]; then
    fail "no panel: the rename reached the ring ($ring_after ring rectangle(s) left)"
  elif [ "$status" -ne 1 ] ||
    ! grep -qF 'panel.file_browser.border is drawn with no panel.file_browser region' "$work/nopanel.out"; then
    fail "no panel: a ring with no panel region should fail, naming it (exit $status)"; show nopanel
  else
    echo "ok   no panel: a ring drawn with no panel region fails, naming the panel"
  fi
fi

# --- 9. straddle --------------------------------------------------------
# The fixture writes each number of a bbox on a line of its own, and
# the bbox ahead of the name.
if edit straddle "$prefix" \
  's/\b781,(\s+241,\s+98,\s+16\s+\],\s+"name" : "decorate\.tag")/832,$1/' \
  '^ *832,$' 0 1; then
  run straddle "$work/straddle.json" "$box_line"
  if [ "$status" -ne 1 ] || [ "$(fails straddle)" -ne 1 ] ||
    ! grep -qF "region decorate.tag at [832, 241, 98, 16] is recorded before panel.file_browser paints and lies partly inside it at [400, 240, 480, 300] (49.0% hidden)" "$work/straddle.out"; then
    fail "straddle: a tag half over the browser's edge should fail, with the fraction (exit $status)"; show straddle
  else
    run straddle_declared "$work/straddle.json" "$declare_line
$box_line"
    if [ "$status" -ne 0 ] || [ "$(fails straddle_declared)" -ne 0 ]; then
      fail "straddle: the declared straddle should pass (exit $status)"; show straddle_declared
    else
      echo "ok   straddle: a tag half over the browser's edge fails with 49.0% hidden, and passes declared"
    fi
  fi
fi

# --- 10. layout ---------------------------------------------------------
if edit layout "$shipped" 's/"layout_regions" : 13,/"layout_regions" : 0,/' \
  '"layout_regions" : 0,' 0 1; then
  run layout "$work/layout.json"
  if [ "$status" -ne 1 ] || ! grep -qF 'RULE FAIL: region body at [400, 0, 640, 780] is recorded before panel.file_browser paints and lies partly inside it' "$work/layout.out"; then
    fail "layout: with no layout regions counted, body should be reported partly covered (exit $status)"; show layout
  else
    echo "ok   layout: counting no layout regions reports body, so arm 2 rests on the count"
  fi
fi

# --- 11. no count of layout regions -------------------------------------
if edit nolayout "$shipped" 's/^ *"layout_regions" : 13,\n//m' '"layout_regions"' 1 0; then
  run nolayout "$work/nolayout.json"
  if [ "$status" -ne 1 ] || [ "$(fails nolayout)" -ne 1 ] ||
    ! grep -qF 'this manifest has no layout_regions, so a region partly under panel.file_browser cannot be told from a pane box' "$work/nolayout.out"; then
    fail "no layout count: a manifest without layout_regions should fail, saying so (exit $status)"; show nolayout
  else
    echo "ok   no layout count: a manifest without layout_regions fails rather than guessing"
  fi
fi

# --- 12. slack ---------------------------------------------------------
if edit slack "$prefix" \
  's/\b241,(\s+98,\s+16\s+\],\s+"name" : "decorate\.tag")/224,$1/' \
  '^ *224,$' 0 1; then
  run slack "$work/slack.json" "$box_line"
  if [ "$status" -ne 0 ] || [ "$(fails slack)" -ne 0 ]; then
    fail "slack: a tag on the row the browser does not paint should pass (exit $status)"; show slack
  elif edit slack_in "$prefix" \
    's/\b241,(\s+98,\s+16\s+\],\s+"name" : "decorate\.tag")/225,$1/' \
    '^ *225,$' 0 1; then
    run slack_in "$work/slack_in.json" "$box_line"
    if [ "$status" -ne 1 ] || ! grep -qF 'region decorate.tag at [781, 225, 98, 16] is recorded before panel.file_browser paints and lies partly inside it' "$work/slack_in.out"; then
      fail "slack: a tag reaching the ring's first row should be reported (exit $status)"; show slack_in
    else
      echo "ok   slack: a tag ending on the panel region's unpainted row passes, one row lower it fails"
    fi
  fi
fi

exit "$failed"
