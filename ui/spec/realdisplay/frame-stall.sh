#!/usr/bin/env bash
# realdisplay: helper
# #569 S0: does the frame stall? One run of burl-ui on a private Xvfb with
# the frame-time instrument on (`BURL_UI_FRAME_LOG`, `frame_log.cr`),
# under one control, and a verdict read off the log.
#
#   frame-stall.sh CONTROL EXPECT [NOTEBOOK]
#
#   CONTROL  resolver  -- tracing on, endpoint http://localhost:<port>, a
#                         collector that closes every connection
#                         (`collector.sh`), and `slow_resolver.so`
#                         LD_PRELOADed, delaying every getaddrinfo by
#                         BURL_SLOW_RESOLVER_MS (default 3000). Every export
#                         after the first reconnects and resolves again.
#            save      -- NOTEBOOK (a copy is used, never the file itself)
#                         opened with a script that dirties it, so the
#                         5 s tail autosave lands inside the loop.
#            fork      -- NOTEBOOK served by the panel (`serve-start`), then a
#                         phone's `POST /fork` for FRAME_STALL_FORK_NOTE (the
#                         stable id of a note with a big subtree and no
#                         guidance this machine has not accepted; default
#                         the repo notebook's Archive). Plan 1507, BUG
#                         syncfreeze: the build used to hold one frame for
#                         as long as it took (17.3 s on an 81 MB fork). It
#                         runs in its own network namespace (`unshare -rn`),
#                         since the panel binds 127.0.0.1:7373, which a
#                         burl already serving owns. The run fails unless
#                         the fork answered 200 with a body, so a request
#                         that missed cannot read as "no stall". Needs
#                         xclip, curl and ip on PATH, and BURL_BACKEND set
#                         to a built burl-backend, which the panel runs
#                         the build in (`none`: the panel builds in its own
#                         process, which is what `stall` expects).
#            send      -- NOTEBOOK sent whole to a `burl-backend serve
#                         --receive=true` host on a copy of itself, from the
#                         Serve panel (plan 411, SENDSNAPSHOT; Paul,
#                         2026-11-29: "The frame-gap figure is checked again
#                         on the laptop's real display"). The script types
#                         the host's address and code, pins the whole-file
#                         path (`send-pin-related:plain-whole`, so Send
#                         takes a snapshot, which a diff send does not) and
#                         presses Send now. BURL_BACKEND is the one the
#                         panel takes the snapshot with (`none`: in its own
#                         process, which is what `stall` expects);
#                         FRAME_STALL_HOST_BACKEND runs the host. In its own
#                         network namespace, as `fork`. The run fails unless
#                         the host logged its /receive, so a send that
#                         missed cannot read as "no stall".
#            idle      -- the same launch as `save` with no script: the
#                         absence control for both of the above.
#            export    -- NOTEBOOK opened with no script; 3 s in, three held
#                         clicks (the footer's menu, "Export SQL...", the
#                         panel's Export button) export it as SQL (plan 196
#                         S3), or as FRAME_STALL_EXPORT says. The menu row is
#                         found by its label (lib.sh's menu probe, a second
#                         launch before this one). The two buttons are at the
#                         1280x800 window's places, read off a render. The run
#                         fails unless that kind's own file appears, so a
#                         gesture that missed cannot read as "no stall".
#   EXPECT   stall | none   -- the exit status says whether it held.
#            Whatever EXPECT says, a frame drawn off the main thread fails
#            the run as MIGRATED (the log's fourth column, #569): on
#            Crystal 1.21 such a frame has no GL context and fails fast,
#            so its interval reads as a healthy 16.7 ms.
#
# Needs on PATH: Xvfb, xdpyinfo, xdotool, perl, socat (resolver only), and
# import and magick (export only). Needs in the environment: BURL_UI (the
# built binary) and, for `resolver`, BURL_SLOW_RESOLVER_SO (the built shim).
#
# ## Why the thresholds are what they are
#
# `BURL_UI_IDLE_FPS=60` pins the idle rate to the active one, so every
# ordinary interval is about 16.7 ms and there is no 1 fps idle floor for
# a stall to hide inside. STALL_MS (default 1000) is what counts as a
# stall, and QUIET_MS (default 250) is the most the `none` expectation
# tolerates, which is fifteen frames: generous on purpose, because a
# loaded box drops frames and this is not a perf gate. The two differ by
# 4x so that neither verdict sits near the other.
#
# ## What it does not do
#
# It sends no input. A real-display pass that needs input sources lib.sh
# for its held gestures; this one needs only time. The script dirties the
# notebook through `BURL_UI_SCRIPT`, which runs before the first frame,
# so the work it causes (the autosave, then the export) lands in the loop
# where the log can see it.
set -uo pipefail

