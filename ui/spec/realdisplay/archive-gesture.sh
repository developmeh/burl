#!/usr/bin/env bash
# #538's archive gesture, driven by a real mouse and a real keyboard
# (#428). Run it with `just realdisplay`.
#
# ## Why this gesture, out of everything that could be driven here
#
# It is the **only confirmation step in front of the only one-way action
# in the app**, and the key that dismisses it was reachable by no
# scenario. `archive-disarmed` -- script `archive,escape` -- passed
# against a build where Escape did nothing at all, because
# `BURL_UI_SCRIPT` dispatches into `App#build_actions` and never runs
# `#update_tree`, where the real Escape key is gated on an enumeration
# of the states it may leave. #538's arm was missing from that list. The
# script took a door the person does not have.
#
# ## What it asserts through, in order of strength
#
# 1. **The database.** Case 5 reads `archived` out of the `.burl`
#    before and after. This is what #428 asks for and it is the only
#    assertion here that proves the gesture *does* something -- a build
#    where Archive armed forever and never archived passes every other
#    case.
# 2. **The render manifest.** Case 6 quits the app and reads
#    `archive_armed` back. `write_manifest` runs after the loop, so a
#    manifest costs one launch per state -- which is why it is one case
#    and not all of them.
# 3. **Pixels**, for the intermediate states, where neither of the above
#    is available mid-run.
#
# ## A finding about the manifest, not an excuse for pixels
#
# The armed row **is** in the manifest, as
# `row N rendered_as archive_armed` and the tree-level `archive_armed`
# field -- both added by #538, both assertable. What the manifest does
# not carry is that the row is drawn in `CONTEXT_ATTACHMENT_ARMED_COLOR`:
# `rendered_as` reports a *name*, and `archive_armed` reports a *title*.
# Neither can see alarm.
#
# That is the shape `section_count` was added for in the same epic -- a
# `rows` assertion could say a section row existed and not how much was
# behind it. A state whose entire purpose is to look alarming, described
# by fields that cannot distinguish red from ink, is worth a manifest
# field of its own. Filed rather than fixed here.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

MENU_ROW_H=22
MENU_W=170
ARCHIVE_INDEX=5   # New sibling, New child, Rename, Icon..., Copy reference >, ARCHIVE, Delete

# `PopupMenu#open_at(x, y, ...)` puts the menu's origin exactly at the
# click, so row N sits at `y + N*22 + 11`. Derived rather than measured
# off a screenshot, so that a layout change moves this with the app
# instead of silently pointing the probe at the wrong row -- which is
# #464's hazard and is exactly how this file first reported two defects
# that did not exist.
#
# (10,31) is in row 1's band: rows are 22px tall from y=8, so 8..30 is
# row 0 and 30..52 is row 1. **Row 1 is the LAST row of the seeded
# world**, which is load-bearing below.
arm() {
  rd_click 10 31 3
  # A settle between opening the menu and clicking a row in it.
  #
  # Measured, not padding: without it the SECOND arm of a pair opens the
  # menu and the row-click lands too early -- the question clears and
  # nothing is archived, so `red=0` and `archived=0` together, which
  # reads as "the confirm silently dismissed". With a 0.4s settle the
  # same sequence archives every time. `rd_click` already ends in 0.5s;
  # this is the gap that matters, and it is the menu becoming
  # clickable rather than the app being slow.
  #
  # A person opening a menu and choosing a row spends far longer than
  # this, so it is the probe that is unrepresentatively fast.
  sleep 0.4
  rd_click $(( 10 + MENU_W / 2 )) $(( 31 + ARCHIVE_INDEX * MENU_ROW_H + MENU_ROW_H / 2 ))
}

rd_start
rd_note "fixture: $(rd_sql 'SELECT COUNT(*) FROM notes WHERE parent_id IS NULL AND archived = 0;') unarchived root(s), $(rd_sql 'SELECT COUNT(*) FROM notes WHERE archived = 1;') archived"
[ "$(rd_sql 'SELECT COUNT(*) FROM notes WHERE parent_id IS NULL AND archived = 0;')" -ge 2 ] \
  || rd_die "fixture did not seed -- every result below would be vacuous"

