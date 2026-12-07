#!/usr/bin/env bash
# realdisplay: case
# Other people in Settings > Identity (plan 411, REVIEW 2187, TRUST-DIALOG),
# driven by a real pointer and real keys. Run it with `just realdisplay`.
#
# ## Why this needs a real display
#
# Every TRUST-DIALOG scenario reaches the dialog's verbs through script
# steps, which dispatch straight into `App#build_actions`. None of them
# proves that a press on Add a person's key... opens T2, that real keys
# typed into its paste field land there (and not in the note behind it),
# that a press on Verified picks it, or that Escape closes the box and
# leaves the dialog. Those live in raylib's input and in
# `#update_identity`'s press routing (`trust_add_press!`).
#
# ## What is asserted, and how it is read
#
# From the DATABASE: each gesture that writes leaves a `trust_records` row,
# read back with `rd_sql`.
#   - The absence control: a second with no input writes nothing.
#   - Add a person's key..., a typed key line, Verified, Add: one record
#     for that key at `verified`.
#   - Remove... on dana-mbp, Keep as verified: dana-mbp's newest record
#     is `verified`.
#   - Escape over T2: the frame is back to the dialog as it was before
#     T2 opened, pixel for pixel, and nothing was written.
# The coordinates are the dialog's at 1280x800 with one person listed,
# read off the window this case opens (see the frames in REVIEW 2187).
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

external="$(cd ../render/external && pwd)"
home="$(mktemp -d)"
mkdir -p "$home/.config/burl"
cp -r "$external/people-dialog.ssh" "$home/.ssh"
chmod 700 "$home/.ssh"
chmod 600 "$home/.ssh/burl_ed25519"
sed "s#@HOME@#$home#g" "$external/people-dialog.identity" >"$home/.config/burl/identity.json"
export HOME="$home" XDG_CONFIG_HOME="$home/.config"
export BURL_UI_SETTINGS="$home/settings.json" BURL_UI_SHADER_TRUST="$home/trust.json"
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture BURL_HOSTNAME=lenovo
unset SSH_AUTH_SOCK
# Setup only: dana-mbp trusted, the dialog open. The gestures are real.
export BURL_UI_SCRIPT='trust-person:dana-mbp:trusted,settings,identity-machines'
export RD_WINDOW=1280x800 RD_HOLD=0.25

# The key a person would paste: a fresh one, so nothing in the fixture
# can stand in for it.
ssh-keygen -q -t ed25519 -N "" -C sam-xps -f "$home/sam" || rd_die "ssh-keygen failed"
sam_line="$(cat "$home/sam.pub")"
sam_fp="$(ssh-keygen -lf "$home/sam.pub" | awk '{print $2}')"

rd_start
records() { rd_sql "SELECT count(*) FROM trust_records"; }
# `compare -metric AE` prints "<pixels> (<fraction>)"; the pixels alone.
pixels() { d="$(rd_diff "$1" "$2")"; echo "${d%% *}"; }
before="$(records)"
[ "$before" = "1" ] || rd_die "setup left $before trust records, expected dana-mbp's one"

# The absence control.
rd_shot idle0
sleep 1
rd_shot idle1
[ "$(records)" = "1" ] || rd_die "a second with no input wrote a record"

# Add a person's key... opens T2; Escape closes it and leaves the dialog.
# The baseline has the pointer resting on the button, as it is after the
# press, so a hovered button is not read as a difference.
DISPLAY="$RD_DISP" "$RD_XDOTOOL" mousemove --sync --window "$RD_WIN" 675 385
sleep 0.5
rd_shot hover
rd_click 675 385
rd_shot t2_open
[ "$(pixels hover t2_open)" != "0" ] || rd_die "Add a person's key... changed nothing on screen"
rd_key Escape
rd_shot t2_escaped
[ "$(pixels hover t2_escaped)" = "0" ] || { cp "$RD_WORK"/*.png "${RD_KEEP:-/dev/null}"/ 2>/dev/null; rd_die "Escape over T2 did not leave the dialog as it was ($(rd_diff hover t2_escaped) px)"; }
[ "$(records)" = "1" ] || rd_die "Escape wrote a record"
rd_note "Escape closed T2 and left the dialog pixel for pixel"

# Real keys into the paste field, Verified, Add.
rd_click 675 385
rd_click 640 204
DISPLAY="$RD_DISP" "$RD_XDOTOOL" type --window "$RD_WIN" --delay 20 "$sam_line"
sleep 0.5
rd_shot t2_typed
rd_click 466 368
rd_click 511 465
sleep 0.5
level="$(rd_sql "SELECT level FROM trust_records WHERE subject_fingerprint = '$sam_fp'")"
[ "$level" = "verified" ] || rd_die "after Add, sam-xps reads '$level', expected verified"
rd_note "typed key added at verified: $sam_fp"

# Remove... on dana-mbp, then Keep as verified.
rd_click 728 332
rd_shot t3_open
rd_click 651 371
sleep 0.5
dana="$(rd_sql "SELECT level FROM trust_records WHERE subject_fingerprint <> '$sam_fp' ORDER BY counter DESC LIMIT 1")"
[ "$dana" = "verified" ] || rd_die "after Keep as verified, dana-mbp reads '$dana'"
[ "$(records)" = "3" ] || rd_die "expected 3 records (dana trusted, sam verified, dana verified), found $(records)"
rd_note "Keep as verified lowered dana-mbp"

[ -n "${RD_KEEP:-}" ] && cp "$RD_WORK"/*.png "$RD_KEEP"/ 2>/dev/null
echo "PASS trust-dialog-gesture"
