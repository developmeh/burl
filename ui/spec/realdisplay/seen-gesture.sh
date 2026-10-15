#!/usr/bin/env bash
# realdisplay: case
# "What changed since you looked" (plan 409 slice 4, ADR-0053), driven by
# a real pointer and real keys: the footer's `changes` chip clicked on and
# off (frames F4a -> F4b -> F4a), and the note LEFT with a real Down key
# (F7), which is what records it as looked at.
#
# The setup is the render scenarios' fixture (`seen-read` in
# scenarios.tsv): Welcome a release checklist, saved; the switch turned on
# (Q6 (b), every note recorded as seen); then a second writer removes one
# task, rewrites another and inserts a third, by line identity. Scripted,
# because the agent's write is not the gesture under test.
#
# ## The ruler
#
# The chip is found rather than assumed: its x moves with the save state's
# width ("unsaved - autosave in 5s" against "saved 14:32"). The footer's
# lit band is the selection blue, (102, 191, 255), and nav is lit while
# reading, so the leftmost blue pixel on the footer's middle row is nav's
# left edge while the view is off, and the chip's left edge while it is on
# (`FooterSurface`: the chip sits CHIP_GAP = 4 px left of nav). It is
# measured once here and checked against both readings, so a ruler that
# found nothing would fail rather than pass.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture
OLD='# Release checklist\n- [ ] Tag v1.64.0\n- [ ] Write the changelog\n- [ ] Push to sr.ht\n\nShip after the check is green.'
export BURL_UI_SCRIPT="expand-all,edit-body,select-all,clipboard:$OLD,paste,escape,save,enable-changes,remote-remove:3,remote-set:2:- [ ] Write the changelog from the merge bodies,remote-insert:0:- [ ] Run just check"
export RD_WINDOW=1280x800

FOOTER_Y=790
BODY="640 300 400 0"   # w h x y: the body pane's top, where the rows are

blue_left() { # shot: the leftmost selection-blue pixel on the footer's middle row, or -1
  convert "$RD_WORK/$1.png" -crop "640x1+640+$FOOTER_Y" +repage txt:- 2>/dev/null |
    awk -F'[,:]' '/srgb\(102,191,255\)/ { print $1 + 640; found = 1; exit } END { if (!found) print -1 }'
}
rd_diff_in() { compare -metric AE -extract "$3x$4+$5+$6" "$RD_WORK/$1.png" "$RD_WORK/$2.png" null: 2>&1 | head -1 | awk '{print $1}'; }
px() { local n=${1%% *}; echo "${n%%.*}"; }
more_than() { if [ "$3" -gt "$2" ]; then printf '  PASS %-62s %s (want more than %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-62s %s (want more than %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }
at_most() { if [ "$3" -le "$2" ]; then printf '  PASS %-62s %s (want at most %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-62s %s (want at most %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }
seen_is_current() { # 1 when this machine's row for Welcome names Welcome's hash now
  rd_sql "SELECT s.seen_hash = h.hash FROM note_seen s JOIN notes n ON n.stable_id = s.note_stable_id
          JOIN note_hashes h ON h.note_id = n.id WHERE n.title = 'Welcome' AND s.device = 'burl-demo-fixture'"
}

rd_start
rd_assert_hold_margin
rd_control_idle
# **`rd_control_input` runs LAST here, and that is the case's premise**:
# it proves input with a Down and an Up, and a Down LEAVES Welcome -- which
# is the very gesture under test, recording the note as looked at before
# the chip is ever clicked. Measured: with it here, the setup check below
# failed (Welcome already current) and the chip was never drawn. The chip
# click, a presence check, is what proves input reaches the app before the
# absence check that follows it.
# The autosave the setup armed lands, so the save state stops moving the chips.
sleep 7
rd_shot s0-read
echo

# The setup was set up: the switch is on, and Welcome's row is not its hash.
rd_check_eq "the switch is on in the file" true "$(rd_sql "SELECT value FROM file_settings WHERE key = 'changes_enable'")"
rd_check_eq "Welcome's last look is not its current version" 0 "$(seen_is_current)"

nav=$(blue_left s0-read)
more_than "the ruler found nav's lit band on the footer" 0 "$nav"
chip_x=$(( nav - 4 - 28 ))
rd_note "nav's band at x $nav; clicking the chip at ($chip_x, $FOOTER_Y)"

rd_click "$chip_x" "$FOOTER_Y"; rd_shot s2-view-on
more_than "a real click on the chip shows the changes view (body px)" 2000 "$(px "$(rd_diff_in s0-read s2-view-on $BODY)")"
lit=$(blue_left s2-view-on)
more_than "the chip is lit: the leftmost blue moved left of nav (px)" 0 $(( nav - lit ))

rd_click "$chip_x" "$FOOTER_Y"; rd_shot s3-view-off
at_most "a second click turns it off: the body as before (px)" 0 "$(px "$(rd_diff_in s0-read s3-view-off $BODY)")"
rd_check_eq "and the chip is unlit again: blue starts at nav" "$nav" "$(blue_left s3-view-off)"

# The absence control, now that a click is known to land: one in the
# footer's file zone, the same footer, changes nothing in the body.
rd_click 300 "$FOOTER_Y"; rd_shot s1-file-zone
at_most "a click in the footer's file zone changes no body pixel" 0 "$(px "$(rd_diff_in s3-view-off s1-file-zone $BODY)")"

# F7: leaving Welcome with a real key records it as looked at.
rd_check_eq "still not looked at, before the leave" 0 "$(seen_is_current)"
rd_key Down; rd_shot s4-left
# No save: a recorded look commits its own transaction (ADR-0053 §6, as
# amended -- measured here with a SIGKILL before any save).
got=$(rd_sql_until "$(printf '%s' "SELECT s.seen_hash = h.hash FROM note_seen s JOIN notes n ON n.stable_id = s.note_stable_id JOIN note_hashes h ON h.note_id = n.id WHERE n.title = 'Welcome' AND s.device = 'burl-demo-fixture'")" 1 10)
rd_check_eq "after a real Down, with no save, Welcome's last look is current" 1 "${got%% *}"
rd_check_eq "and the chip has gone with it: blue starts at nav" "$nav" "$(blue_left s4-left)"
more_than "the footer's strip left of nav changed when the chip went (px)" 0 \
  "$(px "$(rd_diff_in s3-view-off s4-left 61 16 $(( nav - 61 )) 782)")"

# The input control, last (see above); it moves Getting started and back.
rd_control_input
alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"