control=${1:?usage: frame-stall.sh resolver|save|export|fork|send|idle stall|none [NOTEBOOK]}
expect=${2:?usage: frame-stall.sh resolver|save|export|fork|send|idle stall|none [NOTEBOOK]}
notebook=${3:-}
seconds=${FRAME_STALL_SECONDS:-25}
# Which export the `export` control makes: sql (the default), markdown,
# html or stripped (without attachments).
export_kind=${FRAME_STALL_EXPORT:-sql}
case "$export_kind" in sql|markdown|html|stripped) ;; *) echo "FAIL: FRAME_STALL_EXPORT must be sql, markdown, html or stripped" >&2; exit 2 ;; esac
stall_ms=${STALL_MS:-1000}
quiet_ms=${QUIET_MS:-250}
here="$(cd "$(dirname "$0")" && pwd)"

# The fork control serves on 127.0.0.1:7373, which a burl already serving
# owns, so it runs in a network namespace of its own: this script again, the
# first time, under `unshare -rn`.
if { [ "$control" = fork ] || [ "$control" = send ]; } && [ -z "${FRAME_STALL_NETNS:-}" ]; then
  exec unshare -rn env FRAME_STALL_NETNS=1 bash "$0" "$@"
fi

die() { echo "FAIL: $*" >&2; exit 2; }

# For the Xvfb and the menu probe. Its refusals are this script's: exit 2,
# no verdict.
. "$here/lib.sh"
rd_die() { die "$@"; }

[ -n "${BURL_UI:-}" ] && [ -x "$BURL_UI" ] || die "set BURL_UI to the built binary"
case "$expect" in stall|none) ;; *) die "EXPECT must be stall or none" ;; esac
command -v Xvfb >/dev/null && command -v xdpyinfo >/dev/null && command -v xdotool >/dev/null \
  || die "Xvfb, xdpyinfo and xdotool must be on PATH"

work="$(mktemp -d)"
app_pid="" xvfb_pid="" collector_pid="" host_pid=""
cleanup() {
  [ -n "$host_pid" ] && kill "$host_pid" 2>/dev/null
  [ -n "$app_pid" ] && kill "$app_pid" 2>/dev/null
  [ -n "$collector_pid" ] && kill "$collector_pid" 2>/dev/null
  [ -n "$xvfb_pid" ] && kill "$xvfb_pid" 2>/dev/null
  if [ -n "${FRAME_STALL_KEEP:-}" ]; then echo "kept: $work"; else rm -rf "$work"; fi
}
trap cleanup EXIT

# Everything burl writes outside the notebook goes under $work: settings,
# the handoff socket, crash reports, the save lock. burl-ui writes the
# real user config otherwise.
export HOME="$work/home" XDG_CONFIG_HOME="$work/config" XDG_CACHE_HOME="$work/cache" \
  XDG_STATE_HOME="$work/state" XDG_DATA_HOME="$work/data"
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME" "$XDG_STATE_HOME" "$XDG_DATA_HOME"
export BURL_UI_SETTINGS="$XDG_CONFIG_HOME/burl-settings.json"

RD_WORK="$work"
rd_start_xvfb 1280x800x24
disp="$RD_DISP" xvfb_pid="$RD_XVFB_PID"
grep -q "^    GLX$" "$work/xdpy.txt" || die "Xvfb came up without GLX"

db="$work/run.burl"
if [ -n "$notebook" ]; then
  [ -f "$notebook" ] || die "no notebook at $notebook"
  cp "$notebook" "$db"
