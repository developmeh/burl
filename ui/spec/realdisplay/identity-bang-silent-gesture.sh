#!/usr/bin/env bash
# realdisplay: case
# REVIEW 1692 Q4 (B): the red ! for a SILENT ssh-agent, with a real pointer.
# An agent that accepts the connection and never answers has no command to
# copy, so a click on its ! opens the walkthrough on the key step instead,
# the same screen "pin a key..." opens, and writes nothing to the clipboard.
#
# ## The world
#
# A private HOME with one Ed25519 key made WITH a passphrase, the global
# identity on for it, and SSH_AUTH_SOCK naming a unix socket that accepts and
# never answers (a perl listener, started here, its pid captured and killed
# here). Settings is opened by script; a silent agent costs the panel its list
# timeout once, when it opens.
#
# ## What it asserts
#
# 0. Controls (no input moves nothing; a known key does); the ! beside "This
#    notebook:" is drawn; the clipboard is empty.
# 1. Resting on the ! shows the popup.
# 2. A click on it opens the walkthrough (the screen changes a great deal),
#    the clipboard is still empty, and identity.json is unchanged.
# 3. Cancel closes the walkthrough, and still nothing was copied or written.
# 4. The app is alive.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export HOME=$cfg XDG_CONFIG_HOME=$cfg/config BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture
export RD_WINDOW=1280x800 RD_HOLD=0.25
command -v ssh-keygen >/dev/null || rd_die "ssh-keygen not on PATH -- add nixpkgs#openssh to the shell"
command -v perl >/dev/null || rd_die "perl not on PATH"
mkdir -p "$cfg/.ssh" "$cfg/config/burl"
chmod 700 "$cfg/.ssh"
ssh-keygen -q -t ed25519 -N "a passphrase" -C burl_ed25519 -f "$cfg/.ssh/burl_ed25519"
rawkey() { awk '{print $2}' "$cfg/.ssh/$1.pub" | base64 -d | tail -c 32 | base64; }
fpr() { ssh-keygen -lf "$cfg/.ssh/$1.pub" | awk '{print $2}'; }
printf '{"global":{"fingerprint":"%s","public_key":"%s","name":"lenovo","key_path":"%s"},"pins":{}}\n' \
  "$(fpr burl_ed25519)" "$(rawkey burl_ed25519)" "$cfg/.ssh/burl_ed25519" > "$cfg/config/burl/identity.json"
idjson="$cfg/config/burl/identity.json"

# The silent agent: accepts, reads, never answers.
sock=$cfg/silent.sock
perl -e 'use IO::Socket::UNIX; my $l = IO::Socket::UNIX->new(Local => $ARGV[0], Listen => 5) or die $!; my @k; while (my $c = $l->accept) { push @k, $c; }' "$sock" &
silent_pid=$!
trap 'kill "$silent_pid" 2>/dev/null' EXIT
for _ in $(seq 40); do [ -S "$sock" ] && break; sleep 0.1; done
[ -S "$sock" ] || rd_die "the silent agent's socket never appeared"
export SSH_AUTH_SOCK=$sock

clip() { DISPLAY="$RD_DISP" xclip -selection clipboard -o 2>/dev/null || true; }
px() { local d; d=$(rd_diff "$1" "$2"); printf '%.0f' "${d%% *}"; }
park() { DISPLAY="$RD_DISP" "$RD_XDOTOOL" mousemove --window "$RD_WIN" 900 500; sleep 0.3; }
rest() { DISPLAY="$RD_DISP" "$RD_XDOTOOL" mousemove --window "$RD_WIN" "$1" "$2"; sleep 0.4; }
reds() { convert "$RD_WORK/$1.png" -crop 18x18+"$2"+"$3" +repage -fx '(r>0.8&&g<0.35&&b<0.35)?1:0' -format '%[fx:round(mean*324)]' info:; }

export BURL_UI_SCRIPT=settings

rd_start
sleep 4   # a silent agent costs Settings its list timeout once, as it opens
rd_assert_hold_margin
rd_control_idle
rd_control_input
sleep 3

# 0.
park
rd_shot b0-settings
rd_check "the ! beside This notebook: is drawn for a silent agent" yes "$(reds b0-settings 148 384)"
rd_check_eq "the clipboard is empty to begin with" "" "$(clip)"

# 1.
rest 157 393
rd_shot b1-hover
rd_check "resting on the ! shows the popup" yes "$(px b0-settings b1-hover)"
park

# 2.
before=$(sha256sum "$idjson" | awk '{print $1}')
rd_click 157 393
sleep 1
park
rd_shot b2-clicked
rd_check "clicking the ! opened the walkthrough" yes "$(px b0-settings b2-clicked)"
rd_check_eq "there is no command to copy: the clipboard is still empty" "" "$(clip)"
rd_check_eq "nothing was written to identity.json" "$before" "$(sha256sum "$idjson" | awk '{print $1}')"

# 3. Cancel closes the walkthrough: the screen leaves it, and still nothing was copied.
rd_click 480 665
sleep 1
park
rd_shot b3-cancelled
rd_check "Cancel closed the walkthrough (the screen changed)" yes "$(px b2-clicked b3-cancelled)"
rd_check_eq "still nothing on the clipboard" "" "$(clip)"
rd_check_eq "still nothing in identity.json" "$before" "$(sha256sum "$idjson" | awk '{print $1}')"

alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

mkdir -p "${RD_EVIDENCE:-/tmp/identity-bang-silent-evidence}" && cp "$RD_WORK"/b*.png "${RD_EVIDENCE:-/tmp/identity-bang-silent-evidence}/" 2>/dev/null
kill "$silent_pid" 2>/dev/null
rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"
