#!/usr/bin/env bash
# The router window's presses, as a check (plan 1629 backlog; ROUTER-5 and ROUTER-8): Allow, Reject, Stop, Start
# and Revoke key (with Cancel, and Stop instead), each pressed with xdotool in the real window on a private Xvfb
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
for _ in $(seq 1 150); do [ -s "$t/disp" ] && break; sleep 0.2; done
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
phone seed "$t/recipes.burl" Seed >/dev/null || { echo "seed"; exit 1; }
burl-backend router attach "$t/recipes.burl" >/dev/null; burl-backend router attach "$t/garden.burl" >/dev/null
burl-backend router --port=0 >"$t/service.log" 2>&1 &
for _ in $(seq 1 150); do [ -S "$t/r.sock" ] && break; sleep 0.2; done
[ -S "$t/r.sock" ] || { cat "$t/service.log"; echo "no service socket"; exit 1; }
export PORT=""
for _ in $(seq 1 60); do
  PORT="$(burl-backend router lan status 2>/dev/null | sed -n 's/^running service: [0-9.]*:\([0-9]*\).*/\1/p')"; [ -n "$PORT" ] && break; sleep 0.5
done
export PORT
[ -n "$PORT" ] || { echo "no port"; exit 1; }
echo "service on 127.0.0.1:$PORT"
echo 0 > "$t/n"
shot() { n=$(( $(cat "$t/n") + 1 )); echo $n > "$t/n"; f="$shots/$(printf %02d $n)-$1.png"; sleep 0.4; import -window root -crop "840x560+$wx+$wy" +repage "$f"; echo "$f"; }
# What ticks on the page, masked out of every comparison: the header's uptime strip, the code box's left part (the
# code, its step and the time it keeps showing; its buttons on the right are not masked, so Show a code, Copy and Hide
# still differ), the request's countdown, and the detail line of each key row. That line says "last synced HH:MM
# today", and the phone's signed reads move it, so a minute rolling over between two frames changed it (the flake:
# "Cancel did not restore the page"). A key row's detail sits at one of four heights, with or without a waiting request
# above the keys: 270, 324 with no request, 414, 468 with one, and 30 lower while a code shows with this router's words
# under it (plan 2583, PF3), so all eight are masked, and the countdown at both of its heights; a key's name, its
# buttons and its state words on other lines still differ.
mask() { magick "$1" -fill black -draw "rectangle 270,40 840,64" -draw "rectangle 24,144 282,208" -draw "rectangle 24,0 840,4" \
  -draw "rectangle 280,298 560,324" -draw "rectangle 280,328 560,358" \
  -draw "rectangle 36,270 336,292" -draw "rectangle 36,324 336,346" -draw "rectangle 36,414 336,436" -draw "rectangle 36,468 336,490" \
  -draw "rectangle 36,300 336,322" -draw "rectangle 36,354 336,376" -draw "rectangle 36,444 336,466" -draw "rectangle 36,498 336,520" "$2"; }
same() { mask "$1" "$t/ma.png"; mask "$2" "$t/mb.png"; [ "$(compare -metric AE -fuzz 0 "$t/ma.png" "$t/mb.png" null: 2>&1 | awk '{print $1}')" = 0 ]; }
# The window acts on a press it sees in a frame, and a box under load draws a frame in a second or more: a press and release inside
# one frame is no press. So the button is held 2.5 s, and a step that expects a change re-clicks once every 10 s it sees none
# (`$t/pending`, written by `press`; a press that was seen is never repeated, because the change ends the wait).
click() { xdotool mousemove $((wx + $1)) $((wy + $2)); sleep 0.3; xdotool mousedown 1; sleep 2.5; xdotool mouseup 1; sleep 0.5; }