fi

if [ "$control" = export ]; then
  case "$export_kind" in
    sql) row_label="Export SQL..." ;;
    markdown) row_label="Export Markdown..." ;;
    html) row_label="Publish HTML..." ;;
    stripped) row_label="Without attachments..." ;;
  esac
  # On copies, and gone before the app starts: a large notebook's copy is
  # large too.
  RD_DB="$db" RD_WINDOW=1280x800 RD_MENU_PROBE_TIMEOUT=120
  rd_probe_file_menu
  rm -rf "$work/menu-probe"
  rd_file_menu_point "$row_label"
fi

env_extra=()
case "$control" in
  resolver)
    command -v socat >/dev/null || die "socat must be on PATH"
    [ -n "${BURL_SLOW_RESOLVER_SO:-}" ] && [ -f "$BURL_SLOW_RESOLVER_SO" ] || die "set BURL_SLOW_RESOLVER_SO"
    port=$((43180 + ${disp#:} - 90))
    bash "$here/collector.sh" "$port" "$work/spans" >"$work/collector.log" 2>&1 &
    collector_pid=$!
    env_extra+=(BURL_TRACE=1 "BURL_TRACE_ENDPOINT=http://localhost:$port"
                "LD_PRELOAD=$BURL_SLOW_RESOLVER_SO"
                "BURL_SLOW_RESOLVER_MS=${BURL_SLOW_RESOLVER_MS:-3000}"
                "BURL_UI_SCRIPT=create-child")
    ;;
  save) env_extra+=("BURL_UI_SCRIPT=create-child") ;;
  fork)
    command -v xclip >/dev/null && command -v curl >/dev/null && command -v ip >/dev/null \
      || die "the fork control needs xclip, curl and ip on PATH"
    [ -n "${BURL_BACKEND:-}" ] || die "set BURL_BACKEND to a built burl-backend, or to none for the build in the panel's own process"
    [ -n "$notebook" ] || die "the fork control needs a NOTEBOOK to serve"
    ip link set lo up || die "could not bring lo up in the namespace"
    # The code is copied to the clipboard at frame 5 (the panel's own copy
    # action) and read at once: it lasts 30 s.
    env_extra+=("BURL_UI_SCRIPT=file-menu,serve,serve-start,frame:5,serve-copy-code")
    ;;
  send)
    command -v ip >/dev/null || die "the send control needs ip on PATH"
    [ -n "${BURL_BACKEND:-}" ] || die "set BURL_BACKEND to a built burl-backend, or to none for the snapshot in the panel's own process"
    [ -n "${FRAME_STALL_HOST_BACKEND:-}" ] && [ -x "$FRAME_STALL_HOST_BACKEND" ] || die "set FRAME_STALL_HOST_BACKEND to a built burl-backend for the host"
    [ -n "$notebook" ] || die "the send control needs a NOTEBOOK to send"
    ip link set lo up || die "could not bring lo up in the namespace"
    cp "$notebook" "$work/host.burl"
    "$FRAME_STALL_HOST_BACKEND" serve "$work/host.burl" --print-code --receive=true >"$work/host.log" 2>&1 &
    host_pid=$!
    # A serve shows a code only when asked, for 5 minutes.
    for _ in $(seq 1 300); do "$FRAME_STALL_HOST_BACKEND" code "$work/host.burl" >/dev/null 2>&1 && break; sleep 0.1; done
    for _ in $(seq 1 300); do grep -q '^code ' "$work/host.log" 2>/dev/null && break; sleep 0.1; done
    # A code lasts 30 s from when the host prints it, and the first one may
    # already be nearly spent. Wait for a fresh one and launch at once with
    # it, so it is still good when Send now uses it (serve-discovery-send.sh's
    # `fresh_code`).
    seen="$(command grep -c '^code ' "$work/host.log")"
    for _ in $(seq 1 350); do [ "$(command grep -c '^code ' "$work/host.log")" -gt "$seen" ] && break; sleep 0.1; done
    [ "$(command grep -c '^code ' "$work/host.log")" -gt "$seen" ] || die "the host printed no fresh code in 35 s"
    host_code="$(sed -n 's/^code \([0-9]*\).*/\1/p' "$work/host.log" | tail -n 1)"
    case "$host_code" in [0-9][0-9][0-9][0-9][0-9][0-9]) ;; *) die "the host printed no code: $(tail -3 "$work/host.log")" ;; esac
    env_extra+=("BURL_UI_SCRIPT=file-menu,serve,type:http://127.0.0.1:7373,pull-focus-next,type:$host_code,send-pin-related:plain-whole,frame:30,send-now")
    ;;
  idle | export) ;;
  *) die "CONTROL must be resolver, save, export, fork, send or idle" ;;
