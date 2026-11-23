#!/usr/bin/env bash
# realdisplay: case
# REVIEW 1686: the Settings identity section with a real pointer and real
# keys. Run it with `just realdisplay`.
#
# The render scenarios reach the section by named actions (`identity-pin`,
# `identity-unpin`, `identity-copy-ssh-add`) and never touch raylib's mouse,
# so they cannot show that each raygui button in the section is hit where it
# is drawn, that "Copy command" really writes the clipboard, or that the
# rows below move when the unpin row comes and goes. This case drives all of
# that and reads identity.json and the X clipboard back.
#
# ## The world
#
# A private HOME with two Ed25519 keys (burl_ed25519, other_ed25519) in
# ~/.ssh, an identity.json that turns the machine-wide identity on for
# burl_ed25519, and NO ssh-agent (SSH_AUTH_SOCK is unset), so the section
# says the agent is not running and offers Copy command.
#
# ## What it asserts
#
# 0. Controls: no input moves nothing; a known key does; the clipboard does
#    not already hold the command; identity.json has no pin.
# 1. Settings (opened by script) shows the section with the agent lines:
#    clicking Copy command puts `ssh-add <key path>` on the clipboard, and
#    changes nothing in identity.json.
# 2. A real click on "pin a key..." opens the walkthrough; a click on other_ed25519, Next and Turn on:
#    identity.json holds exactly one pin, for the other key, and the global
#    default is untouched.
# 2b. change... opens the walkthrough again; Next and Turn on keep the same pin.
# 3. Back in Settings the unpin row is drawn (the screen differs) and a real
#    click on "unpin" removes the pin: identity.json has none, and the
#    screen is the pre-pin one again.
# 4. The app is alive.
#
# Coordinates at 1280x800, read off the frames `identity-settings-on` and
# `identity-settings-pinned`: the section's rows sit 26 px apart; with no pin
# "This notebook:" is at y 392, "Other notebooks:" at 444 and Copy command at
# 548; with a pin the unpin row is at 444, "Other notebooks:" at 470 and Copy
# command at 574. Buttons are x 190-330.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export HOME=$cfg XDG_CONFIG_HOME=$cfg/config BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture
unset SSH_AUTH_SOCK
export RD_WINDOW=1280x800 RD_HOLD=0.25
command -v ssh-keygen >/dev/null || rd_die "ssh-keygen not on PATH -- add nixpkgs#openssh to the shell"
mkdir -p "$cfg/.ssh" "$cfg/config/burl"
chmod 700 "$cfg/.ssh"
for k in burl_ed25519 other_ed25519; do
  ssh-keygen -q -t ed25519 -N "" -C "$k" -f "$cfg/.ssh/$k"
done
rawkey() { awk '{print $2}' "$cfg/.ssh/$1.pub" | base64 -d | tail -c 32 | base64; }
fpr() { ssh-keygen -lf "$cfg/.ssh/$1.pub" | awk '{print $2}'; }
printf '{"global":{"fingerprint":"%s","public_key":"%s","name":"lenovo","key_path":"%s"},"pins":{}}\n' \
  "$(fpr burl_ed25519)" "$(rawkey burl_ed25519)" "$cfg/.ssh/burl_ed25519" > "$cfg/config/burl/identity.json"
idjson="$cfg/config/burl/identity.json"
pins() { grep -c '"fingerprint"' "$idjson"; }          # global + pins
pin_keys() { sed -n '/"pins"/,$p' "$idjson" | grep -c 'other_ed25519\|"fingerprint"'; }
clip() { DISPLAY="$RD_DISP" xclip -selection clipboard -o 2>/dev/null || true; }
px() { local d; d=$(rd_diff "$1" "$2"); printf '%.0f' "${d%% *}"; }
park() { DISPLAY="$RD_DISP" "$RD_XDOTOOL" mousemove --window "$RD_WIN" 900 500; sleep 0.3; }

export BURL_UI_SCRIPT=settings

rd_start
rd_assert_hold_margin
rd_control_idle
rd_control_input
sleep 1

# 0. Nothing yet.
rd_check_eq "identity.json starts with the global key only" 1 "$(pins)"
want="ssh-add ~/.ssh/burl_ed25519"
rd_check_eq "the clipboard does not hold the command before the click" no "$([ "$(clip)" = "$want" ] && echo yes || echo no)"
park
rd_shot s0-settings
rd_shot s0-settings-again
rd_check "no input: the screen did not move on its own" no "$(px s0-settings s0-settings-again)"

# 1. Copy command.
before=$(sha256sum "$idjson" | awk '{print $1}')
rd_click 260 548
sleep 0.5
park
rd_shot s1-copied
rd_check_eq "Copy command put the command on the clipboard" "$want" "$(clip)"
rd_check_eq "copying changed nothing in identity.json" "$before" "$(sha256sum "$idjson" | awk '{print $1}')"

# 2. pin a key... -> walkthrough -> other key -> name -> Turn on.
rd_click 260 392
sleep 0.5
rd_shot s2-walkthrough
rd_check "pin a key... opened the walkthrough" yes "$(px s1-copied s2-walkthrough)"
rd_check_eq "opening it pinned nothing" 1 "$(pins)"
rd_click 520 227
rd_shot s2-other-key
rd_click 800 665
rd_shot s2-name
rd_click 800 665
sleep 1
park
rd_shot s2-pinned
rd_check_eq "Turn on pinned the other key: the global and one pin" 2 "$(pins)"
rd_check_eq "the pin is the other key's" "$(fpr other_ed25519)" "$(sed -n '/"pins"/,$p' "$idjson" | grep -o 'SHA256:[^"]*' | head -1)"
rd_check_eq "the global default is untouched" "$(fpr burl_ed25519)" "$(sed -n '1,/"pins"/p' "$idjson" | grep -o 'SHA256:[^"]*' | head -1)"
rd_check "back in Settings, the pinned section differs from before" yes "$(px s1-copied s2-pinned)"

# 2b. change... on the pinned row opens the walkthrough on the pinned key; Next
# and Turn on with it unchanged return to Settings and rewrite the same pin.
before_change=$(sha256sum "$idjson" | awk '{print $1}')
rd_click 260 392
sleep 0.5
rd_shot s2b-change
rd_check "change... opened the walkthrough" yes "$(px s2-pinned s2b-change)"
rd_click 800 665
rd_shot s2b-name
rd_click 800 665
sleep 1
park
rd_shot s2b-turned-on
rd_check "turning it on again returned to the same Settings screen" no "$(px s2-pinned s2b-turned-on)"
rd_check_eq "the same key again left identity.json as it was" "$before_change" "$(sha256sum "$idjson" | awk '{print $1}')"

# 3. unpin by a real click.
rd_click 260 444
sleep 1
park
rd_shot s3-unpinned
rd_check_eq "unpin removed the pin and kept the global" 1 "$(pins)"
rd_check "the unpin row went away: the screen matches the one before any gesture" no "$(px s0-settings s3-unpinned)"

alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

mkdir -p "${RD_EVIDENCE:-/tmp/identity-settings-evidence}" && cp "$RD_WORK"/s*.png "${RD_EVIDENCE:-/tmp/identity-settings-evidence}/" 2>/dev/null
rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"