# --- Reading buttons off a frame ------------------------------------------------------------------------------
SKY='rgb(102,191,255)'; GREY='rgb(200,200,200)'
# The centre of each region of one flat colour of at least 400 pixels, as "x y", in reading order (top to bottom, then
# left to right). The window's own title bar (above y 30) and status bar (below y 535) are the same grey and are not buttons.
regions() { # <png> <colour>
  magick "$1" -fill red -opaque "$2" -fill black +opaque red \
    -define connected-components:verbose=true -define connected-components:area-threshold=400 -connected-components 4 null: 2>/dev/null |
    awk '$NF ~ /255,0,0/ { split($2, a, /[x+]/); y = a[4] + a[2] / 2; if (y > 30 && y < 535) printf "%d %d\n", a[3] + a[1] / 2, y }' | sort -n -k2,2 -k1,1
}
primary() { regions "$1" "$SKY" | head -1; }                       # Allow, Show a code, or the dialog's Revoke key
code_hide() { regions "$1" "$GREY" | awk '$1 > 24 && $1 < 384 && $2 > 144 && $2 < 212' | tail -1; }  # Hide: the code box's lower grey
beside() { # <png> <n>: the n-th grey button to the right of the primary one, on its row (Reject; Stop instead, Cancel)
  local sx sy; read -r sx sy <<<"$(primary "$1")"; [ -n "${sx:-}" ] || return 0
  regions "$1" "$GREY" | awk -v sx="$sx" -v sy="$sy" '$1 > sx && $2 - sy < 6 && sy - $2 < 6' | sort -n -k1,1 | sed -n "${2}p"
}
key_toggle() { regions "$1" "$GREY" | tail -2 | head -1; }         # Stop / Start, on the key's row: the last two greys are its pair
key_remove() { regions "$1" "$GREY" | tail -1; }                   # Revoke key...
# The notice that a code was used: its two buttons are the lowest greys in their columns under the code.
end_access() { regions "$1" "$GREY" | awk '$1 > 60 && $1 < 126 && $2 > 230' | tail -1; }
was_me() { regions "$1" "$GREY" | awk '$1 > 180 && $1 < 246 && $2 > 230' | tail -1; }
press() { # <what> <x y read off a frame>
  local what="$1"; shift
  [ -n "$*" ] || { fail "$what: not found in the frame, so it was not pressed"; return 1; }
  echo "$*" > "$t/pending"; echo $((SECONDS + 10)) > "$t/reclick_at"; click "$@"
}
roots() { phone roots recipes "$HOME/.ssh/$1_ed25519" 2>&1 | tail -1; }
expect_roots() { got="$(roots "$1")"; await_roots "$1" "$2"; got="$(roots "$1")"; [ "$got" = "$2" ] && ok "$3: the router says \"$got\" to $1" || fail "$3: wanted \"$2\" for $1, got \"$got\""; }
# --- Waiting on the condition, never on the clock ------------------------------------------------------------------
# A box under load draws a frame in seconds and answers a request later than a fixed sleep allows, so nothing here
# sleeps and then looks: each wait polls for the thing it needs, up to AWAIT_S seconds (30), and a step that needs a
# change in the frame waits for the change and then for the frame to stop moving. The holds that remain are the
# absence controls, which are a wait on purpose.
AWAIT_S="${AWAIT_S:-30}"
await() { local until=$((SECONDS + AWAIT_S)); until "$@" 2>/dev/null; do [ "$SECONDS" -ge "$until" ] && return 1; sleep 0.5; done; }
snap() { import -window root -crop "840x560+$wx+$wy" +repage "$1"; }
# The window refreshes its list every couple of seconds, so a frame is settled when it is the same 2.5 s later.
settle() { # <name>: a frame that has stopped moving, saved as the next shot
  local until=$((SECONDS + AWAIT_S)); snap "$t/s0.png"
  while :; do sleep 2.5; snap "$t/s1.png"; same "$t/s0.png" "$t/s1.png" && break; [ "$SECONDS" -ge "$until" ] && break; cp "$t/s1.png" "$t/s0.png"; done
  shot "$1"
}
reclick() { # press the pending click again when ten seconds have gone by with no change
  [ -s "$t/pending" ] || return 0
  [ "$SECONDS" -ge "$(cat "$t/reclick_at" 2>/dev/null || echo 0)" ] || return 0
  echo $((SECONDS + 10)) > "$t/reclick_at"
  echo "retry: nothing changed for 10 s, clicking again" >&2
  click $(cat "$t/pending")
}
moved() { # <ref.png> <name>: waits for a frame unlike <ref>, then for it to settle; the shot, or the last frame at the bound
  local until=$((SECONDS + AWAIT_S))
  while :; do snap "$t/m.png"; same "$1" "$t/m.png" || break; [ "$SECONDS" -ge "$until" ] && break; reclick; sleep 0.5; done
  : > "$t/pending"
  settle "$2"
}
back_to() { # <ref.png> <name>: waits for a frame like <ref> (a confirmation closing)
  local until=$((SECONDS + AWAIT_S))
  while :; do snap "$t/m.png"; same "$1" "$t/m.png" && break; [ "$SECONDS" -ge "$until" ] && break; reclick; sleep 0.5; done
  : > "$t/pending"
  settle "$2"
}
pressed() { # <command...>: waits until it holds, pressing the pending click again as `moved` does
  local until=$((SECONDS + AWAIT_S)) held=1
  while :; do "$@" 2>/dev/null && { held=0; break; }; [ "$SECONDS" -ge "$until" ] && break; reclick; sleep 0.5; done
  : > "$t/pending"
  return $held
}
await_roots() { await bash -c '[ "$(phone roots recipes "$HOME/.ssh/$0_ed25519" 2>&1 | tail -1)" = "$1" ]' "$1" "$2"; }
await_boot() { local until=$((SECONDS + AWAIT_S)); while :; do snap "$t/boot.png"; [ -n "$(regions "$t/boot.png" "$GREY")" ] && return 0; [ "$SECONDS" -ge "$until" ] && return 1; sleep 0.5; done; }

