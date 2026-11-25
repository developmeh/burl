#!/usr/bin/env bash
# realdisplay: case
# The changes view's author card for an agent alias (plan 411, ID1-ALIAS-2,
# frame j4-changes-view-authors), driven by a real pointer: resting on a
# changed line's tint for a second shows the GREEN alias card, three lines,
# and the pointer anywhere else shows nothing.
#
# `authorcard-gesture.sh`'s setup, with one difference: the changed line was
# written by `burl-mcp --as burl-44` and this machine's root certifies that
# alias. Identity is on in a private HOME with one Ed25519 key and no
# passphrase, so the key FILE signs and no ssh-agent is needed (SSH_AUTH_SOCK
# is unset). The script's own writes are then claimed as the alias's by
# `attribute-alias:`, which mints the alias key, has the root certify it and
# signs each write for real (`App#script_attribute_alias!`).
#
# ## What it asserts
#
# 0. Controls: no input moves nothing; a known input does.
# 1. The card is measured in its own rectangle, 300x60 at (520, 168) when the
#    pointer rests at (520, 150) on "Write the changelog from the merge
#    bodies". Against the frame with the pointer parked below the text, the
#    card is thousands of pixels, and green: its title is the one green thing
#    in that rectangle (the row's tint is a pale green, which the threshold
#    leaves out).
# 2. Absence controls: 0.4 s on the line shows no card yet, the pointer off
#    the tint takes it away, and the struck old version never shows one.
# 3. The app is alive.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export HOME=$cfg XDG_CONFIG_HOME=$cfg/config BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture BURL_HOSTNAME=lenovo
unset SSH_AUTH_SOCK
command -v ssh-keygen >/dev/null || rd_die "ssh-keygen not on PATH -- add nixpkgs#openssh to the shell"
mkdir -p "$cfg/.ssh" "$cfg/config/burl"
chmod 700 "$cfg/.ssh"
ssh-keygen -q -t ed25519 -N "" -C burl_ed25519 -f "$cfg/.ssh/burl_ed25519"
rawkey="$(awk '{print $2}' "$cfg/.ssh/burl_ed25519.pub" | base64 -d | tail -c 32 | base64)"
fpr="$(ssh-keygen -lf "$cfg/.ssh/burl_ed25519.pub" | awk '{print $2}')"
printf '{"global":{"fingerprint":"%s","public_key":"%s","name":"lenovo","key_path":"%s"},"pins":{}}\n' \
  "$fpr" "$rawkey" "$cfg/.ssh/burl_ed25519" > "$cfg/config/burl/identity.json"

OLD='# Release checklist\n- [ ] Tag v1.64.0\n- [ ] Write the changelog\n- [ ] Push to sr.ht\n\nShip after the check is green.'
export BURL_UI_SCRIPT="expand-all,edit-body,select-all,clipboard:$OLD,paste,escape,save,enable-changes,remote-remove:3,remote-set:2:- [ ] Write the changelog from the merge bodies,remote-insert:0:- [ ] Run just check,toggle-changes,attribute-alias:burl-44:lenovo:1012"
export RD_WINDOW=1280x800

CARD="300 60 520 168" # w h x y

rd_move() { DISPLAY="$RD_DISP" "$RD_XDOTOOL" mousemove --sync --window "$RD_WIN" "$1" "$2"; }
rd_diff_in() { compare -metric AE -extract "$3x$4+$5+$6" "$RD_WORK/$1.png" "$RD_WORK/$2.png" null: 2>&1 | head -1 | awk '{print $1}'; }
px() { local n=${1%% *}; echo "${n%%.*}"; }
# Green pixels in a screenshot's card rectangle: clearly green, not the row's pale tint.
greens() { convert "$RD_WORK/$1.png" -crop "300x60+520+168" +repage -fx '(g>r+0.15&&g>b+0.15)?1:0' -format '%[fx:round(mean*18000)]' info:; }
more_than() { if [ "$3" -gt "$2" ]; then printf '  PASS %-62s %s (want more than %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-62s %s (want more than %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }
at_most() { if [ "$3" -le "$2" ]; then printf '  PASS %-62s %s (want at most %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-62s %s (want at most %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }

rd_start
rd_assert_hold_margin
rd_control_idle
# The autosave the setup armed lands, so the footer stops counting down.
sleep 7

rd_move 520 300; sleep 1.6; rd_shot b0-parked
at_most "parked below the text: no green in the card rectangle (px)" 0 "$(greens b0-parked)"

# Presence first, so input is known to arrive before any absence is read.
rd_move 520 150; sleep 0.4; rd_shot b1-early
at_most "0.4 s on the changed line: no card yet (card px)" 0 "$(px "$(rd_diff_in b0-parked b1-early $CARD)")"
sleep 1.2; rd_shot b2-rested
more_than "1.6 s on the changed line: the card shows (card px)" 3000 "$(px "$(rd_diff_in b0-parked b2-rested $CARD)")"
more_than "the card is green: its title (green px)" 40 "$(greens b2-rested)"

# The controls: off the tint the card goes, and a struck old version never shows one.
rd_move 520 300; sleep 1.6; rd_shot b3-off-tint
at_most "the pointer off the tint: the card is gone (card px)" 0 "$(px "$(rd_diff_in b0-parked b3-off-tint $CARD)")"
rd_move 520 129; sleep 1.6; rd_shot b4-old-version
at_most "the pointer on the struck old version: no card (card px)" 0 "$(px "$(rd_diff_in b0-parked b4-old-version $CARD)")"

# Back on the line: the card the controls hid comes back.
rd_move 520 150; sleep 1.6; rd_shot b5-again
more_than "back on the changed line: the card shows again (card px)" 3000 "$(px "$(rd_diff_in b0-parked b5-again $CARD)")"

rd_control_input
alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"
