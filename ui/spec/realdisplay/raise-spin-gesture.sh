#!/usr/bin/env bash
# realdisplay: case
# A burl:// note link delivered to a minimized burl under budgie-wm
# (RAISE-SPIN, note 2346). Run it with `just realdisplay`.
#
# Paul clicked a link in a chat while burl was minimized, and burl spun
# a core from then on, inside GLFW's X11 restore. That restore maps the
# window and waits for a VisibilityNotify. budgie-wm keeps a minimized
# window mapped, so the event never comes, and the wait never times out
# while any other X event is queued. window_raise.cr has the detail.
#
# ## Why it needs budgie-wm
#
# It is Paul's window manager, and the bug does not happen without it:
# marco unmaps a minimized window, so the map brings the event and the
# wait ends. Current mutter has no X11 mode to stand in for it. With no
# budgie-wm on this machine, the case refuses rather than passes.
#
# ## What it does
#
# - burl and budgie-wm run on a private Xvfb. budgie-wm runs under its own
#   `dbus-run-session` with a private HOME, so it can reach neither the
#   session's bus nor its settings.
# - Both burls run under `unshare -Ur`. The account's home then resolves
#   to /root, which is not writable, so the handoff socket lives only
#   under this case's XDG_CACHE_HOME and never meets a real burl's.
# - The window is minimized. A root property changes every 20 ms while
#   the link is delivered: a desktop changes root properties all the
#   time, and GLFW watches the root window. Without that, the empty
#   queue lets the wait time out and the old build recovers.
#
# ## What it asserts
#
# - Before the link, WM_STATE reads Iconic, and the minimized window
#   idles (the absence control for the CPU reading).
# - After the link, WM_STATE reads Normal: the raise happened, so the
#   link was delivered and followed.
# - The main thread's CPU over 3 s after the link stays under
#   SPIN_AT_MOST ticks (100 ticks is a whole core for a second).
#
# ## Measured, 2026-12-07
#
#   burl-ui 1.81.0     after the link 300 ticks/3s, WM_STATE Iconic  -> FAIL: the bug
#   lane-raisespin     after the link   3 ticks/3s, WM_STATE Normal  -> PASS
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

BUDGIE_WM=${BUDGIE_WM:-/run/current-system/sw/bin/budgie-wm}
SPIN_AT_MOST=60
IDLE_AT_MOST=30

[ -x "$BUDGIE_WM" ] || rd_die "no budgie-wm at $BUDGIE_WM -- this case is about budgie-wm and refuses rather than passes without it (set BUDGIE_WM)"
command -v dbus-run-session >/dev/null || rd_die "dbus-run-session not on PATH -- budgie-wm must not run on the session's bus"
command -v unshare >/dev/null || rd_die "unshare not on PATH -- the burls must not reach a real burl's handoff socket"
command -v xdotool >/dev/null || rd_die "xdotool not on PATH"
[ -n "${BURL_UI:-}" ] && [ -x "$BURL_UI" ] || rd_die "set BURL_UI to the built binary"

W=$(mktemp -d)
cleanup() { kill "${POKER:-}" "${APP:-}" "${WM:-}" "${XV:-}" 2>/dev/null; sleep 0.5; rm -rf "$W"; }
trap cleanup EXIT

for d in $(seq 80 89); do [ -e "/tmp/.X$d-lock" ] || { DISP=:$d; break; }; done
[ -n "${DISP:-}" ] || rd_die "no free display between :80 and :89"
Xvfb "$DISP" -screen 0 1280x800x24 +extension GLX >"$W/xvfb.log" 2>&1 &
XV=$!
for _ in $(seq 50); do DISPLAY=$DISP xdpyinfo >/dev/null 2>&1 && break; sleep 0.1; done

export DISPLAY=$DISP HOME=$W XDG_CONFIG_HOME=$W/cfg XDG_CACHE_HOME=$W/cache XDG_DATA_HOME=$W/data GSETTINGS_BACKEND=memory
export BURL_UI_SETTINGS=$W/cfg/settings.json BURL_UI_SHADER_TRUST=$W/cfg/trust.json
(unset DBUS_SESSION_BUS_ADDRESS; exec dbus-run-session -- "$BUDGIE_WM" --x11 --sm-disable --display="$DISP") >"$W/wm.log" 2>&1 &
WM=$!
sleep 1.5
kill -0 $WM 2>/dev/null || rd_die "budgie-wm exited: $(tail -3 "$W/wm.log")"

BURL_UI_WINDOW=1100x700 unshare -Ur "$BURL_UI" "$W/probe.burl" >"$W/app.log" 2>&1 &
APP=$!
WIN=""
for _ in $(seq 100); do
  kill -0 $APP 2>/dev/null || rd_die "burl exited: $(tail -5 "$W/app.log")"
  WIN=$(xdotool search --pid $APP --onlyvisible 2>/dev/null | head -1)
  [ -n "$WIN" ] && break
  sleep 0.1
done
[ -n "$WIN" ] || rd_die "no window for pid $APP -- REFUSING to fall back to a search by class or name"
rd_note "window $WIN bound to pid $APP"
sleep 3

ticks() { awk '{print $14+$15}' "/proc/$APP/task/$APP/stat"; }
wm_state() { xprop -id "$WIN" WM_STATE 2>/dev/null | sed -n 's/.*window state: //p'; }
NOTE=$(sqlite3 "file:$W/probe.burl?mode=ro" "SELECT stable_id FROM notes WHERE title = 'A nested note'")
[ -n "$NOTE" ] || rd_die "the demo tree has no 'A nested note'"

xdotool windowminimize --sync "$WIN"
sleep 1
rd_check_eq "minimized before the link" "Iconic" "$(wm_state)"
t0=$(ticks); sleep 3; t1=$(ticks)
idle=$((t1 - t0))
rd_note "minimized, no link: $idle ticks/3s"
[ "$idle" -le "$IDLE_AT_MOST" ] || rd_die "the minimized window already used $idle ticks in 3 s -- the CPU reading cannot tell a spin from this"

( end=$((SECONDS + 3)); while [ $SECONDS -lt $end ]; do xprop -root -f _RS_POKE 8s -set _RS_POKE "$RANDOM"; sleep 0.02; done ) &
POKER=$!
sleep 0.3
(cd "$W" && unshare -Ur "$BURL_UI" "burl://note/$NOTE") >"$W/sender.log" 2>&1
rd_check_eq "the link was handed off (sender exit)" "0" "$?"
wait $POKER
POKER=""
sleep 1

t0=$(ticks); sleep 3; t1=$(ticks)
spin=$((t1 - t0))
rd_note "after the link: $spin ticks/3s, WM_STATE $(wm_state)"
rd_check_eq "the window is back" "Normal" "$(wm_state)"
rd_check_eq "the main thread is not spinning (ticks/3s at most $SPIN_AT_MOST)" "yes" "$( [ "$spin" -le "$SPIN_AT_MOST" ] && echo yes || echo "no, $spin")"
exit "$RD_RC"
