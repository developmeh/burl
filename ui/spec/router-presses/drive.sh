#!/usr/bin/env bash
# The router window's presses, as a check (plan 1629 backlog; ROUTER-5 and ROUTER-8): Allow, Reject, Stop, Start
# and Remove link (with Cancel, and Stop instead), each pressed with xdotool in the real window on a private Xvfb
# against a real service. A phone (`phone`, built from the backend's own Serve::Client) leaves the waiting
# requests and reads what the router says to its key before and after each press, so a press is judged by what
# the router did, not by what the window drew. Every assertion has an absence control beside it.
#
# Environment (set by the derivation in ui/flake-module.nix):
#   UI     the burl-ui package: bin/.burl-router-wrapped is the window
#   BE     the burl-backend package: the router service and its CLI
#   PHONE  the phone tool's package
#   MESA   mesa, for software GL
#   OUT    where shots/ goes
#   ALWAYS_OK  non-empty: exit 0 whatever failed, so a failed run still leaves its evidence
#
# It prints `real-display pass: ALL OK` or `real-display pass: FAILURES` and exits 1 on the second, unless ALWAYS_OK.
#
# Where a button is: **read off the frame just drawn, never a constant**. The primary button is the one sky-blue
# region (the window's primary colour); the others are grey regions beside it or, for the key's own row, the last
# two grey regions in reading order. A layout change moves them and the pass follows. The only fixed positions
# are the two that open the page: the notebook's row and its Pairings button.
set -uo pipefail
mkdir -p "$OUT/shots"; shots="$OUT/shots"; t="$(mktemp -d)"
failed=0
fail() { echo "FAIL: $*"; failed=1; }
ok() { echo "ok  $*"; }
pids=()
kill_service() { for p in /proc/[0-9]*; do
  if [ -r "$p/environ" ] && tr '\0' '\n' < "$p/environ" 2>/dev/null | grep -qx "BURL_ROUTER_SOCKET=$t/r.sock"; then kill "$(basename "$p")" 2>/dev/null; fi; done; }
