#!/usr/bin/env bash
# realdisplay: case
# REVIEW 1692 Q5 and the absence control for `identity-settings-gesture.sh`:
# a key with NO passphrase signs from its file where no ssh-agent runs, so
# Settings draws no red ! for it. A real pointer rests where the ! would be
# and nothing shows.
#
# ## The world
#
# A private HOME with one Ed25519 key made WITHOUT a passphrase, the global
# identity on for it, and no ssh-agent (SSH_AUTH_SOCK unset): the same world as
# `identity-settings-gesture.sh` except the key's passphrase.
#
# ## What it asserts
#
# 0. Controls (no input moves nothing; a known key does).
# 1. No red pixels where the ! is drawn in the passphrase world, beside either
#    "This notebook:" or "Other notebooks:".
# 2. A real pointer resting there shows nothing (the screen matches the parked
#    one), and a real click there copies nothing and changes nothing.
# 3. The app is alive.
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
ssh-keygen -q -t ed25519 -N "" -C burl_ed25519 -f "$cfg/.ssh/burl_ed25519"
rawkey() { awk '{print $2}' "$cfg/.ssh/$1.pub" | base64 -d | tail -c 32 | base64; }
fpr() { ssh-keygen -lf "$cfg/.ssh/$1.pub" | awk '{print $2}'; }
printf '{"global":{"fingerprint":"%s","public_key":"%s","name":"lenovo","key_path":"%s"},"pins":{}}\n' \
  "$(fpr burl_ed25519)" "$(rawkey burl_ed25519)" "$cfg/.ssh/burl_ed25519" > "$cfg/config/burl/identity.json"
idjson="$cfg/config/burl/identity.json"
clip() { DISPLAY="$RD_DISP" xclip -selection clipboard -o 2>/dev/null || true; }
px() { local d; d=$(rd_diff "$1" "$2"); printf '%.0f' "${d%% *}"; }
park() { DISPLAY="$RD_DISP" "$RD_XDOTOOL" mousemove --window "$RD_WIN" 900 500; sleep 0.3; }
rest() { DISPLAY="$RD_DISP" "$RD_XDOTOOL" mousemove --window "$RD_WIN" "$1" "$2"; sleep 0.4; }
reds() { convert "$RD_WORK/$1.png" -crop 18x18+"$2"+"$3" +repage -fx '(r>0.8&&g<0.35&&b<0.35)?1:0' -format '%[fx:round(mean*324)]' info:; }

export BURL_UI_SCRIPT=settings

rd_start
rd_assert_hold_margin
rd_control_idle
rd_control_input
sleep 1

park
rd_shot k0-settings
rd_shot k0-settings-again
rd_check "no input: the screen did not move on its own" no "$(px k0-settings k0-settings-again)"
rd_check "no ! beside This notebook: (the key file signs)" no "$(reds k0-settings 148 384)"
rd_check "no ! beside Other notebooks: (the key file signs)" no "$(reds k0-settings 165 436)"

rest 157 393
rd_shot k1-hover
rd_check "resting where the ! would be shows nothing" no "$(px k0-settings k1-hover)"
rest 174 445
rd_shot k1-hover-others
rd_check "resting where the other ! would be shows nothing" no "$(px k0-settings k1-hover-others)"
park

before=$(sha256sum "$idjson" | awk '{print $1}')
rd_click 157 393
sleep 0.5
park
rd_shot k2-clicked
rd_check "a click there changes nothing on screen" no "$(px k0-settings k2-clicked)"
rd_check_eq "a click there copies nothing" "" "$(clip)"
rd_check_eq "a click there changes nothing in identity.json" "$before" "$(sha256sum "$idjson" | awk '{print $1}')"

alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

mkdir -p "${RD_EVIDENCE:-/tmp/identity-bang-keyfile-evidence}" && cp "$RD_WORK"/k*.png "${RD_EVIDENCE:-/tmp/identity-bang-keyfile-evidence}/" 2>/dev/null
rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"