# --- When the window is gone or stops answering ----------------------------------------------------------------
# Two full checks (batches AX and AZ) lost the window mid-pass and the log could not say why: every press then read "not
# found in the frame" and the last line said only "the window died". So when the pass fails, or the window is gone, this says
# what kind of failure it was and keeps the evidence a person needs: died (exit status or signal), hung (alive and not
# drawing), a blank frame, or alive (the failure is elsewhere); the window's last 40 lines of stdout and stderr; the GL
# driver lines it logged; and the last screenshot, copied to $OUT. It only prints: it changes no pass or fail. The same
# report, for the main window, is `window_report` in perf/ui.sh.
window_report() { # <window log>
  local log="$1" st="" state="" c0="" c1="" kind="" detail="" last="" facts="" gl=""
  echo "--- window report (pid $wpid)"
  if kill -0 "$wpid" 2>/dev/null; then
    state="$(awk '{print $3}' "/proc/$wpid/stat" 2>/dev/null)"
    c0="$(awk '{print $14 + $15}' "/proc/$wpid/stat" 2>/dev/null)"; sleep 3
    c1="$(awk '{print $14 + $15}' "/proc/$wpid/stat" 2>/dev/null)"
    case "$state" in
      T|D|Z) kind=hung; detail="alive but in process state $state" ;;
      *) if [ -n "$c0" ] && [ "$c0" = "$c1" ]; then kind=hung; detail="alive, and it used no CPU in 3 s (a drawing window redraws every couple of seconds)"
         else kind=alive; detail="running and using CPU: the window did not die, so the failure is in what was pressed or read"; fi ;;
    esac
  else
    wait "$wpid" 2>/dev/null; st=$?
    if [ "$st" = 127 ]; then kind=died; detail="gone, and its exit status could not be read"
    elif [ "$st" -gt 128 ]; then kind=died; detail="killed by signal $((st - 128)) ($(kill -l $((st - 128))))"
    else kind=died; detail="exited with status $st"; fi
  fi
  last="$(ls -t "$shots"/*.png 2>/dev/null | head -1)"
  if [ -n "$last" ]; then
    facts="$(magick identify -format 'size=%wx%h mean=%[fx:mean] stddev=%[fx:standard_deviation]' "$last" 2>&1)"
    if [ "$kind" = alive ]; then case "$facts" in *"stddev=0") kind="blank frame"; detail="alive, and its last frame is one flat colour" ;; esac; fi
  fi
  echo "verdict: $kind -- $detail"
  echo "last shot: ${last:-none taken} ${facts:+($facts)}"
  if [ -n "$last" ] && cp "$last" "$OUT/window-last-shot.png" 2>/dev/null; then echo "  kept as $OUT/window-last-shot.png"; fi
  # A shot taken after the window went is a blank capture of the empty screen, so the last one that shows something is kept too.
  for f in $(ls -t "$shots"/*.png 2>/dev/null); do
    case "$(magick identify -format '%[fx:standard_deviation]' "$f" 2>/dev/null)" in 0|"") continue ;; esac
    echo "last shot that is not blank: $f"; cp "$f" "$OUT/window-last-nonblank-shot.png" 2>/dev/null && echo "  kept as $OUT/window-last-nonblank-shot.png"; break
  done
  gl="$(grep -E 'OpenGL|> (Vendor|Renderer|Version)|[Mm]esa|llvmpipe|libgallium' "$log" 2>/dev/null | head -8)"
  echo "GL driver lines the window logged:"
  if [ -n "$gl" ]; then echo "$gl" | sed 's/^/  /'; else echo "  (none: it logged no driver line)"; fi
  echo "window log, last 40 lines (stdout and stderr):"
  tail -40 "$log" 2>/dev/null | sed 's/^/  | /'
  echo "--- end of window report"
}

"$UI/bin/.burl-router-wrapped" >"$t/window.log" 2>&1 &
wpid=$!; pids+=($wpid)
wid="$(xdotool search --sync --pid "$wpid" --name 'burl router' 2>/dev/null | head -1)"
[ -n "$wid" ] || { cat "$t/window.log"; echo "no window"; window_report "$t/window.log"; exit 1; }
geo="$(xdotool getwindowgeometry "$wid")"; echo "$geo" | grep -q "Geometry: 840x560" || { echo "FAIL geometry: $geo"; exit 1; }
pos="$(echo "$geo" | sed -n 's/.*Position: \([0-9-]*\),\([0-9-]*\).*/\1 \2/p')"; wx="${pos% *}"; wy="${pos#* }"
# A test hook, to prove the focus waits for the map (burl-router-presses-latemap): PRESSES_TEST_LATEMAP=<seconds> unmaps
# the window here and maps it again that many seconds later, which is what a loaded X server does to a new window. Unset,
# nothing happens.
if [ -n "${PRESSES_TEST_LATEMAP:-}" ]; then
  echo "test hook: unmapping the window for ${PRESSES_TEST_LATEMAP} s before the focus"
  xdotool windowunmap --sync "$wid"; (sleep "$PRESSES_TEST_LATEMAP"; xdotool windowmap "$wid") &
fi
# The focus waits for the window to be viewable: `search --sync` returns once the window exists, which on a loaded X
# server can be before it is mapped, and XSetInputFocus on an unmapped window is BadMatch (s27, load 30: "BadMatch
# (X_SetInputFocus) ... FAIL focus"). So: until `search --onlyvisible` lists it, then the focus, retried, all inside one
# deadline. A window that never becomes viewable, or never takes the focus, still fails, and says which.
focus_when_viewable() {
  local deadline=$((SECONDS + ${FOCUS_DEADLINE_S:-30}))
  until xdotool search --onlyvisible --pid "$wpid" --name 'burl router' 2>/dev/null | grep -qx "$wid"; do
    [ "$SECONDS" -lt "$deadline" ] || { echo "FAIL focus: the window was never viewable in ${FOCUS_DEADLINE_S:-30} s"; return 1; }
    sleep 0.1
  done
  until xdotool windowfocus "$wid" 2>/dev/null; do
    [ "$SECONDS" -lt "$deadline" ] || { echo "FAIL focus: the viewable window would not take the focus in ${FOCUS_DEADLINE_S:-30} s"; return 1; }
    sleep 0.1
  done
}
focus_when_viewable || exit 1
await_boot || { echo "FAIL: the window never drew its list"; window_report "$t/window.log"; exit 1; }
if [ -n "${PRESSES_TEST_LATEMAP:-}" ]; then echo "test hook: the late-mapped window took the focus and drew its list; stopping here"; exit 0; fi

# What the router service answers about recipes, as one JSON line, read by the phone tool over the control socket.
ctl() { phone control "$1" recipes 2>&1 | tail -1; }
ctl_has() { ctl "$1" | grep -qF -- "$2"; }
expect_ctl() { await ctl_has "$1" "$2" && ok "$3: $1 says $2" || fail "$3: wanted $2 from $1, got \"$(ctl "$1")\""; }
# A code shows for 5 minutes (plan 2583, PF1). The phone tool's own reads show it again each time; a section that
# presses for a while with no phone read first starts the 5 minutes over, so the page keeps one layout throughout.
keep_showing() { ctl show-code >/dev/null; }

click 60 120; click 420 266       # select Recipes, open its page (the two fixed positions)
c0="$(settle page-no-code)"
# A test hook, to prove the window report: PRESSES_TEST_KILL=<signal name> sends that signal to the window here, and the run
# then has to say what happened to it (burl-router-presses-windowdeath). Unset, nothing happens.
if [ -n "${PRESSES_TEST_KILL:-}" ]; then echo "test hook: sending SIG$PRESSES_TEST_KILL to the window"; kill -"$PRESSES_TEST_KILL" "$wpid"; sleep 1; fi

# --- Sign this computer's key (plan 2745, HK6e; frame F7b) --------------------------------------------------------
# The service reads home's root for recipes and holds no statement for its host key yet, so the page opens with the
# Sign band under the address line, and everything below it 60 px lower. The press signs with home's key file (no
# agent here), off the window's frame, through the call `router sign-key` makes, and is judged by what the service
# then says. The page is then left and opened again: a notebook that holds a statement draws no band, so every step
# after this one runs at the layout the masks above were measured on, and that is asserted by name first.
sign_button() { regions "$1" "$GREY" | awk '$1 < 230 && $2 > 146 && $2 < 162' | head -1; }   # the band's button, 24,140 188x28
key_down() { xdotool keydown "$1"; sleep 2.5; xdotool keyup "$1"; sleep 0.5; }   # held for the reason click holds the mouse
listed_not_signed() { burl-backend router list 2>&1 | grep -qF "key not signed"; }
ctl_has statement-ask '"held":false' && ok "absence: opening the page signed nothing: statement-ask says held:false" \
  || fail "the key was signed before any press: $(ctl statement-ask)"
listed_not_signed && ok "before Sign: router list says the key is not signed" || fail "router list did not say the key is not signed"
[ -n "$(sign_button "$c0")" ] && ok "the page draws Sign this computer's key" || fail "no Sign button where the band draws it"
sleep 5
ctl_has statement-ask '"held":false' && ok "absence: two of the page's readings later, still held:false" \
  || fail "the page's readings signed the key: $(ctl statement-ask)"
press "Sign this computer's key" $(sign_button "$c0")
g1="$(moved "$c0" sign-signed)"
same "$c0" "$g1" && fail "Sign changed nothing on the page" || ok "Sign changed the page"
expect_ctl statement-ask '"held":true' "after Sign"
# The press can settle on "Signing..." when the key is slow; the frame that counts is the one drawn once it is held.
g1="$(settle sign-signed-held)"
await bash -c '! burl-backend router list 2>&1 | grep -qF "key not signed"' \
  && ok "after Sign: router list no longer says the key is not signed" || fail "router list still says the key is not signed"
[ -z "$(sign_button "$g1")" ] && ok "after Sign: the band has no button" || fail "after Sign the band still draws its button"
key_down Escape
g2="$(moved "$g1" list-after-sign)"
click 420 266                     # open Recipes' page again (the second fixed position; Recipes is still selected)
c0="$(moved "$g2" page-reopened)"
# No band: Show a code, the page's one sky-blue button, sits where it did before the band (code box at 144, button
# centre 176), not 60 or 30 px lower, and there is no Sign button. A drift fails here by name.
read -r _ show_y <<<"$(primary "$c0")"
[ -n "${show_y:-}" ] && [ "$show_y" -ge 170 ] && [ "$show_y" -le 182 ] && [ -z "$(sign_button "$c0")" ] \
  && ok "reopened with a statement held: no band, Show a code at y $show_y" \
  || { fail "the reopened page still draws a band (Show a code at y ${show_y:-none}); the masks below would drift"; }

# --- Show a code and Hide (plan 2583, PF3) ----------------------------------------------------------------------
# Opening the page shows no code, and the window's reading every 2 seconds never starts one: only the button does.
# Each press is judged by what the service then says, not by what was drawn.
ctl_has code-state '"showing":false' && ok "absence: opening the page shows no code" || fail "a code shows after only opening the page: $(ctl code-state)"
sleep 5
ctl_has code-state '"showing":false' && ok "absence: two of the page's readings later, still no code" || fail "the page's readings showed a code: $(ctl code-state)"
press "Show a code" $(primary "$c0")
c1="$(moved "$c0" code-showing)"
same "$c0" "$c1" && fail "Show a code changed nothing on the page" || ok "Show a code changed the page (the code, Copy and Hide)"
expect_ctl code-state '"showing":true' "after Show a code"
press "Hide" $(code_hide "$c1")
c2="$(moved "$c1" after-hide)"
same "$c1" "$c2" && fail "Hide changed nothing on the page" || ok "Hide changed the page (Show a code again)"
expect_ctl code-state '"showing":false' "after Hide"

# The rest presses with a code showing, as a person pairing does.
keep_showing
p0="$(moved "$c2" page-empty)"
# The finder has to be able to say "nothing": a page with a code showing and no request has no primary button.
[ -z "$(primary "$p0")" ] && ok "absence: the empty page has no primary button to find" || fail "the finder found a primary button on the empty page"

# --- Allow ---------------------------------------------------------------------------------------------------
expect_roots phone1 "401 unlinked" "before anything"
phone ask recipes "$HOME/.ssh/phone1_ed25519" pauls-pixel > "$t/ask1.log" 2>&1 &
await grep -q "^asked" "$t/ask1.log"
p1="$(moved "$p0" request-waiting)"
same "$p0" "$p1" && fail "a waiting request did not appear on the page" || ok "a waiting request appeared on the page"
grep -q "^asked" "$t/ask1.log" && ok "the phone's request is waiting at the router" || fail "the phone never asked: $(cat "$t/ask1.log")"
sleep 1.5; p1b="$(shot request-waiting-after-hold)"
same "$p1" "$p1b" && ok "absence: the waiting request holds with no press" || fail "the request page changed with no press"
expect_roots phone1 "401 unlinked" "absence: nothing allowed yet"
press "Allow" $(primary "$p1")
p2="$(moved "$p1" after-allow)"
same "$p1" "$p2" && fail "Allow changed nothing on the page" || ok "Allow changed the page (the request is gone, the key is listed)"
await grep -q "^accepted" "$t/ask1.log" && ok "the phone read \"accepted\"" || fail "the phone did not read accepted: $(cat "$t/ask1.log")"
expect_roots phone1 "200" "after Allow"
p2="$(settle after-allow-and-read)"
# The mask has to hide a changed "last synced" line and nothing else: a copy of this frame with that line painted over
# is the same frame (the minute rolling over; the key's row is under the notice that a code was used), and a copy with the Stop button painted over is not (a real change).
magick "$p2" -fill white -draw "rectangle 38,446 230,464" "$t/minute.png"
same "$p2" "$t/minute.png" && ok "control: a changed last-synced line is not a difference" || fail "control: the mask did not hide a changed last-synced line"
magick "$p2" -fill white -draw "rectangle 566,434 666,456" "$t/button.png"
same "$p2" "$t/button.png" && fail "control: a changed button was not seen as a difference" || ok "control: a changed button is a difference"

# --- Stop and Start ------------------------------------------------------------------------------------------
press "Stop" $(key_toggle "$p2")
p3="$(moved "$p2" after-stop)"
same "$p2" "$p3" && fail "Stop changed nothing on the page" || ok "Stop changed the page (the key reads stopped)"
expect_roots phone1 "403 stopped" "after Stop"
sleep 1.5; p3b="$(shot stopped-after-hold)"
same "$p3" "$p3b" && ok "absence: the stopped page holds with no press" || fail "the stopped page changed with no press"
press "Start" $(key_toggle "$p3")
p4="$(moved "$p3" after-start)"
same "$p3" "$p4" && fail "Start changed nothing" || ok "Start changed the page"
same "$p2" "$p4" && ok "the page after Start is the page after Allow" || fail "Start did not restore the page"
expect_roots phone1 "200" "after Start"

# --- Revoke key: Stop instead -------------------------------------------------------------------------------------
# Before the revocation, because an ended key can never link again: Stop instead is the reversible way out, and the
# key is let back with Start, so the Cancel and Revoke key presses below still find phone1 linked.
press "Revoke key..." $(key_remove "$p4")
p4a="$(moved "$p4" remove-dialog-2)"
press "Stop instead" $(beside "$p4a" 1)
expect_roots phone1 "403 stopped" "after Stop instead"
p4b="$(moved "$p4a" after-stop-instead)"
same "$p4a" "$p4b" && fail "Stop instead changed nothing" || ok "Stop instead closed the confirmation and stopped the key"
press "Start" $(key_toggle "$p4b")
p4c="$(moved "$p4b" after-start-instead)"
same "$p4" "$p4c" && ok "Start let the key back: the page is the page after Start" || fail "Start did not restore the page after Stop instead"
expect_roots phone1 "200" "after Start, following Stop instead"

# --- Revoke key: Cancel, then Revoke key -------------------------------------------------------------------------
press "Revoke key..." $(key_remove "$p4")
p5="$(moved "$p4" remove-dialog)"
same "$p4" "$p5" && fail "Revoke key... opened nothing" || ok "Revoke key... opened the confirmation"
# The dialog's buttons, read off the frame above: Revoke key is its one primary, Stop instead and Cancel follow it.
press "Cancel" $(beside "$p5" 2)
p6="$(back_to "$p4" after-cancel)"
same "$p4" "$p6" && ok "Cancel closed the confirmation and left the page as it was" || fail "Cancel did not restore the page"
expect_roots phone1 "200" "absence: Cancel removed nothing"
press "Revoke key..." $(key_remove "$p4")
p5b="$(moved "$p4" remove-dialog-again)"
press "Revoke key" $(primary "$p5b")
p7="$(moved "$p5b" after-remove)"
same "$p4" "$p7" && fail "Revoke key changed nothing" || ok "Revoke key changed the page (the key is gone)"
expect_roots phone1 "401 unlinked" "after Revoke key"

# --- Reject --------------------------------------------------------------------------------------------------------
p10="$(settle before-reject)"
phone ask recipes "$HOME/.ssh/phone2_ed25519" tablet > "$t/ask2.log" 2>&1 &
await grep -q "^asked" "$t/ask2.log"
p11="$(moved "$p10" second-request)"
same "$p10" "$p11" && fail "the second request did not appear" || ok "a second request appeared"
press "Reject" $(beside "$p11" 1)
p12="$(moved "$p11" after-reject)"
same "$p11" "$p12" && fail "Reject changed nothing" || ok "Reject changed the page (the request is gone)"
await grep -q "^refused" "$t/ask2.log" && ok "the phone read the answer \"refused\" (its wording is the phone's)" || fail "the phone did not read refused: $(cat "$t/ask2.log")"
expect_roots phone2 "401 unlinked" "after Reject"

# --- It was me: the notice that a code was used goes, and the code goes on -----------------------------------------
# Both requests were uses of the code, which the page says until it is answered. `phone roots` types the code too, which is
# a line of its own when that address has no other: so this comes after the last of those.
p12="$(settle before-was-me)"
expect_ctl code-uses '"kind":"asked_to_link"' "the phones' requests are uses of the code"
press "It was me" $(was_me "$p12")
p13="$(moved "$p12" after-was-me)"
expect_ctl code-uses '"lines":[]' "after It was me"
[ -z "$(was_me "$p13")" ] && ok "It was me took the notice off the page" || fail "the notice is still on the page after It was me"
ctl_has code-state '"showing":true' && ok "after It was me the code still shows" || fail "It was me ended the code: $(ctl code-state)"

# --- A browser's sign-in: Allow, then Sign out (plan 2583, PF5) ----------------------------------------------------
# A browser (`phone browser`, against this check's own service on 127.0.0.1) types the code and waits; it reads nothing
# until Allow, reads after it, and stops reading at once on Sign out. Each press is judged by what the browser can read.
# No key is linked any more, so the browsers' Sign out is the page's last grey button, once the page is scrolled to its end:
# the notice that a code was used takes room above it. Each read is one more use, so the notice counts up while the browser
# reads, and a changed frame says nothing about a press here: the steps wait for what the press does.
card_gone() { snap "$t/m.png"; [ -z "$(primary "$t/m.png")" ]; }
buttons() { regions "$1" "$GREY" | wc -l; }
to_end() { xdotool mousemove $((wx + 420)) $((wy + 400)); for _ in 1 2 3 4 5 6 7 8; do xdotool click 5; sleep 0.3; done; sleep 1; }
b0="$(settle before-browser)"
phone browser recipes > "$t/browser.log" 2>&1 &
pids+=($!)
await grep -q "^waiting" "$t/browser.log" || fail "the browser never signed in: $(cat "$t/browser.log")"
b1="$(moved "$b0" browser-waiting)"
same "$b0" "$b1" && fail "a browser's sign-in did not appear on the page" || ok "a browser's sign-in appeared on the page"
grep -q "^read 401" "$t/browser.log" && ok "absence: the waiting browser reads nothing (401)" || fail "the waiting browser read: $(cat "$t/browser.log")"
sleep 1.5; b1b="$(shot browser-waiting-after-hold)"
same "$b1" "$b1b" && ok "absence: the browser's card holds with no press" || fail "the browser's card changed with no press"
grep -q "^allowed" "$t/browser.log" && fail "the browser reads before Allow" || ok "absence: no read before Allow"
press "Allow (browser)" $(primary "$b1")
pressed card_gone && ok "Allow took the browser's card off the page" || fail "the browser's card is still there after Allow"
await grep -q "^allowed" "$t/browser.log" && ok "after Allow the browser reads" || fail "the browser did not read after Allow: $(cat "$t/browser.log")"
grep -q "^signed out" "$t/browser.log" && fail "the browser stopped reading with no Sign out" || ok "absence: still reading before Sign out"
to_end
b2="$(shot browser-allowed)"
press "Sign out" $(regions "$b2" "$GREY" | awk '$1 > 700 && $2 > 230' | tail -1)
pressed grep -q "^signed out 401" "$t/browser.log" && ok "after Sign out the browser reads nothing (401)" || fail "the browser still reads after Sign out: $(cat "$t/browser.log")"
b3="$(settle browser-signed-out)"
[ "$(buttons "$b3")" -lt "$(buttons "$b2")" ] && ok "Sign out took the browser off the page" || fail "the page has as many buttons after Sign out"
# --- End access: the notice's other button ends the code ------------------------------------------------------------
expect_ctl code-uses '"kind":"fetched"' "the browser's reads are uses of the code"
ctl_has code-state '"showing":true' && ok "before End access the code shows" || fail "no code shows before End access: $(ctl code-state)"
press "End access" $(end_access "$b3")
b4="$(moved "$b3" access-ended)"
expect_ctl code-state '"showing":false' "after End access"
expect_ctl code-uses '"lines":[]' "after End access"
[ -z "$(end_access "$b4")" ] && ok "End access took the notice off the page" || fail "the notice is still on the page after End access"
# A browser's sign-in uses up its code, and the pushes below ask for the code that shows. In the same 30-second step
# that is still the browser's, so the next section starts once another one shows.
browser_code="$(sed -n 's/^code //p' "$t/browser.log")"
new_code_shows() { local shown; shown="$(ctl show-code | sed -n 's/.*"code":"\([0-9]*\)".*/\1/p')"; [ -n "$shown" ] && [ "$shown" != "$browser_code" ]; }
AWAIT_S=35 await new_code_shows && ok "a code the browser did not use shows" || fail "no new code showed within 35 s of the browser's sign-out: $(ctl show-code)"
# --- Receiving (plan 1702) ------------------------------------------------------------------------------------
# The tick and the Held forks button are the two controls this section presses; their places are the frame's own
# (REVIEW 1708), and each press is judged by what the router then does with a phone's push, not by what was drawn.
# A phone's push pulls a fork first, as a phone's Sync does, so each push leaves one held fork at home.
expect_push() { got="$(phone push recipes Seed "$1" 2>&1 | tail -1)"; [ "$got" = "$2" ] && ok "$3: the router answered the phone's push \"$got\"" || fail "$3: wanted \"$2\" for the push, got \"$got\""; }
left_of() { # <png> <n>: the n-th grey button to the left of the primary one on its row, nearest first (the question's Cancel)
  local sx sy; read -r sx sy <<<"$(primary "$1")"; [ -n "${sx:-}" ] || return 0
  regions "$1" "$GREY" | awk -v sx="$sx" -v sy="$sy" '$1 < sx && $2 - sy < 6 && sy - $2 < 6' | sort -rn -k1,1 | sed -n "${2}p"
}
TICK="420 156"; FORKS_BUTTON="611 73"
expect_ctl receiving '"receive":false' "by default"
expect_push "From the phone" "403 receive-off" "absence: Receiving is off until it is ticked"
expect_ctl receiving '"forks":1' "the push pulled a fork first"
keep_showing
r0="$(settle receiving-off)"
sleep 3; r0b="$(shot receiving-off-after-hold)"
same "$r0" "$r0b" && ok "absence: the page holds with no press" || fail "the page changed with no press"
press "the Receiving tick" $TICK
r1="$(moved "$r0" receiving-on)"
same "$r0" "$r1" && fail "the tick changed nothing on the page" || ok "the tick changed the page"
expect_ctl receiving '"receive":true' "after the tick"
expect_push "From the phone" "200" "after the tick"
got="$(phone titles recipes 2>&1 | tail -1)"
case "$got" in *"From the phone"*) ok "the pushed note is in the notebook (titles: $got)" ;; *) fail "the pushed note did not arrive: titles say \"$got\"" ;; esac
r1b="$(settle receiving-on-after-push)"
press "the Receiving tick" $TICK
r2="$(moved "$r1b" receiving-off-again)"
same "$r1b" "$r2" && fail "unticking changed nothing on the page" || ok "unticking changed the page"
expect_ctl receiving '"receive":false' "after unticking"
expect_push "Second note" "403 receive-off" "after unticking"
expect_ctl receiving '"forks":3' "three pushes pulled three forks"

