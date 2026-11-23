#!/usr/bin/env bash
# realdisplay: case
# Key repeat, driven by real held keys (plan note 251, slice 2). Run it
# with `just realdisplay`.
#
# ## Why this needs a real display
#
# Key repeat is the one input behaviour `BURL_UI_SCRIPT` cannot reach at
# all: a script step is a single dispatch, and repeat is what a key held
# across frames does. When slice 2 moved the logic into
# `RaylibWidgets::KeyRepeat`, its spec covered the rule and nothing
# covered burl's wiring of it -- `#elapsed` as the clock and
# `Raylib.key_down?` as the "still down" answer. A wiring that passed
# the wrong clock, or asked about the wrong key, would pass every render
# scenario and every spec.
#
# ## What is asserted, and how it is read
#
# Positions are read from the DATABASE, not from pixels. After each
# gesture, F2 renames the selected note to a marker, and sqlite says
# which note carries it. The notes the walk crosses are 40 siblings made
# by the setup script, so a note's id says how far the selection went.
#
#   - The absence control: a second with no input at all moves nothing
#     (the marker lands on the note the setup left selected).
#   - The delay: a tap held for RD_HOLD (0.25 s, under the 0.35 s
#     threshold, which `rd_assert_hold_margin` checks) moves exactly one.
#   - The repeat: a 1.0 s hold moves many. The slice's AC names about
#     25 rows/s after 0.35 s, which at 60 fps is one repeat every third
#     frame, so the count is reported and the assertion is a floor: at
#     least 4 moves, so at least three repeats happened. A hold with no
#     repeat at all moves exactly one, the same as the tap.
#
# Backspace in the body is the second binding the AC names: a tap
# deletes one character, and a 1.0 s hold deletes at least four.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture

SIBLINGS=40
HOLD_LONG=1.0
MOVES_AT_LEAST=4

rd_hold() { # key, seconds
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" keydown --window "$RD_WIN" "$1"
  sleep "$2"
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" keyup --window "$RD_WIN" "$1"
  sleep 0.5
}

rd_type() {
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" type --window "$RD_WIN" "$1"
  sleep 0.3
}

# Rename the selected note to $1 and wait for the database to hold it.
mark() {
  rd_key F2
  rd_type "$1"
  rd_key Return
  rd_sql_until "select count(*) from notes where title = '$1';" 1 20 >/dev/null \
    || rd_die "marker $1 never reached the database -- the rename did not land, so no position below can be read"
}

# The position of a note in the setup's run of siblings, 1..SIBLINGS in
# order, or 0 for a note outside it -- which, since every walk here goes
# down from the note above the first sibling, can only be that note.
index_of() {
  local id; id="$(rd_sql "select id from notes where title = '$1';")"
  awk -v id="$id" '$1 == id { print NR; found = 1 } END { if (!found) print 0 }' "$RD_WORK/order"
}

# --- the tree ------------------------------------------------------------
script=""
for i in $(seq -w 1 "$SIBLINGS"); do
  script+="create-sibling,type:R$i,rename-commit,"
done
for _ in $(seq 1 "$SIBLINGS"); do script+="up,"; done
export BURL_UI_SCRIPT="${script%,}"

rd_start
rd_assert_hold_margin

rd_sql_until "select count(*) from notes where title glob 'R[0-9][0-9]';" "$SIBLINGS" 30 >/dev/null \
  || rd_die "the setup's $SIBLINGS siblings never reached the database"
rd_sql "select id from notes where title glob 'R[0-9][0-9]' order by title;" >"$RD_WORK/order"
rd_note "setup: $SIBLINGS siblings, ids $(head -1 "$RD_WORK/order")..$(tail -1 "$RD_WORK/order")"
echo

sleep 1
mark M0
rd_check_eq "no input for a second moves nothing" 0 "$(index_of M0)"

rd_key Down
mark M1
rd_check_eq "a ${RD_HOLD}s tap of Down moves exactly one row" 1 "$(index_of M1)"

rd_hold Down "$HOLD_LONG"
mark M2
moves=$(( $(index_of M2) - 1 ))
rd_note "a ${HOLD_LONG}s hold of Down moved $moves rows (about $(awk -v m="$moves" -v h="$HOLD_LONG" 'BEGIN{printf "%.0f", (m - 1) / (h - 0.35)}') rows/s after the delay)"
if [ "$moves" -ge "$MOVES_AT_LEAST" ]; then
  printf '  %-4s %-56s %s (want >= %s)\n' PASS "a ${HOLD_LONG}s hold of Down repeats" "$moves" "$MOVES_AT_LEAST"
else
  printf '  %-4s %-56s %s (want >= %s)\n' FAIL "a ${HOLD_LONG}s hold of Down repeats" "$moves" "$MOVES_AT_LEAST"
  RD_RC=1
fi

# --- the body --------------------------------------------------------------
# A second app, on a second display, for a clean EditBody setup.
kill "$RD_APP_PID" 2>/dev/null
kill "$RD_XVFB_PID" 2>/dev/null
rm -rf "${RD_WORK:?}"
echo
TEXT="abcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghij"
export BURL_UI_SCRIPT="edit-body,select-all,clipboard:$TEXT,paste"
rd_start

body_len() { rd_sql "select length(body) from notes where body glob 'abcdefghij*';"; }
rd_sql_until "select length(body) from notes where body glob 'abcdefghij*';" "${#TEXT}" 30 >/dev/null \
  || rd_die "the setup's ${#TEXT}-character body never reached the database"

rd_key BackSpace
rd_sql_until "select length(body) from notes where body glob 'abcdefghij*';" "$(( ${#TEXT} - 1 ))" 30 >/dev/null
rd_check_eq "a ${RD_HOLD}s tap of Backspace deletes one character" "$(( ${#TEXT} - 1 ))" "$(body_len)"

before="$(body_len)"
rd_hold BackSpace "$HOLD_LONG"
# The body reaches the database on the autosave, not on the keyup, so a
# fixed sleep reads the length from before the hold (it did: the first
# run of this case read 0 deleted after a 3 s sleep). Wait for the length
# to fall, then for it to stop falling, each with a deadline.
deadline=$(( SECONDS + 30 ))
while [ "$(body_len)" -ge "$before" ] && [ "$SECONDS" -lt "$deadline" ]; do sleep 0.5; done
after="$(body_len)"
while [ "$SECONDS" -lt "$deadline" ]; do
  sleep 2
  now="$(body_len)"
  [ "$now" = "$after" ] && break
  after="$now"
done
deleted=$(( before - after ))
if [ "$deleted" -ge "$MOVES_AT_LEAST" ]; then
  printf '  %-4s %-56s %s (want >= %s)\n' PASS "a ${HOLD_LONG}s hold of Backspace repeats" "$deleted" "$MOVES_AT_LEAST"
else
  printf '  %-4s %-56s %s (want >= %s)\n' FAIL "a ${HOLD_LONG}s hold of Backspace repeats" "$deleted" "$MOVES_AT_LEAST"
  RD_RC=1
fi

exit "$RD_RC"
