#!/usr/bin/env bash
# realdisplay: case
# REVIEW 1692: the red ! in the Settings identity section, with a real
# pointer and real keys. Run it with `just realdisplay`.
#
# The render scenarios reach the section by named actions (`identity-pin`,
# `identity-unpin`, `identity-bang-this`, `identity-bang-hover:`) and never
# touch raylib's mouse, so they cannot show that the ! is hit where it is
# drawn, that hovering it shows the popup and leaving it takes the popup
# away, that a click really writes the clipboard, or that the rows below move
# when the unpin row comes and goes. This case drives all of that and reads
# identity.json and the X clipboard back.
#
# ## The world
#
# A private HOME with two Ed25519 keys in ~/.ssh: burl_ed25519, made WITH a
# passphrase (so only ssh-agent can sign for it), and other_ed25519, made
# without one (so its file signs). An identity.json that turns the
# machine-wide identity on for burl_ed25519. NO ssh-agent (SSH_AUTH_SOCK is
# unset). So the global key cannot sign, and the section draws a red ! beside
# "This notebook:" and beside "Other notebooks:".
#
# ## What it asserts
#
# 0. Controls: no input moves nothing; a known key does; the clipboard does
#    not already hold the command; identity.json has no pin.
# 1. A real pointer resting on the ! beside "This notebook:" shows the popup
#    (the screen differs from the parked one), moving away takes it back (the
#    screen matches the parked one); nothing was copied by hovering.
# 2. A real click on it puts `ssh-add ~/.ssh/burl_ed25519` on the clipboard
#    and changes nothing in identity.json.
# 3. A real click on "pin a key..." opens the walkthrough; other_ed25519, Next
#    and Turn on pin the other key (its file signs): identity.json holds
#    exactly one pin and the global is untouched; back in Settings the ! beside
#    "This notebook:" is GONE (no red pixels there, hovering shows nothing) and
#    the one beside "Other notebooks:" (now one row lower) is still there.
# 4. A real click on "unpin" removes the pin, and the ! beside "This notebook:"
#    is back: the screen matches the one before any gesture.
# 5. The app is alive.
#
# Coordinates at 1280x800, read off the frames `identity-settings-on` and
# `identity-settings-pinned`: the section's rows sit 26 px apart; with no pin
# "This notebook:" is at y 392 and "Other notebooks:" at 444; with a pin the
# unpin row is at 444 and "Other notebooks:" at 470. The ! beside "This
# notebook:" is 18 px square at x 148-166; beside "Other notebooks:" at x
# 165-183. Buttons are x 190-330.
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
ssh-keygen -q -t ed25519 -N "a passphrase" -C burl_ed25519 -f "$cfg/.ssh/burl_ed25519"
ssh-keygen -q -t ed25519 -N "" -C other_ed25519 -f "$cfg/.ssh/other_ed25519"
rawkey() { awk '{print $2}' "$cfg/.ssh/$1.pub" | base64 -d | tail -c 32 | base64; }
fpr() { ssh-keygen -lf "$cfg/.ssh/$1.pub" | awk '{print $2}'; }
printf '{"global":{"fingerprint":"%s","public_key":"%s","name":"lenovo","key_path":"%s"},"pins":{}}\n' \
  "$(fpr burl_ed25519)" "$(rawkey burl_ed25519)" "$cfg/.ssh/burl_ed25519" > "$cfg/config/burl/identity.json"
idjson="$cfg/config/burl/identity.json"
pins() { grep -c '"fingerprint"' "$idjson"; }          # global + pins
clip() { DISPLAY="$RD_DISP" xclip -selection clipboard -o 2>/dev/null || true; }
px() { local d; d=$(rd_diff "$1" "$2"); printf '%.0f' "${d%% *}"; }
park() { DISPLAY="$RD_DISP" "$RD_XDOTOOL" mousemove --window "$RD_WIN" 900 500; sleep 0.3; }
rest() { DISPLAY="$RD_DISP" "$RD_XDOTOOL" mousemove --window "$RD_WIN" "$1" "$2"; sleep 0.4; }
# Red pixels in the 18x18 square of a ! (top-left x y) of a screenshot: the ! is
# drawn in pure red, nothing else in the section is.
reds() { convert "$RD_WORK/$1.png" -crop 18x18+"$2"+"$3" +repage -fx '(r>0.8&&g<0.35&&b<0.35)?1:0' -format '%[fx:round(mean*324)]' info:; }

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
rd_check "the ! beside This notebook: is drawn (red pixels)" yes "$(reds s0-settings 148 384)"
rd_check "the ! beside Other notebooks: is drawn (red pixels)" yes "$(reds s0-settings 165 436)"

# 1. Hover: the popup shows while the pointer rests on the !, and goes with it.
rest 157 393
rd_shot s1-hover
rd_check "resting on the ! shows the popup (the screen differs)" yes "$(px s0-settings s1-hover)"
rd_check_eq "hovering copied nothing" no "$([ "$(clip)" = "$want" ] && echo yes || echo no)"
park
rd_shot s1-away
rd_check "moving away takes the popup back" no "$(px s0-settings s1-away)"

# 2. Click: the clipboard holds the command, identity.json is unchanged.
before=$(sha256sum "$idjson" | awk '{print $1}')
rd_click 157 393
sleep 0.5
park
rd_shot s2-copied
rd_check_eq "clicking the ! put the command on the clipboard" "$want" "$(clip)"
rd_check_eq "copying changed nothing in identity.json" "$before" "$(sha256sum "$idjson" | awk '{print $1}')"

# 3. pin a key... -> walkthrough -> other key (its file signs) -> name -> Turn on.
rd_click 260 392
sleep 0.5
rd_shot s3-walkthrough
rd_check "pin a key... opened the walkthrough" yes "$(px s2-copied s3-walkthrough)"
rd_check_eq "opening it pinned nothing" 1 "$(pins)"
rd_click 520 245
rd_shot s3-other-key
rd_click 800 665
rd_shot s3-name
rd_click 800 665
sleep 1
park
rd_shot s3-pinned
rd_check_eq "Turn on pinned the other key: the global and one pin" 2 "$(pins)"
rd_check_eq "the pin is the other key's" "$(fpr other_ed25519)" "$(sed -n '/"pins"/,$p' "$idjson" | grep -o 'SHA256:[^"]*' | head -1)"
rd_check_eq "the global default is untouched" "$(fpr burl_ed25519)" "$(sed -n '1,/"pins"/p' "$idjson" | grep -o 'SHA256:[^"]*' | head -1)"
rd_check "the ! beside This notebook: is gone (its file signs: no red pixels)" no "$(reds s3-pinned 148 384)"
rd_check "the ! beside Other notebooks: is still there, one row lower" yes "$(reds s3-pinned 165 462)"
rest 157 393
rd_shot s3-hover-gone
rd_check "hovering where the ! was shows no popup" no "$(px s3-pinned s3-hover-gone)"
rest 174 471
rd_shot s3-hover-others
rd_check "hovering the remaining ! shows its popup" yes "$(px s3-pinned s3-hover-others)"
park

# 4. unpin by a real click: the ! beside This notebook: is back.
rd_click 260 444
sleep 1
park
rd_shot s4-unpinned
rd_check_eq "unpin removed the pin and kept the global" 1 "$(pins)"
rd_check "the screen matches the one before any gesture" no "$(px s0-settings s4-unpinned)"

alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

mkdir -p "${RD_EVIDENCE:-/tmp/identity-settings-evidence}" && cp "$RD_WORK"/s*.png "${RD_EVIDENCE:-/tmp/identity-settings-evidence}/" 2>/dev/null
rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"
