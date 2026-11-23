#!/usr/bin/env bash
# realdisplay: case
# Plan 280, ORPHANFORKS (REVIEW 1589): "Held forks..." with a real pointer
# and real keys. Run it with `just realdisplay`.
#
# The render scenarios reach the panel by named actions (`held-forks`,
# `held-forks-ask`, `held-forks-forget`) and never touch raylib's keyboard
# or mouse, so they cannot show that the File menu's row opens it, that a
# click on a raygui Forget button asks, that Escape closes the question
# before the panel, or that the question's own Forget button writes. This
# case drives all of those and reads home's records with sqlite3.
#
# It needs a fork a serve made, and nothing short of a phone makes one, so
# it makes a person's fork through the real "Fork..." dialog (the doors
# `fork-gesture.sh` proves) and then sets its pin's reason to the one a
# serve writes, which is the only thing the panel's list tells them apart
# by. The panel reads the records each time it opens, so the outside write
# is seen.
#
# ## What it asserts
#
# 0. Controls: no input moves nothing; a known key does. Nothing is held
#    before the fork exists (the panel would be empty).
# 1. Menu F10, eleven Downs (the first selects the first row), Enter: the panel is up (the screen differs from
#    the one before), and opening wrote nothing: one fork still recorded.
# 2. A real click on the card's Forget: the question is up over the list,
#    and still nothing is forgotten.
# 3. Escape: the question closes and the panel stays (the screen is not
#    the tree again, and differs from the question's). Still one fork.
# 4. Escape: the panel closes (the screen matches the tree again).
# 5. Reopen, click Forget, click the question's Forget: home records no
#    fork, and the panel now says nothing is held.
# 6. The app is alive.
#
# Coordinates at 800x450, from the panel's own geometry in
# `app_held_forks.cr`: the panel is 440x370 at (180,30); its card starts at
# y 134 and its Forget button is x 528-604, y 158-186; the question is
# 380x170 at (210,240) with Cancel at x 370-470 and Forget at x 478-582,
# y 366-394.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture
export BURL_UI_SCRIPT=expand-all,down,down,down

rd_start
rd_assert_hold_margin
rd_control_idle
rd_control_input
sleep 1

forks() { rd_sql "SELECT count(*) FROM published_copies WHERE is_copy = 0"; }
served() { rd_sql "SELECT count(*) FROM merkle_roots WHERE reason = 'served fork'"; }
px() { local d; d=$(rd_diff "$1" "$2"); printf '%.0f' "${d%% *}"; }

# The fork, through the real doors (fork-gesture.sh's coordinates).
rd_click 60 75 3
rd_click 120 196
rd_click 136 139
rd_click 260 377
for _ in $(seq 1 20); do [ "$(forks)" = 1 ] && break; sleep 0.25; done
rd_check_eq "a fork is recorded to hold" 1 "$(forks)"
rd_check_eq "no pin is a served fork yet (the absence control)" 0 "$(served)"
rd_sql_write "UPDATE merkle_roots SET reason = 'served fork' WHERE name LIKE 'fork:%'"
rd_check_eq "the pin now reads as a fork a serve made" 1 "$(served)"
sleep 1

rd_shot h0-tree
rd_shot h0-tree-again
rd_check "no input: the screen did not move on its own" no "$(px h0-tree h0-tree-again)"

# 1. File menu, then its row.
rd_key F10
rd_shot h1-menu
for _ in $(seq 1 11); do rd_key Down; done
rd_shot h1-menu-row
rd_key Return
sleep 0.5
rd_shot h1-panel
rd_check "F10 opened the menu" yes "$(px h0-tree h1-menu)"
rd_check "Held forks... opened the panel over the menu" yes "$(px h1-menu-row h1-panel)"
rd_check_eq "opening the panel forgot nothing" 1 "$(forks)"

# 2. A real click on Forget asks.
rd_click 566 172
rd_shot h2-question
rd_check "the click drew the question over the list" yes "$(px h1-panel h2-question)"
rd_check_eq "asking forgot nothing" 1 "$(forks)"

# 3. Escape closes the question, not the panel.
rd_key Escape
rd_shot h3-after-escape
rd_check "Escape closed the question" yes "$(px h2-question h3-after-escape)"
rd_check "the panel is still up (not the tree)" yes "$(px h0-tree h3-after-escape)"
rd_check_eq "closing the question forgot nothing" 1 "$(forks)"

# 4. Escape again closes the panel.
rd_key Escape
rd_shot h4-closed
# The footer still names the fork just made, so "the tree again" is a
# small difference, not none: far below the panel's own 40000 or so.
small=no; [ "$(px h0-tree h4-closed)" -lt 5000 ] && small=yes
rd_check_eq "the second Escape closed the panel (the tree again, within the footer)" yes "$small"
rd_check_eq "closing the panel forgot nothing" 1 "$(forks)"

# 5. Reopen, ask, confirm.
rd_key F10
rd_shot h5-menu
for _ in $(seq 1 11); do rd_key Down; done
rd_shot h5-menu-row
rd_key Return
sleep 0.5
rd_shot h5-reopened
rd_check "the panel reopened" yes "$(px h4-closed h5-reopened)"
rd_click 566 172
rd_shot h5-question
rd_click 530 380
rd_shot h5-forgotten
rd_sql_until "SELECT count(*) FROM published_copies WHERE is_copy = 0" 0 10
rd_check_eq "the question's Forget forgot the fork" 0 "$(forks)"
rd_check "the panel changed to say nothing is held" yes "$(px h5-question h5-forgotten)"

alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

mkdir -p "${RD_EVIDENCE:-/tmp/held-forks-evidence}" && cp "$RD_WORK"/h*.png "${RD_EVIDENCE:-/tmp/held-forks-evidence}/" 2>/dev/null
rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"