esac

env DISPLAY="$disp" BURL_UI_WINDOW=1280x800 BURL_UI_IDLE_FPS=60 \
  BURL_UI_FRAME_LOG="$work/frames.tsv" "${env_extra[@]}" \
  "$BURL_UI" "$db" >"$work/app.log" 2>&1 &
app_pid=$!

# Bind to our own window, by pid, and refuse otherwise (lib.sh's trap 2).
win=""
# 60 s: a large notebook is opened, and migrated, before the window exists
# (`ui.cr` opens the database above `init_window`).
for _ in $(seq 1 600); do
  kill -0 "$app_pid" 2>/dev/null || die "burl exited: $(rd_launch_error "$work/app.log")"
  win="$(DISPLAY="$disp" xdotool search --pid "$app_pid" --onlyvisible 2>/dev/null | head -1)"
  [ -n "$win" ] && break
  sleep 0.1
done
[ -n "$win" ] || die "no window for pid $app_pid -- refusing to fall back to a search by name"
[ "$(DISPLAY="$disp" xdotool getwindowpid "$win" 2>/dev/null)" = "$app_pid" ] \
  || die "window $win is not pid $app_pid's"

# The thread column is judged against this pid: on Linux the main thread's
# id IS the process id. That holds only if the nix wrapper exec'd into the
# binary rather than forking it, so assert it rather than assume it.
main_tid=$app_pid
case "$(cat /proc/$app_pid/comm 2>/dev/null)" in
  *burl-ui*) ;;
  *) die "pid $app_pid is '$(cat /proc/$app_pid/comm 2>/dev/null)', not burl-ui -- the thread column cannot be judged against it" ;;
esac