trap 'for p in "${pids[@]}"; do kill "$p" 2>/dev/null; done; kill_service' EXIT
export LD_LIBRARY_PATH="$MESA/lib" LIBGL_DRIVERS_PATH="$MESA/lib/dri" LIBGL_ALWAYS_SOFTWARE=1 LC_ALL=C
[ -z "${DISPLAY:-}" ] || { echo "refusing to run with a display already set: $DISPLAY"; exit 1; }
Xvfb -displayfd 3 -screen 0 1280x1024x24 +extension GLX +iglx 3>"$t/disp" >"$t/xvfb.log" 2>&1 &
pids+=($!)
for _ in $(seq 1 50); do [ -s "$t/disp" ] && break; sleep 0.2; done
[ -s "$t/disp" ] || { echo "FAIL: Xvfb never reported a display"; cat "$t/xvfb.log"; exit 1; }
export DISPLAY=":$(cat "$t/disp")"
echo "display $DISPLAY (private Xvfb)"
echo "load: $(cat /proc/loadavg) on $(nproc) cpus"
export HOME="$t/home" XDG_CONFIG_HOME="$t/cfg" XDG_STATE_HOME="$t/state" XDG_RUNTIME_DIR="$t/run" BURL_ROUTER_SOCKET="$t/r.sock"
unset SSH_AUTH_SOCK
mkdir -p "$HOME/.ssh" "$XDG_CONFIG_HOME" "$XDG_RUNTIME_DIR"; chmod 700 "$XDG_RUNTIME_DIR"
export PATH="$BE/bin:$PHONE/bin:$PATH"
for k in home phone1 phone2; do ssh-keygen -q -t ed25519 -N "" -C "$k" -f "$HOME/.ssh/${k}_ed25519" || { echo "keygen $k"; exit 1; }; done
phone setup "$HOME/.ssh/home_ed25519" || exit 1
for n in recipes garden; do burl-backend create "$t/$n.burl" >/dev/null || { echo "create $n"; exit 1; }; done
burl-backend router attach "$t/recipes.burl" >/dev/null; burl-backend router attach "$t/garden.burl" >/dev/null
burl-backend router --port=0 >"$t/service.log" 2>&1 &
for _ in $(seq 1 50); do [ -S "$t/r.sock" ] && break; sleep 0.2; done
[ -S "$t/r.sock" ] || { cat "$t/service.log"; echo "no service socket"; exit 1; }
export PORT="$(burl-backend router lan status | sed -n 's/^running service: [0-9.]*:\([0-9]*\).*/\1/p')"
[ -n "$PORT" ] || { echo "no port"; exit 1; }
echo "service on 127.0.0.1:$PORT"
echo 0 > "$t/n"
shot() { n=$(( $(cat "$t/n") + 1 )); echo $n > "$t/n"; f="$shots/$(printf %02d $n)-$1.png"; sleep 0.4; import -window root -crop "840x560+$wx+$wy" +repage "$f"; echo "$f"; }
# What ticks on the page, masked out of every comparison: the header's uptime strip, the code box, the request's
# countdown, and the detail line of each key row. That line says "last synced HH:MM today", and the phone's signed reads
# move it, so a minute rolling over between two frames changed it (the flake: "Cancel did not restore the page").
# A key row's detail sits at one of four heights, with or without a waiting request above the keys (measured:
# 270, 324 with no request, 414, 468 with one), so all four are masked; a key's name, its buttons and its state words on other lines still differ.
mask() { magick "$1" -fill black -draw "rectangle 270,40 840,64" -draw "rectangle 24,144 384,200" -draw "rectangle 24,0 840,4" -draw "rectangle 280,298 560,324" \
  -draw "rectangle 36,270 336,292" -draw "rectangle 36,324 336,346" -draw "rectangle 36,414 336,436" -draw "rectangle 36,468 336,490" "$2"; }
same() { mask "$1" "$t/ma.png"; mask "$2" "$t/mb.png"; [ "$(compare -metric AE -fuzz 0 "$t/ma.png" "$t/mb.png" null: 2>&1 | awk '{print $1}')" = 0 ]; }
click() { xdotool mousemove $((wx + $1)) $((wy + $2)); sleep 0.3; xdotool mousedown 1; sleep 0.15; xdotool mouseup 1; sleep 0.5; }

# --- Reading buttons off a frame ------------------------------------------------------------------------------
SKY='rgb(102,191,255)'; GREY='rgb(200,200,200)'
# The centre of each region of one flat colour of at least 400 pixels, as "x y", in reading order (top to bottom, then
# left to right). The window's own title bar (above y 30) and status bar (below y 535) are the same grey and are not buttons.
regions() { # <png> <colour>
  magick "$1" -fill red -opaque "$2" -fill black +opaque red \
    -define connected-components:verbose=true -define connected-components:area-threshold=400 -connected-components 4 null: 2>/dev/null |
    awk '$NF ~ /255,0,0/ { split($2, a, /[x+]/); y = a[4] + a[2] / 2; if (y > 30 && y < 535) printf "%d %d\n", a[3] + a[1] / 2, y }' | sort -n -k2,2 -k1,1
}
primary() { regions "$1" "$SKY" | head -1; }                       # Allow, or the dialog's Remove link
beside() { # <png> <n>: the n-th grey button to the right of the primary one, on its row (Reject; Stop instead, Cancel)
  local sx sy; read -r sx sy <<<"$(primary "$1")"; [ -n "${sx:-}" ] || return 0
  regions "$1" "$GREY" | awk -v sx="$sx" -v sy="$sy" '$1 > sx && $2 - sy < 6 && sy - $2 < 6' | sort -n -k1,1 | sed -n "${2}p"
}
key_toggle() { regions "$1" "$GREY" | tail -2 | head -1; }         # Stop / Start, on the key's row: the last two greys are its pair
key_remove() { regions "$1" "$GREY" | tail -1; }                   # Remove link...
press() { # <what> <x y read off a frame>
  local what="$1"; shift
  [ -n "$*" ] || { fail "$what: not found in the frame, so it was not pressed"; return 1; }
  click "$@"
}
roots() { phone roots recipes "$HOME/.ssh/$1_ed25519" 2>&1 | tail -1; }
expect_roots() { got="$(roots "$1")"; [ "$got" = "$2" ] && ok "$3: the router says \"$got\" to $1" || fail "$3: wanted \"$2\" for $1, got \"$got\""; }

