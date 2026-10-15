#!/usr/bin/env bash
# realdisplay: case
# Paul's dwell (plan 409 slice 4, 2026-10-14), with real keys: arrowing
# PAST a changed note leaves it bold and unrecorded, and staying on it
# for the dwell before leaving records it. Both halves on the same note,
# Getting started, so the absence cannot be a note the app never marks.
#
# The setup changes two notes by line identity: Welcome (the render
# scenarios' release checklist) and Getting started's first line, reached
# by a scripted `down` and left by `up`. Those scripted leaves do not
# count -- a script runs before any frame, so no time passes -- which is
# the dwell working, and why both start bold.
#
# Three things the render scenarios cannot reach: the dwell running on
# real frames (`App#update_in_frame` ticks it; a script's leaves happen
# before any frame), a real Down's timing, and the bold title as drawn.
#
# ## The row ruler
#
# Getting started is the tree's second row. Its band is measured from
# the setup frame, where the selection is on Welcome, and compared only
# against frames where the selection is on Examples: in all three the row
# is unselected, so what can differ is its title's weight. The absence
# half's liveness is that the selection did move (the tree changed).
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture
OLD='# Release checklist\n- [ ] Tag v1.64.0\n- [ ] Write the changelog\n- [ ] Push to sr.ht\n\nShip after the check is green.'
export BURL_UI_SCRIPT="expand-all,edit-body,select-all,clipboard:$OLD,paste,escape,save,enable-changes,remote-remove:3,remote-set:2:- [ ] Write the changelog from the merge bodies,remote-insert:0:- [ ] Run just check,down,remote-set:0:Rewritten by an agent,up"
export RD_WINDOW=1280x800

# w h x y: Getting started's row band, title only. Measured off the frames:
# the selection band is y 8-29 on Welcome and 52-73 on Examples, so the
# second row is 30-51. A first guess of 22-43 overlapped Welcome's band by
# 8 rows and failed the absence half by exactly 300 x 8 px -- the ruler
# checking itself, as the comment above says it must.
ROW="300 22 40 30"
TREE="380 760 0 0"

rd_diff_in() { compare -metric AE -extract "$3x$4+$5+$6" "$RD_WORK/$1.png" "$RD_WORK/$2.png" null: 2>&1 | head -1 | awk '{print $1}'; }
px() { local n=${1%% *}; echo "${n%%.*}"; }
more_than() { if [ "$3" -gt "$2" ]; then printf '  PASS %-62s %s (want more than %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-62s %s (want more than %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }
at_most() { if [ "$3" -le "$2" ]; then printf '  PASS %-62s %s (want at most %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-62s %s (want at most %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }
current() { # 1 when this machine's row for the titled note names its hash now
  rd_sql "SELECT s.seen_hash = h.hash FROM note_seen s JOIN notes n ON n.stable_id = s.note_stable_id
          JOIN note_hashes h ON h.note_id = n.id WHERE n.title = '$1' AND s.device = 'burl-demo-fixture'"
}

rd_start
rd_assert_hold_margin
rd_control_idle
sleep 7   # the autosave the setup armed lands; Welcome dwells meanwhile
rd_shot d0
echo

rd_check_eq "setup: Welcome is changed since the look" 0 "$(current Welcome)"
rd_check_eq "setup: Getting started is changed since the look" 0 "$(current 'Getting started')"

# The control: Welcome has been open far longer than the dwell, so a
# real Down records it -- which also proves the frames tick the dwell.
rd_key Down; rd_shot d1
got=$(rd_sql_until "$(printf '%s' "SELECT s.seen_hash = h.hash FROM note_seen s JOIN notes n ON n.stable_id = s.note_stable_id JOIN note_hashes h ON h.note_id = n.id WHERE n.title = 'Welcome' AND s.device = 'burl-demo-fixture'")" 1 10)
rd_check_eq "a Down after the dwell records Welcome as looked at" 1 "${got%% *}"

# The absence: straight on past Getting started.
rd_key Down; rd_shot d2
more_than "the second Down moved the selection (tree px)" 0 "$(px "$(rd_diff_in d1 d2 $TREE)")"
sleep 1
rd_check_eq "passing Getting started does not record it" 0 "$(current 'Getting started')"
at_most "and its title is drawn as before, bold (row px vs setup)" 0 "$(px "$(rd_diff_in d0 d2 $ROW)")"

# The presence, same note: back up, stay past the dwell, leave.
rd_key Up; sleep 3; rd_key Down; rd_shot d3
got=$(rd_sql_until "$(printf '%s' "SELECT s.seen_hash = h.hash FROM note_seen s JOIN notes n ON n.stable_id = s.note_stable_id JOIN note_hashes h ON h.note_id = n.id WHERE n.title = 'Getting started' AND s.device = 'burl-demo-fixture'")" 1 10)
rd_check_eq "staying 3 s on Getting started, then leaving, records it" 1 "${got%% *}"
more_than "and its title is no longer drawn bold (row px vs setup)" 0 "$(px "$(rd_diff_in d0 d3 $ROW)")"

rd_control_input
alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"