if [ "$control" = export ]; then
  # Held, as lib.sh holds gestures: a press and release in one instant can
  # land between two frames and be seen by neither.
  held_click() {
    DISPLAY="$disp" xdotool mousemove --sync --window "$win" "$1" "$2"
    sleep 0.1
    DISPLAY="$disp" xdotool mousedown --window "$win" 1
    sleep 0.3
    DISPLAY="$disp" xdotool mouseup --window "$win" 1
    sleep "${3:-0.7}"
    # FRAME_STALL_SHOTS=1: the window after each click, kept with
    # FRAME_STALL_KEEP, for finding which gesture missed.
    if [ -n "${FRAME_STALL_SHOTS:-}" ]; then
      DISPLAY="$disp" import -window "$win" "$work/after-$1-$2.png" 2>/dev/null
    fi
  }
  sleep 3
  # A strip above the footer (an unaccepted-guidance offer, say) takes
  # height from the panel -- 28 px on this repo's own notebook. It is
  # measured, not assumed: one column of pixels above the footer, and the
  # lowest row of the plain background (245,245,245) above it is where the
  # strip starts. The menu row's own place already has it, from the probe.
  command -v import >/dev/null && command -v magick >/dev/null \
    || die "the export control needs ImageMagick's import and magick on PATH"
  DISPLAY="$disp" import -window "$win" "$work/before-export.png" 2>/dev/null
  lift="$(magick "$work/before-export.png" -crop 1x80+300+700 +repage -depth 8 txt:- \
    | awk -F'[,:]' '/\(245,245,245/ { top = $2 } END { print (top == "" ? -1 : 779 - (700 + top)) }')"
  [ "$lift" -ge 0 ] 2>/dev/null || die "could not find the background above the footer -- refusing to click blind"
  echo "menu_lift_px: $lift"
  held_click 30 790               # the footer's menu
  held_click "$RD_X" "$RD_Y"      # the row labelled $row_label
  # The panel is centred in the height the strip leaves, so its Export
  # button moves by half the lift (measured: rows 504-532 with no strip,
  # 490-517 under the 28 px one). The HTML panel is taller by its links
  # section, which puts its button 30 px lower (measured: rows 520-547
  # under the same strip).
  button_y=$((517 - lift / 2))
  [ "$export_kind" = html ] && button_y=$((button_y + 30))
  held_click 522 "$button_y" 0.1  # the panel's Export button
  # AC 1's held scroll (plan 196 S3): the tree moves while the export
  # runs. Straight after the Export click: the pointer goes to the tree
  # and settles (so a hover it draws is in both captures, not read as a
  # scroll), the tree pane is captured, wheeled down eight steps in one
  # burst, and captured again. The changed pixel count is the reading.
  # It is fast on purpose -- about a second -- because the first version,
  # with a settle after the click and 0.1 s between steps, outlasted
  # master's 1.9 s stall and read master's queued wheel as a scroll
  # (14,140 px). Each capture's wall time is printed and judged against
  # the frame log's longest frame below. Master, frozen through both
  # captures, is the control that this probe can read "did not move".
  # The click itself settles 0.1 s, about six frames: with none, the
  # pointer left the button in the same frame as the release, and burl
  # judged the release off the button (HTML and stripped missed, 2026-10-14).
  DISPLAY="$disp" xdotool mousemove --sync --window "$win" 190 300
  sleep 0.15
  scroll_before_wall="$(date +%s%3N)"
  DISPLAY="$disp" import -window "$win" "$work/scroll-before.png" 2>/dev/null
  DISPLAY="$disp" xdotool click --repeat 8 --delay 20 --window "$win" 5
  sleep 0.25
  scroll_after_wall="$(date +%s%3N)"
  DISPLAY="$disp" import -window "$win" "$work/scroll-after.png" 2>/dev/null
  scroll_px="$(magick compare -metric AE \
    \( "$work/scroll-before.png" -crop 380x700+0+0 +repage \) \
    \( "$work/scroll-after.png" -crop 380x700+0+0 +repage \) null: 2>&1 | cut -d' ' -f1)"
  case "$scroll_px" in ''|*[!0-9.]*) die "could not compare the tree before and after the held scroll: $scroll_px" ;; esac
  echo "tree_scroll_changed_px: $scroll_px"
  echo "scroll_capture_walls: before $scroll_before_wall, after $scroll_after_wall"
  sleep "$((seconds > 6 ? seconds - 6 : 1))"
elif [ "$control" = fork ]; then
  fork_note=${FRAME_STALL_FORK_NOTE:-0000000000000000000000000a2c417e}
  # The panel copied the code at frame 5, a few frames after the window.
  sleep 4
  code="$(DISPLAY="$disp" xclip -o -selection clipboard 2>/dev/null)"
  case "$code" in [0-9][0-9][0-9][0-9][0-9][0-9]) ;; *) die "no six-digit code on the clipboard ('$code') -- the panel did not serve; refusing a verdict" ;; esac
  # curl does not speak burl's encrypted connection. From this computer, with this header, it is let in as a web server
  # in front of burl is, and the fork is built the same way.
  fork_start="$(date +%s%3N)"
  http="$(curl -s -m 300 -X POST -o "$work/fork.burl" -w '%{http_code}' \
    -H "X-Burl-Code: $code" -H "X-Burl-Via-Https: 1" "http://127.0.0.1:7373/fork?note=$fork_note")"
  fork_end="$(date +%s%3N)"
  echo "fork_http: $http"
  echo "fork_bytes: $(stat -c %s "$work/fork.burl" 2>/dev/null || echo 0)"
  echo "fork_request_ms: $((fork_end - fork_start)) (wall $fork_start..$fork_end)"
  # The presence probe: a refused or missed request is a quiet window, which
  # reads as exactly the result a fix wants.
  [ "$http" = 200 ] && [ -s "$work/fork.burl" ] \
    || die "the fork request answered '$http' -- $(head -c 200 "$work/fork.burl" 2>/dev/null); refusing a verdict"
  sleep 3