"$UI/bin/.burl-router-wrapped" >"$t/window.log" 2>&1 &
wpid=$!; pids+=($wpid)
wid="$(xdotool search --sync --pid "$wpid" --name 'burl router' 2>/dev/null | head -1)"
[ -n "$wid" ] || { cat "$t/window.log"; echo "no window"; exit 1; }
geo="$(xdotool getwindowgeometry "$wid")"; echo "$geo" | grep -q "Geometry: 840x560" || { echo "FAIL geometry: $geo"; exit 1; }
pos="$(echo "$geo" | sed -n 's/.*Position: \([0-9-]*\),\([0-9-]*\).*/\1 \2/p')"; wx="${pos% *}"; wy="${pos#* }"
xdotool windowfocus "$wid" || { echo "FAIL focus"; exit 1; }
sleep 2.5

click 60 120; click 420 266       # select Recipes, open its page (the two fixed positions)
p0="$(shot page-empty)"
# The finder has to be able to say "nothing": a page with no request has no primary button.
[ -z "$(primary "$p0")" ] && ok "absence: the empty page has no primary button to find" || fail "the finder found a primary button on the empty page"

# --- Allow ---------------------------------------------------------------------------------------------------
expect_roots phone1 "401 unlinked" "before anything"
phone ask recipes "$HOME/.ssh/phone1_ed25519" pauls-pixel > "$t/ask1.log" 2>&1 &
sleep 4
p1="$(shot request-waiting)"
same "$p0" "$p1" && fail "a waiting request did not appear on the page" || ok "a waiting request appeared on the page"
grep -q "^asked" "$t/ask1.log" && ok "the phone's request is waiting at the router" || fail "the phone never asked: $(cat "$t/ask1.log")"
sleep 1.5; p1b="$(shot request-waiting-after-hold)"
same "$p1" "$p1b" && ok "absence: the waiting request holds with no press" || fail "the request page changed with no press"
expect_roots phone1 "401 unlinked" "absence: nothing allowed yet"
press "Allow" $(primary "$p1")
sleep 4
p2="$(shot after-allow)"
same "$p1" "$p2" && fail "Allow changed nothing on the page" || ok "Allow changed the page (the request is gone, the key is listed)"
grep -q "^accepted" "$t/ask1.log" && ok "the phone read \"accepted\"" || fail "the phone did not read accepted: $(cat "$t/ask1.log")"
expect_roots phone1 "200" "after Allow"
sleep 2.5; p2="$(shot after-allow-and-read)"
# The mask has to hide a changed "last synced" line and nothing else: a copy of this frame with that line painted over
# is the same frame (the minute rolling over), and a copy with the Stop button painted over is not (a real change).
magick "$p2" -fill white -draw "rectangle 38,272 230,290" "$t/minute.png"
same "$p2" "$t/minute.png" && ok "control: a changed last-synced line is not a difference" || fail "control: the mask did not hide a changed last-synced line"
magick "$p2" -fill white -draw "rectangle 566,258 666,280" "$t/button.png"
same "$p2" "$t/button.png" && fail "control: a changed button was not seen as a difference" || ok "control: a changed button is a difference"

