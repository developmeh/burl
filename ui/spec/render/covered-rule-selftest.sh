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
# The frame is the shipped one in every arm. `#coverings` reads only the
# regions list, and the other rules must pass on it, which arm 2 shows.
#
# ## Arms
#
#   1. presence  -- the pre-fix order fails, with exactly one failure, and
#      it names `decorate.tag` and `panel.file_browser`.
#   2. order     -- the shipped order passes everything.
#   3. no ring   -- the pre-fix order with the browser's `.border` ring
#      renamed passes the covering rule: a panel that draws no ring is not
#      a covering panel (region-drawn-check rule 5's definition).
#   4. declared  -- the pre-fix order with `covered_by_design decorate.tag
#      panel.file_browser 1` passes.
#   5. stale     -- the shipped order with that line fails, naming it,
#      because the frame covers nothing.
#   6. malformed -- a `covered_by_design` line with no count fails by
#      saying what the directive takes.
#   7. count     -- the pre-fix order declared with a count of 2 fails,
#      saying the frame covers 1: a declaration cannot absorb a second
#      rectangle of the same name going under the panel.
#   8. no panel  -- the pre-fix order with the browser's `panel.file_browser`
#      rectangle renamed fails, saying the ring is drawn with no panel
#      region, rather than skipping the panel.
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

covering="RULE FAIL: region decorate.tag at [781, 241, 98, 16] is recorded before panel.file_browser paints"
declare_line="covered_by_design decorate.tag panel.file_browser 1"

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

# --- 1. presence --------------------------------------------------------
run presence "$prefix"
if [ "$status" -ne 1 ] || [ "$(fails presence)" -ne 1 ] || ! grep -qF "$covering" "$work/presence.out"; then
  fail "presence: expected exactly the decorate.tag covering failure (exit $status)"; show presence
elif ! grep -qF 'entirely inside it at [399, 239, 482, 302]' "$work/presence.out"; then
  fail "presence: the failure does not name panel.file_browser's rectangle"; show presence
else
  echo "ok   presence: the tag recorded before the browser fails, naming both regions"
fi

# --- 2. order -----------------------------------------------------------
run order "$shipped"
if [ "$status" -ne 0 ] || [ "$(fails order)" -ne 0 ]; then
  fail "order: the shipped order should pass everything (exit $status)"; show order
else
  echo "ok   order: the same regions in the shipped order pass"
fi

# --- 3. no ring ---------------------------------------------------------
# Counted before and after, because a substitution that matched nothing
# exits 0 too and would run this arm on the unchanged manifest.
before="$(grep -c '"panel.file_browser.border"' "$prefix")"
sed 's/"panel\.file_browser\.border"/"panel.file_browser.edge"/' "$prefix" >"$work/noring.json"
after="$(grep -c '"panel.file_browser.border"' "$work/noring.json")"
if [ "$before" -ne 4 ] || [ "$after" -ne 0 ]; then
  fail "no ring: could not rename the ring ($before rectangle(s) before, $after after)"
else
  run noring "$work/noring.json"
  if grep -q 'is recorded before' "$work/noring.out"; then
    fail "no ring: a panel with no .border ring was treated as covering"; show noring
  else
    echo "ok   no ring: with the browser's ring renamed, nothing is reported as covered"
  fi
fi

# --- 4. declared --------------------------------------------------------
run declared "$prefix" "$declare_line"
if [ "$status" -ne 0 ] || [ "$(fails declared)" -ne 0 ]; then
  fail "declared: a declared covering should pass (exit $status)"; show declared
else
  echo "ok   declared: the pre-fix order passes once the covering is declared"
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
run count "$prefix" "covered_by_design decorate.tag panel.file_browser 2"
if [ "$status" -ne 1 ] || [ "$(fails count)" -ne 1 ] ||
  ! grep -qF "panel.file_browser 2, but this frame draws 1 decorate.tag rectangle(s) under that panel ([781, 241, 98, 16])" "$work/count.out"; then
  fail "count: a declared count the frame does not match should fail, giving both (exit $status)"; show count
else
  echo "ok   count: a declaration of 2 on a frame that covers 1 fails, giving both"
fi

# --- 8. no panel --------------------------------------------------------
# Only the `panel.file_browser` rectangle itself, not its `.border` ring:
# the trailing quote stops the pattern at the name.
before="$(grep -c '"panel.file_browser"' "$prefix")"
sed 's/"panel\.file_browser"/"panel.file_browser_gone"/' "$prefix" >"$work/nopanel.json"
after="$(grep -c '"panel.file_browser"' "$work/nopanel.json")"
ring_after="$(grep -c '"panel.file_browser.border"' "$work/nopanel.json")"
if [ "$before" -lt 1 ] || [ "$after" -ne 0 ] || [ "$ring_after" -ne 4 ]; then
  fail "no panel: could not rename the panel rectangle alone ($before before, $after after, $ring_after ring)"
else
  run nopanel "$work/nopanel.json"
  if [ "$status" -ne 1 ] ||
    ! grep -qF 'panel.file_browser.border is drawn with no panel.file_browser region' "$work/nopanel.out"; then
    fail "no panel: a ring with no panel region should fail, naming it (exit $status)"; show nopanel
  else
    echo "ok   no panel: a ring drawn with no panel region fails, naming the panel"
  fi
fi

exit "$failed"