elif [ "$control" = send ]; then
  # The script presses Send now 30 frames after the window, and the
  # snapshot, the upload and the host's drain all run in this window.
  sleep "$seconds"
  # FRAME_STALL_SHOTS=1: the window at the end, kept with FRAME_STALL_KEEP,
  # for reading what the panel said when no send arrived.
  if [ -n "${FRAME_STALL_SHOTS:-}" ]; then
    DISPLAY="$disp" import -window "$win" "$work/after-send.png" 2>/dev/null
  fi
  echo "host_receive_lines: $(command grep -c '^burl-serve: [0-9]* /receive' "$work/host.log")"
  command grep -m3 '^burl-serve: [0-9]* /receive' "$work/host.log" | sed 's/^/host: /'
  # The presence probe: a send that never reached the host is a quiet
  # window, which reads as exactly the result a fix wants.
  command grep -q '^burl-serve: 200 /receive' "$work/host.log" \
    || die "the host logged no 200 for /receive -- $(tail -3 "$work/host.log"); refusing a verdict"
else
  sleep "$seconds"
fi
# A crash mid-run (FramePin raising Unpinned, say) still leaves a frame
# log worth reading, so it is analysed first and failed afterwards.
exited=""
if kill -0 "$app_pid" 2>/dev/null; then
  kill "$app_pid"
  wait "$app_pid" 2>/dev/null
else
  exited="burl exited during the run: $(grep -m1 'Unhandled exception' "$work/app.log" || tail -1 "$work/app.log")"
fi
app_pid=""

# An empty log after a crash is the crash, not a silent instrument: FramePin
# raises on frame 1 after a migration before startup, and the first tick
# writes nothing (an interval needs two).
[ -s "$work/frames.tsv" ] || die "${exited:-the frame log is empty -- the instrument did not fire}"

# Every line must carry the thread column. A log from a binary older than
# it would otherwise pass the thread check by having nothing to judge.
# At least four, not exactly four: since plan 186 the frame ring appends
# its facts after the thread column, and fields 1-4 are unchanged.
awk -F'\t' 'NF < 4 { bad++ } END { exit bad > 0 }' "$work/frames.tsv" \
  || die "frame log lines without a thread column -- this binary predates it; refusing a verdict"
awk -F'\t' -v main="$main_tid" '
  $4 != main { off++; if (!first) { first = $1; firstw = $2; firstt = $4 } }
  END {
    printf "frames_off_main_thread: %d\n", off
    if (off) printf "first_off_main_thread: frame %d, wall %d, tid %d (main %d)\n", first, firstw, firstt, main
  }' "$work/frames.tsv" | tee "$work/threads.txt"

# Every number below is read off files, and every line is labelled.
awk -F'\t' -v stall="$stall_ms" '
  # Frame 1: its interval spans the first frame one-time work (fonts, GL
  # programs): 348 ms against 16.7 for frames 2-10 on the first idle run.
  # It is reported, never judged.
  $1 == 1 { printf "first_frame_ms: %.3f (not judged)\n", $3; next }
  { n++; v[n]=$3; if ($3>max) {max=$3; maxf=$1; maxw=$2}; if ($3>=stall) s++ }
  END {
    asort(v)
    printf "frames: %d\n", n
    printf "median_ms: %.3f\n", v[int((n+1)/2)]
    printf "p99_ms: %.3f\n", v[(int(n*0.99) > 0) ? int(n*0.99) : 1]
    printf "max_ms: %.3f (frame %d, wall %d)\n", max, maxf, maxw
    printf "frames_at_or_over_%d_ms: %d\n", stall, s
  }' "$work/frames.tsv" | tee "$work/summary.txt"