# --- Stop and Start ------------------------------------------------------------------------------------------
press "Stop" $(key_toggle "$p2")
sleep 3
p3="$(shot after-stop)"
same "$p2" "$p3" && fail "Stop changed nothing on the page" || ok "Stop changed the page (the key reads stopped)"
expect_roots phone1 "403 stopped" "after Stop"
sleep 1.5; p3b="$(shot stopped-after-hold)"
same "$p3" "$p3b" && ok "absence: the stopped page holds with no press" || fail "the stopped page changed with no press"
press "Start" $(key_toggle "$p3")
sleep 3
p4="$(shot after-start)"
same "$p3" "$p4" && fail "Start changed nothing" || ok "Start changed the page"
same "$p2" "$p4" && ok "the page after Start is the page after Allow" || fail "Start did not restore the page"
expect_roots phone1 "200" "after Start"

# --- Remove link: Cancel, then Remove link -------------------------------------------------------------------------
press "Remove link..." $(key_remove "$p4")
p5="$(shot remove-dialog)"
same "$p4" "$p5" && fail "Remove link... opened nothing" || ok "Remove link... opened the confirmation"
# The dialog's buttons, read off the frame above: Remove link is its one primary, Stop instead and Cancel follow it.
press "Cancel" $(beside "$p5" 2)
p6="$(shot after-cancel)"
same "$p4" "$p6" && ok "Cancel closed the confirmation and left the page as it was" || fail "Cancel did not restore the page"
expect_roots phone1 "200" "absence: Cancel removed nothing"
press "Remove link..." $(key_remove "$p4")
p5b="$(shot remove-dialog-again)"
press "Remove link" $(primary "$p5b")
sleep 3
p7="$(shot after-remove)"
same "$p4" "$p7" && fail "Remove link changed nothing" || ok "Remove link changed the page (the key is gone)"
expect_roots phone1 "401 unlinked" "after Remove link"

# --- Remove link: Stop instead -------------------------------------------------------------------------------------
phone ask recipes "$HOME/.ssh/phone1_ed25519" pauls-pixel > "$t/ask1b.log" 2>&1 &
sleep 4
p7b="$(shot request-waiting-again)"
press "Allow (again)" $(primary "$p7b")
sleep 4
expect_roots phone1 "200" "after Allow again"
p7c="$(shot after-allow-again)"
press "Remove link..." $(key_remove "$p7c")
p8="$(shot remove-dialog-2)"
press "Stop instead" $(beside "$p8" 1)
sleep 3
expect_roots phone1 "403 stopped" "after Stop instead"
p9="$(shot after-stop-instead)"
same "$p8" "$p9" && fail "Stop instead changed nothing" || ok "Stop instead closed the confirmation and stopped the key"

# --- Reject --------------------------------------------------------------------------------------------------------
p10="$(shot before-reject)"
phone ask recipes "$HOME/.ssh/phone2_ed25519" tablet > "$t/ask2.log" 2>&1 &
sleep 4
p11="$(shot second-request)"
same "$p10" "$p11" && fail "the second request did not appear" || ok "a second request appeared"
press "Reject" $(beside "$p11" 1)
sleep 3
p12="$(shot after-reject)"
same "$p11" "$p12" && fail "Reject changed nothing" || ok "Reject changed the page (the request is gone)"
grep -q "^refused" "$t/ask2.log" && ok "the phone read the answer \"refused\" (its wording is the phone's)" || fail "the phone did not read refused: $(cat "$t/ask2.log")"
expect_roots phone2 "401 unlinked" "after Reject"
kill -0 "$wpid" 2>/dev/null && ok "the window is still running" || fail "the window died"
echo "shots in $shots"
if [ "$failed" = 0 ]; then echo "real-display pass: ALL OK"; else echo "real-display pass: FAILURES"; [ -n "${ALWAYS_OK:-}" ] || exit 1; fi
exit 0
