#!/usr/bin/env bash
# Runs `render-rules` against a frame whose overlay is KNOWN to overhang
# a reserved strip, in both directions (#572).
#
#   overlay-rule-selftest.sh <render-rules> <fixture.json> <fixture.png>
#
# ## Why this frame is a fixture and not a scenario
#
# The fixture is the render of the theme editor over the guidance offer
# strip in a 500x300 window. At that size the footer is at 280, the strip
# takes 28 px above it, and `content_h` is 252. The theme editor's bounds
# are a fixed `{40, 24, 300, 250}`, so it ends at 274 and covers 22 px of
# the strip. The frame is WRONG, and it stays wrong until #265 makes the
# theme editor fit. A corpus scenario would either be red until then or
# record the overflow as a golden, and a golden is a reference. So the
# frame lives here, labelled as the bug, and the scenario itself waits on
# #265. Its line and `.rules` are on that ticket.
#
# ## Why the rule needs a standing positive control
#
# Before #572 the "overlay fits" invariant compared against the footer's
# top edge rather than `content_h`. It passed this exact frame, 274 <=
# 280, and nothing in 506 scenarios could tell, because none of them
# puts an overlay over a strip in a window small enough to overhang it.
# A seam that stops firing looks exactly like green. So:
#
#   1. presence -- the fixture as rendered fails, with exactly one
#      failure, and it is the overlay rule naming 274 and 252. A fixture
#      that tripped some other rule would prove nothing about this one.
#   2. absence  -- the same manifest with `content_h` set to the footer's
#      280, the old ceiling, passes everything. Only the field moved, so
#      (1)'s failure is the field's doing.
#   3. required -- the manifest with no `content_h` fails to parse rather
#      than passing, because a checker that falls back to the footer when
#      the field is missing is the pre-#572 rule wearing a new name.
#
# ## When this goes red for no reason you can see
#
# Most likely the manifest schema gained a field `rules.cr` requires, and
# this fixture predates it: arm 1 then fails to parse rather than
# failing the rule. Regenerate the fixture. Add this line to a scratch
# copy of `scenarios.tsv` (it is also on #265):
#
#   theme-editor-over-guidance-offer<TAB>expand-all,down,down,down,down,settings,theme-editor<TAB>4<TAB>500x300
#
# give it the `.rules` from #265, run `just render <dir>`, and copy
# `<dir>/theme-editor-over-guidance-offer.{json,png}` over the fixture.
#
# ## The tree and body rectangles are not the PNG's
#
# The PNG was rendered when the tree ran under the CONTEXT column. The
# manifest's `tree` and `body` rectangles are where a 500x300 window
# draws them now, ending before the column (plan 285, TREEOVERFLOW),
# because `rules.cr` fails every frame whose tree or editor reaches it,
# and that would add two failures to both arms. No rule reads the tree's
# pixels here. One reads the body's: the "body pane has visible content"
# ink check, live because `body_text` is set. In this PNG it scores the
# theme editor's ink, as the old [400,0,1,252] scored CONTEXT's, so it
# passes either way and neither arm depends on it.
#
# The `divider` rectangle stays at 379, where the PNG draws it, because
# the pane-divider rule reads its ink there; at the divider's place
# now, x 199, the PNG has the theme editor.
set -uo pipefail

rules="${1:?usage: overlay-rule-selftest.sh <render-rules> <fixture.json> <fixture.png>}"
json="${2:?}"
png="${3:?}"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
magick "$png" "$work/frame.ppm" || { echo "FAIL: could not convert $png"; exit 1; }

# The theme editor covers two tree guidance marks, one whole and one in
# part, and part of the context column's vertical rule, by the same
# design as the corpus's theme-editor scenarios, so they are declared the
# way their `.rules` declare them. Without the lines `#coverings` adds
# failures to arm 1 and fails arm 2.
printf '%s\n' 'covered_by_design tree.guidance_mark panel.theme_editor 2' \
  'covered_by_design context.rule panel.theme_editor 1' >"$work/frame.rules"

failed=0
fail() { echo "FAIL: $*"; failed=1; }

# --- 1. presence --------------------------------------------------------
out="$("$rules" "$json" "$work/frame.ppm" "$work/frame.rules" 2>&1)"
status=$?
want="RULE FAIL: the panel.theme_editor overlay fits above the content area's floor (y 24, 250px tall, ends at 274, content is 252px, footer at 280)"
if [ "$status" -ne 1 ]; then
  fail "presence: render-rules exited $status, expected 1"
fi
if ! printf '%s\n' "$out" | grep -qF "$want"; then
  fail "presence: the overlay rule did not fire as expected"
fi
n_fail="$(printf '%s\n' "$out" | grep -c 'RULE FAIL:')"
if [ "$n_fail" -ne 1 ]; then
  fail "presence: $n_fail rule failure(s), expected exactly the overlay's"
fi
[ "$failed" -eq 0 ] && echo "ok   presence: the overhang fails the overlay rule, and only it"
[ "$failed" -eq 0 ] || printf '%s\n' "$out" | sed 's/^/    /'

# --- 2. absence ---------------------------------------------------------
# Counted before and after, because a substitution that matched nothing
# exits 0 too and would run arm 2 on the unchanged manifest.
before="$(grep -cE '"content_h":[[:space:]]*252,' "$json")"
sed -E 's/"content_h":[[:space:]]*252,/"content_h": 280,/' "$json" > "$work/footer.json"
after="$(grep -cE '"content_h":[[:space:]]*280,' "$work/footer.json")"
if [ "$before" -ne 1 ] || [ "$after" -ne 1 ]; then
  fail "absence: could not set content_h to 280 (found $before at 252, $after at 280)"
else
  out="$("$rules" "$work/footer.json" "$work/frame.ppm" "$work/frame.rules" 2>&1)"
  status=$?
  if [ "$status" -ne 0 ] || ! printf '%s\n' "$out" | grep -q 'rule(s) passed'; then
    fail "absence: at the footer's ceiling the frame should pass everything (exit $status)"
    printf '%s\n' "$out" | sed 's/^/    /'
  else
    echo "ok   absence: with content_h at the footer, 280, the same frame passes"
  fi
fi

# --- 3. required --------------------------------------------------------
sed -E '/"content_h":[[:space:]]*252,/d' "$json" > "$work/none.json"
if grep -q '"content_h"' "$work/none.json"; then
  fail "required: could not remove content_h from the fixture"
else
  out="$("$rules" "$work/none.json" "$work/frame.ppm" 2>&1)"
  status=$?
  if [ "$status" -eq 0 ] || printf '%s\n' "$out" | grep -q 'rule(s) passed'; then
    fail "required: a manifest with no content_h was accepted (exit $status)"
  elif ! printf '%s\n' "$out" | grep -q 'content_h'; then
    fail "required: render-rules failed, but not by naming content_h"
    printf '%s\n' "$out" | sed 's/^/    /'
  else
    echo "ok   required: a manifest with no content_h is refused, by name"
  fi
fi

exit "$failed"