# Held forks: the window counts them, lists them, and Forget frees one.
keep_showing
r3="$(settle forks-counted)"
press "Held forks..." $FORKS_BUTTON
r4="$(moved "$r3" held-forks)"
same "$r3" "$r4" && fail "Held forks... opened nothing" || ok "Held forks... opened the page"
f1="$(regions "$r4" "$GREY" | sed -n 1p)"
press "Forget" $f1
r5="$(moved "$r4" forget-question)"
same "$r4" "$r5" && fail "Forget asked nothing" || ok "Forget asked first"
expect_ctl receiving '"forks":3' "absence: asking forgot nothing"
press "Cancel" $(left_of "$r5" 1)
r6="$(back_to "$r4" after-cancel-forget)"
same "$r4" "$r6" && ok "Cancel closed the question and left the page as it was" || fail "Cancel did not restore the page"
expect_ctl receiving '"forks":3' "absence: Cancel forgot nothing"
press "Forget" $f1
r7="$(moved "$r4" forget-question-again)"
press "Forget (confirm)" $(primary "$r7")
r8="$(moved "$r7" after-forget)"
same "$r7" "$r8" && fail "Forget changed nothing" || ok "Forget changed the page (the card is gone)"
expect_ctl receiving '"forks":2' "after Forget"

kill -0 "$wpid" 2>/dev/null && ok "the window is still running" || fail "the window died"
[ "$failed" = 0 ] || window_report "$t/window.log"
echo "shots in $shots"
if [ "$failed" = 0 ]; then echo "real-display pass: ALL OK"; else echo "real-display pass: FAILURES"; [ -n "${ALWAYS_OK:-}" ] || exit 1; fi
exit 0