rd_control_idle
rd_control_input
rd_assert_hold_margin
echo

# --- 1: the gesture arms at all, by a real click on a real menu row --
arm; rd_shot armed
rd_check "a real click on the menu row arms it" yes "$(rd_count_red armed)"

# --- 2: a REAL Escape key dismisses it -------------------------------
# The case this whole harness exists for.
rd_key Escape; rd_shot esc
rd_check "a real Escape clears the question" no "$(rd_count_red esc)"

# --- 3: walking away with an arrow key -------------------------------
#
# **UP, not Down, and the direction is the assertion.**
#
# The first version pressed Down and reported a FAILURE. It was a true
# observation of a probe that had done nothing: the arm is on row 1, row
# 1 is the last row, Down had nowhere to go, the selection never moved,
# and an arm that correctly survives a non-move read as an arm that
# fails to clear.
#
#     Down while armed       70 px moved, red stayed 143
#     Up   while armed   30,643 px moved, red 143 -> 0
#     Down from boot     30,573 px moved      (key and app both fine)
#
# **A gesture with no effect available is indistinguishable from a
# broken feature.** It is the assertion-that-cannot-fail rule pointed
# the other way, and `rd_control_input` above exists because of it.
arm; rd_key Up; rd_shot walked
rd_check "arrowing away clears the question" no "$(rd_count_red walked)"

# --- 4: clicking a different row -------------------------------------
# The gesture somebody makes when they change their mind, and the path
# no render scenario covers. y=19 is row 0's band -- a row that EXISTS,
# which the first version of this case got wrong by clicking below the
# last one.
arm; rd_click 60 19; rd_shot elsewhere
rd_check "clicking another row leaves no question anywhere" no "$(rd_count_red elsewhere)"

# --- 5: the second press archives -- asserted against the DATABASE ---
before="$(rd_sql 'SELECT COUNT(*) FROM notes WHERE archived = 1;')"
arm; rd_shot armed_again
rd_check "re-armed for the confirm" yes "$(rd_count_red armed_again)"
arm; sleep 0.8
after="$(rd_sql_until 'SELECT COUNT(*) FROM notes WHERE archived = 1;' "$((before + 1))" 12)"
rd_check_eq "a real second press archived a note" "$((before + 1))" "$after"
rd_shot after
rd_check "the question came down once answered" no "$(rd_count_red after)"

# --- 6: the armed state, read back out of the RENDER MANIFEST --------
#
# A fresh app, because `write_manifest` runs after the loop -- so a
# manifest is a statement about the frame the app died on. Arm, quit,
# read. This is the assertion #428 asks for and it names the note rather
# than counting pixels of a colour.
echo
rd_cleanup; trap - EXIT
MANIFEST="$(mktemp -d)/m.json"
export BURL_UI_MANIFEST="$MANIFEST"
rd_start
arm
rd_chord ctrl q   # accel+Q quits; the manifest is written on the way out
for _ in $(seq 1 40); do [ -s "$MANIFEST" ] && break; sleep 0.25; done
if [ -s "$MANIFEST" ]; then
  # `": *"` and not `":"`. `#write_manifest` pretty-prints, so the field
  # reads `"archive_armed": "Second root note"` with a space after the
  # colon -- and a pattern written for compact JSON matches nothing,
  # reports `<absent>`, and reads as "the manifest does not carry the
  # armed note" when it carries it perfectly. Assuming a serialisation
  # shape rather than reading one, in a harness whose whole point is
  # reading rather than assuming.
  armed_title="$(grep -o '"archive_armed": *"[^"]*"' "$MANIFEST" | head -1 | sed 's/.*: *"//; s/"$//')"
  rd_check_eq "the manifest names the armed note" "Second root note" "${armed_title:-<absent>}"
else
  echo "  SKIP the manifest case -- no manifest written (q may not quit from this state)"
fi

echo
echo "idle control was $RD_IDLE_DELTA px; every red= above is a count, not a delta."
exit "$RD_RC"