# Where the held scroll's two captures fell against the longest frame,
# whose wall column is its end: inside it, the window was frozen through
# them (master's control); outside, it drew between them.
if [ "$control" = export ]; then
  awk -F'\t' -v b="$scroll_before_wall" -v a="$scroll_after_wall" '
    $1 > 1 && $3 > max { max = $3; end = $2 }
    END {
      start = end - max
      printf "scroll_captures_inside_longest_frame: before %s, after %s (frame %d..%d)\n",
        (b >= start && b <= end) ? "yes" : "no", (a >= start && a <= end) ? "yes" : "no", start, end
    }' "$work/frames.tsv"
fi

if [ "$control" = resolver ]; then
  first_wall="$(head -1 "$work/frames.tsv" | cut -f2)"
  grep '^slow-resolver:' "$work/app.log" >"$work/resolves.txt"
  echo "resolves_total: $(wc -l <"$work/resolves.txt")"
  awk -v first="$first_wall" -v pid="$(grep -o 'pid=[0-9]*' "$work/resolves.txt" | head -1 | cut -d= -f2)" '
    { for (i=1;i<=NF;i++) { split($i,kv,"="); f[kv[1]]=kv[2] }
      if (f["start_ms"] >= first) { inloop++; if (f["tid"]==pid) main++ } }
    END { printf "resolves_in_loop: %d\nresolves_in_loop_on_main_thread: %d\n", inloop, main }' "$work/resolves.txt"
  echo "export_bodies_received: $(ls "$work/spans" 2>/dev/null | wc -l)"
fi

# The export control's presence probe: the gestures exported something, or
# the run says so. Without it a missed click is a quiet window, which reads
# as exactly the result S3 wants.
if [ "$control" = export ]; then
  # Each kind's own output, named as the panel names it from `run.burl`.
  case "$export_kind" in
    sql) out="$work/run.sql" ;;
    markdown) out="$work/run-markdown" ;;
    html) out="$work/run-html" ;;
    stripped) out="$work/run-light.burl" ;;
  esac
  [ -e "$out" ] || die "the export control wrote no $(basename "$out") under $work -- the gestures missed; refusing a verdict"
  echo "exported: $(basename "$out"), $(du -sb "$out" | cut -f1) bytes"
  # A window that draws but ignores input is not "keeps working".
  if [ "$expect" = none ] && [ "${scroll_px%%.*}" = 0 ]; then
    die "the tree did not move under a held scroll during the export -- refusing QUIET"
  fi
fi

# A frame off the main thread fails the run whatever EXPECT says: it drew
# from a thread without the GL context, and its interval is meaningless.
# On 1.21 this is what S0's resolver control called "NO STALL".
off="$(sed -n 's/^frames_off_main_thread: \([0-9]*\)/\1/p' "$work/threads.txt")"
case "$off" in ''|*[!0-9]*) die "no frames_off_main_thread count -- refusing a verdict" ;; esac
if [ "$off" -gt 0 ]; then
  echo "verdict: MIGRATED -- $off frame(s) drawn off the main thread ($control)${exited:+; $exited}"
  exit 1
fi
[ -z "$exited" ] || die "$exited"

max="$(sed -n 's/^max_ms: \([0-9.]*\).*/\1/p' "$work/summary.txt")"
# An empty max is a broken instrument, never a quiet frame: `"" < 250` is
# true in awk, and the first run of this script printed QUIET off exactly
# that.
case "$max" in ''|*[!0-9.]*) die "no max_ms in the summary -- refusing a verdict" ;; esac
if [ "$expect" = stall ]; then
  awk -v m="$max" -v t="$stall_ms" 'BEGIN { exit !(m >= t) }' \
    && { echo "verdict: STALL as expected ($control, max ${max} ms >= ${stall_ms})"; exit 0; } \
    || { echo "verdict: NO STALL, expected one ($control, max ${max} ms < ${stall_ms})"; exit 1; }
else
  awk -v m="$max" -v t="$quiet_ms" 'BEGIN { exit !(m < t) }' \
    && { echo "verdict: QUIET as expected ($control, max ${max} ms < ${quiet_ms})"; exit 0; } \
    || { echo "verdict: STALLED, expected quiet ($control, max ${max} ms >= ${quiet_ms})"; exit 1; }
fi
