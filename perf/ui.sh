#!/usr/bin/env bash
# perf/ui.sh -- plan 1509 slice 0: the app's half of the performance
# harness. Runs burl-ui on a private Xvfb against a COPY of a notebook and
# prints one TSV line per sample, as perf/mcp-latency.pl does:
#
#     <measure>\t<run>\t<ms>
#
#   ui.sh startup NOTEBOOK N
#   ui.sh pickup  NOTEBOOK N
#   ui.sh frames  NOTEBOOK N SCROLL_NOTE [OPEN_NOTE...]   (stable ids; an
#                 OPEN_NOTE written LABEL=SID is also open.frame.LABEL)
#                 SCROLL_NOTE: plain text at 820,300; a table there takes Enter
#
# startup  N launches, alternating cold and warm. A launch is timed from
#          just before exec to the first line of the app's frame log
#          (`BURL_UI_FRAME_LOG`, frame_log.cr), so it covers opening the
#          notebook, building the first tree and drawing frame 1: burl-ui
#          opens the database before it makes the window, so a tree the
#          person can use is the first frame. Cold drops the notebook's
#          pages from the page cache first (dd iflag=nocache, no root),
#          and `startup.cold.cached_kib` shows that it did; the binary
#          and its libraries stay cached either way.
# pickup   One app and one burl-mcp. The server makes N appends GAP_MS
#          apart (PERF_PICKUP_GAP_MS, default 1500) into a scratch note
#          (perf/mcp-latency.pl --pickup). Both trace to a collector on
#          127.0.0.1, and perf/pickup-match.pl times each write from the
#          start of burl-mcp's `burl.db.save` (where the commit is) to the
#          app's `burl.ui.detect_external_change` span and to the first
#          frame after it; its header says why not from the answer. The app runs at its
#          own default frame rates, idle included, because that wait is
#          part of what the person sees. The scratch note is not the one
#          open in the window, so a change drawn in an open note's body is
#          not in these numbers.
#
# Needs on PATH: Xvfb, xdpyinfo, xdotool, socat, perl, fincore, dd, and
# magick and import (frames: the before/after controls). Needs
# BURL_UI and BURL_MCP (the built binaries) in the environment.
#
# Nothing burl writes reaches the real user's files: HOME, the XDG
# directories, the settings file and XDG_RUNTIME_DIR (where burl-mcp looks
# for a session socket to announce on) all point into a temp directory,
# and tracing goes to a collector on 127.0.0.1 (pickup) or nowhere.
set -uo pipefail

usage="usage: ui.sh startup|pickup NOTEBOOK N | ui.sh frames NOTEBOOK N SCROLL_NOTE [OPEN_NOTE...]"
mode=${1:?$usage}
notebook=${2:?$usage}
n=${3:?$usage}
shift 3
# frames: the note scrolled and typed in, then the notes opened in turn.
scroll_note=${1:-}
open_notes=("${@:2}")
here="$(cd "$(dirname "$0")" && pwd)"
collector="${PERF_COLLECTOR:-$here/../ui/spec/realdisplay/collector.sh}"
# hold_until_changed: the type step holds Enter until the badge changes.
. "$here/hold.sh"
gap=${PERF_PICKUP_GAP_MS:-1500}
# The key that enters the editor. Only a control changes it: a key the app
# ignores must still FAIL the type step (plan 1509, the held-key item).
type_key=${BURL_PERF_TYPE_KEY:-Return}

die() { echo "FAIL: $*" >&2; [ -z "${app_pid:-}" ] || window_report >&2; exit 2; }
case "$mode" in startup | pickup) ;; frames) [ -n "$scroll_note" ] || die "$usage" ;; *) die "$usage" ;; esac
[[ "$n" =~ ^[1-9][0-9]*$ ]] || die "N must be a positive integer"
[ -f "$notebook" ] || die "no notebook at $notebook"
[ -n "${BURL_UI:-}" ] && [ -x "$BURL_UI" ] || die "set BURL_UI to the built binary"
for c in Xvfb xdpyinfo xdotool perl fincore dd; do
  command -v "$c" >/dev/null || die "$c must be on PATH"
done

work="$(mktemp -d)"
app_pid="" xvfb_pid="" collector_pid=""
cleanup() {
  [ -n "$app_pid" ] && kill "$app_pid" 2>/dev/null
  [ -n "$collector_pid" ] && kill "$collector_pid" 2>/dev/null
  [ -n "$xvfb_pid" ] && kill "$xvfb_pid" 2>/dev/null
  if [ -n "${PERF_KEEP:-}" ]; then echo "kept: $work" >&2; else rm -rf "$work"; fi
}
trap cleanup EXIT

# When a die finds the app's window gone or silent, say which (plan 1723, the window-death item). A full check lost the
# window mid-run and the frames arm printed only "the window did not change -- the input missed", which is also what a
# live window that ignored the input prints. So every die while an app is launched reports: died (exit status or signal),
# hung (alive and using no CPU), a blank last shot, or alive (the failure is not a death); the GL driver lines the app
# logged; the last 40 lines of its stdout and stderr; and the last shot, copied to $PERF_FRAMES_OUT when it is set. It only
# prints and changes no verdict. A die inside $( ) cannot `wait` for a pid its parent launched, so there the exit status
# reads "not readable". The router window's twin is `window_report` in ui/spec/router-presses/drive.sh.
last_shot=""
window_report() {
  local st="" state="" c0="" c1="" kind="" detail="" facts="" gl=""
  echo "--- window report (pid $app_pid)"
  if kill -0 "$app_pid" 2>/dev/null; then
    state="$(awk '{print $3}' "/proc/$app_pid/stat" 2>/dev/null)"
    c0="$(awk '{print $14 + $15}' "/proc/$app_pid/stat" 2>/dev/null)"; sleep 3
    c1="$(awk '{print $14 + $15}' "/proc/$app_pid/stat" 2>/dev/null)"
    case "$state" in
      T|D|Z) kind=hung; detail="alive but in process state $state" ;;
      *) if [ -n "$c0" ] && [ "$c0" = "$c1" ]; then kind=hung; detail="alive, and it used no CPU in 3 s"
         else kind=alive; detail="running and using CPU: the window did not die, so the failure is in the input or the read"; fi ;;
    esac
  else
    wait "$app_pid" 2>/dev/null; st=$?
    if [ "$st" = 127 ]; then kind=died; detail="gone, and its exit status is not readable here"
    elif [ "$st" -gt 128 ]; then kind=died; detail="killed by signal $((st - 128)) ($(kill -l $((st - 128))))"
    else kind=died; detail="exited with status $st"; fi
  fi
  if [ -s "$last_shot" ]; then
    facts="$(magick identify -format 'size=%wx%h mean=%[fx:mean] stddev=%[fx:standard_deviation]' "$last_shot" 2>&1)"
    if [ "$kind" = alive ]; then case "$facts" in *"stddev=0") kind="blank frame"; detail="alive, and its last frame is one flat colour" ;; esac; fi
  fi
  echo "verdict: $kind -- $detail"
  echo "last shot: ${last_shot:-none taken} ${facts:+($facts)}"
  if [ -s "$last_shot" ] && [ -n "${PERF_FRAMES_OUT:-}" ] && mkdir -p "$PERF_FRAMES_OUT" && cp "$last_shot" "$PERF_FRAMES_OUT/window-last-shot.png" 2>/dev/null; then
    echo "  kept as $PERF_FRAMES_OUT/window-last-shot.png"
  fi
  gl="$(grep -E 'OpenGL|> (Vendor|Renderer|Version)|[Mm]esa|llvmpipe|libgallium' "$work/app.log" 2>/dev/null | head -8)"
  echo "GL driver lines the app logged:"
  if [ -n "$gl" ]; then echo "$gl" | sed 's/^/  /'; else echo "  (none: it logged no driver line)"; fi
  echo "app log, last 40 lines (stdout and stderr):"
  tail -40 "$work/app.log" 2>/dev/null | sed 's/^/  | /'
  echo "--- end of window report"
}

export HOME="$work/home" XDG_CONFIG_HOME="$work/config" XDG_CACHE_HOME="$work/cache" \
  XDG_STATE_HOME="$work/state" XDG_DATA_HOME="$work/data" XDG_RUNTIME_DIR="$work/run"
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME" "$XDG_STATE_HOME" "$XDG_DATA_HOME" "$XDG_RUNTIME_DIR"
chmod 700 "$XDG_RUNTIME_DIR"
export BURL_UI_SETTINGS="$XDG_CONFIG_HOME/burl-settings.json"
export BURL_TRACE=0

# On a display its own Xvfb owns (xvfb.sh): on somebody else's, every number
# below would be a wrong one, and nothing would fail. Settled here, before
# the first launch. Notes go to stderr, because stdout is the samples.
. "$here/../ui/spec/realdisplay/xvfb.sh"
rd_die() { die "$@"; }
rd_note() { echo "$*" >&2; }
RD_WORK="$work"
# -r: autorepeat off, so a key held until the app acts (hold.sh) is one
# press, not a press and a stream of repeats.
rd_start_xvfb 1280x800x24 +iglx -r
disp="$RD_DISP" xvfb_pid="$RD_XVFB_PID"
grep -q "^    GLX$" "$work/xdpy.txt" || die "Xvfb came up without GLX"

db="$work/run.burl"
cp "$notebook" "$db"
# Written back before any app opens it. Otherwise the copy sits in the
# page cache as dirty pages, and the first fsync the app makes (run 1's
# first autosave checkpoint) pays for writing back the whole notebook:
# 475-2263 ms on the 16-cpu box for the 330 MB synthetic one, read by the
# frames gate as a 1.1-1.9 s frame in open.frame.table on run 1 only. With
# this sync that checkpoint took 6 ms and the save 116, as on runs 2-5
# (plan 1509).
sync "$db" || die "could not write the notebook copy back"

now_ms() { date +%s%3N; }

# Launch the app on $db with the frame log at $1, extra env after it.
# Sets app_pid, and checks the pid is burl-ui itself (the nix wrapper
# exec's into it), as frame-stall.sh does.
launch() {
  local log=$1; shift
  : >"$log"
  env DISPLAY="$disp" BURL_UI_WINDOW=1280x800 BURL_UI_FRAME_LOG="$log" "$@" \
    "$BURL_UI" "$db" >>"$work/app.log" 2>&1 &
  app_pid=$!
}

# Wait for the frame log's first COMPLETE line; print its wall ms.
#
# A non-empty log is not yet a first line: the app can be mid-write, and
# the field read then is empty. And called as t1=$(first_frame ...), its
# die ends only that subshell, so the caller checks what came back too.
# Together they turned a slow cold start into startup.cold = -t0 (about
# -1.8e12 ms) on a box at load 26.7 (2026-11-19). 180 s rather than 60:
# a cold start there takes over 40 s at an ordinary load.
first_frame() {
  local log=$1 ms
  for _ in $(seq 1 3600); do
    kill -0 "$app_pid" 2>/dev/null || die "burl exited: $(tail -5 "$work/app.log")"
    if [ -s "$log" ] && [ "$(head -c 65536 "$log" | tr -dc '\n' | wc -c)" -ge 1 ]; then
      ms=$(awk -F'\t' 'NR == 1 { print $2; exit }' "$log")
      [[ "$ms" =~ ^[0-9]+$ ]] || die "the frame log's first line has no wall ms: $(head -1 "$log")"
      printf '%s\n' "$ms"
      return 0
    fi
    sleep 0.05
  done
  die "no frame in 180 s"
}

stop_app() {
  kill "$app_pid" 2>/dev/null
  for _ in $(seq 1 100); do kill -0 "$app_pid" 2>/dev/null || break; sleep 0.05; done
  kill -0 "$app_pid" 2>/dev/null && { kill -9 "$app_pid" 2>/dev/null; sleep 0.2; }
  wait "$app_pid" 2>/dev/null
  app_pid=""
}

cached_kib() { fincore --bytes --noheadings --output RES -- "$db" | awk '{ print int($1 / 1024) }'; }

if [ "$mode" = startup ]; then
  for run in $(seq 1 "$n"); do
    for temp in cold warm; do
      # Flushed first: dd iflag=nocache drops only CLEAN pages, and the run
      # before (an open migrates the copy, an autosave writes it) leaves
      # dirty ones, so without the sync a "cold" run read a cached file --
      # caught by its own cached_kib control (141,560 KiB, 2026-11-18).
      if [ "$temp" = cold ]; then
        sync "$db" "$db-wal" 2>/dev/null || sync "$db" || die "sync failed"
        dd if="$db" iflag=nocache count=0 status=none || die "dd failed"
      fi
      printf 'startup.%s.cached_kib\t%d\t%d\n' "$temp" "$run" "$(cached_kib)"
      log="$work/frames-$run-$temp.tsv"
      t0=$(now_ms)
      launch "$log"
      t1=$(first_frame "$log")
      # first_frame's die cannot end this shell from inside $( ).
      [[ "$t1" =~ ^[0-9]+$ ]] || die "startup.$temp run $run: no first-frame time (\"$t1\")"
      printf 'startup.%s\t%d\t%d\n' "$temp" "$run" $((t1 - t0))
      # Let it settle past the first frames before the next launch, so
      # this run's tail work (an autosave, the jobs thread) is not in
      # the next run's open.
      sleep 2
      stop_app
    done
  done
  exit 0
fi

if [ "$mode" = frames ]; then
  # frames: one app per run, at 1280x800, with BURL_UI_IDLE_FPS=60 so that
  # every ordinary frame is ~16.7 ms whether or not input is arriving:
  # at the default idle rate a quiet frame is 66 ms by design, and it
  # would read as a stall (frame-stall.sh pins it for the same reason).
  # Each scenario's frames are the frame-log lines that START between its
  # first input and 300 ms after its last, and each line's interval is a
  # sample of `frames.<scenario>`. `frames.<scenario>.stalls` counts the
  # intervals over two frames (33.4 ms) per run.
  #
  # Inputs are XTEST (`xdotool` with no --window): GLFW ignores the
  # XSendEvent that --window sends (memory, 2026-10-17). Every scenario
  # is checked to have DONE something -- the window before and after it
  # must differ (magick compare) -- because input that missed would
  # measure an idle window and pass as smooth.
  for c in magick import; do command -v "$c" >/dev/null || die "$c must be on PATH"; done
  # One plain launch records the notebook in the recents, which is where a
  # `burl://note/` link looks for the notebook that holds a note.
  launch "$work/frames-0.tsv"
  first_frame "$work/frames-0.tsv" >/dev/null
  sleep 2
  stop_app

  win=""
  find_window() {
    win=""
    for _ in $(seq 1 600); do
      win="$(DISPLAY="$disp" xdotool search --pid "$app_pid" --onlyvisible 2>/dev/null | head -1)"
      [ -n "$win" ] && return 0
      sleep 0.1
    done
    die "no window for pid $app_pid"
  }
  shot() { DISPLAY="$disp" import -window "$win" "$1" 2>/dev/null || die "import failed"; last_shot="$1"; }
  # Frames that start in [$2, $3], as `<measure>\t<run>\t<interval>`,
  # then per run: the stall count, `.slow_share` and `.max`.
  #
  # `.slow_share` is the percentage of the window's WALL TIME spent in
  # frames over 33.4 ms, and `.max` the longest frame. The per-frame
  # samples weigh every frame alike, so a median of them hides long
  # frames: typing into a slow note, 10 frames of 174-263 ms and 9 idle
  # ones of 16.7 read as a median of 16.7 (plan 1509, 2026-11-18). Time
  # weighting is what a person typing feels.
  #
  # The window runs on to the first frame that STARTS after $3, waited for
  # (up to 15 s), and includes it: a frame still running at $3 is in the
  # scenario, and a fixed cut would drop exactly the long one (the open
  # below lost a whole frame that way, 2026-11-18).
  # keep_window MEASURE FROM END: where each measure's frames start, in
  # $PERF_FRAMES_OUT/windows-<run>.tsv beside the frame log, so
  # perf/worst-frames.sh can say which window a slow frame was in and list
  # every stall in the windows a stall budget judges (burl-support2).
  keep_window() {
    [ -z "${PERF_FRAMES_OUT:-}" ] || { mkdir -p "$PERF_FRAMES_OUT" && printf '%s\t%s\t%s\n' "$1" "$2" "$3" >>"$PERF_FRAMES_OUT/windows-$run.tsv"; }
  }
  # host_mark WINDOW, then host_take WINDOW: how busy the host was between
  # the two, as perf/hoststat.sh's `<busy> <iowait> <steal>`.
  host_mark() { cat /proc/stat >"$work/stat-$1-a-$run" || die "host sample ($1): could not read /proc/stat"; }
  host_take() {
    local hs
    cat /proc/stat >"$work/stat-$1-b-$run" || die "host sample ($1): could not read /proc/stat"
    hs=$(bash "$here/hoststat.sh" "$work/stat-$1-a-$run" "$work/stat-$1-b-$run" 2>&1) || die "host sample ($1): $hs"
    echo "$hs"
  }
  window_frames() {
    local measure=$1 from=$2 to=$3 log=$4 end=""
    for _ in $(seq 1 300); do
      end=$(awk -F'\t' -v b="$to" '$2 > b { print $2; exit }' "$log")
      [ -n "$end" ] && break
      sleep 0.05
    done
    [ -n "$end" ] || die "$measure: the app drew no frame for 15 s after its window"
    keep_window "$measure" "$from" "$end"
    awk -F'\t' -v m="$measure" -v r="$run" -v a="$from" -v b="$end" '
      $2 >= a && $2 <= b {
        printf "%s\t%d\t%s\n", m, r, $3
        all += $3; if ($3 > 33.4) { s++; slow += $3 }; if ($3 > mx) mx = $3; c++
      }
      END {
        printf "%s.stalls\t%d\t%d\n", m, r, s + 0
        printf "%s.slow_share\t%d\t%.1f\n", m, r, (all > 0 ? 100 * slow / all : 0)
        printf "%s.max\t%d\t%.1f\n", m, r, mx + 0
        if (c < 3) exit 1
      }' "$log" \
      || die "$measure: fewer than 3 frames in its window -- the app was not drawing"
  }
  # Pixels that differ between two shots, inside GEOM (WxH+X+Y) when given:
  # each scenario is judged on the pane it targets, so input that missed
  # that pane and moved something else cannot pass (burl-support, 2026-11-18).
  # A magick error reads as 0, which fails closed in `changed`.
  #
  # Prints the count, or "ERR: <why>" when the compare could not be made.
  # It runs inside $( ), where a die would end only the subshell, so the
  # callers check the shape. Both failures used to read as a value
  # (burl-support2, 2026-11-19): a failed compare printed its error text,
  # whose int() is 0, so unchanged() PASSED on a broken instrument; and a
  # failed crop left the compare on the whole window, so changed() could
  # pass on a change outside the pane it targets.
  differ() {
    local a=$1 b=$2 geom=${3:-} out rc=0
    if [ -n "$geom" ]; then
      magick "$a" -crop "$geom" +repage "$work/crop-a.png" 2>/dev/null \
        && magick "$b" -crop "$geom" +repage "$work/crop-b.png" 2>/dev/null \
        || { echo "ERR: the crop to $geom failed"; return 0; }
      # A geometry outside the image is only a warning, exit 0, and a 1x1
      # crop whose compare reads 0: the crop has to be the size asked for.
      [ "$(magick identify -format '%wx%h' "$work/crop-a.png" 2>/dev/null)" = "${geom%%+*}" ] \
        && [ "$(magick identify -format '%wx%h' "$work/crop-b.png" 2>/dev/null)" = "${geom%%+*}" ] \
        || { echo "ERR: the crop to $geom is not ${geom%%+*} (the pane is outside the shot)"; return 0; }
      a=$work/crop-a.png b=$work/crop-b.png
    fi
    # compare exits 0 when the images match, 1 when they differ, 2 on an
    # error; its AE count is the first word of what it prints.
    out=$(magick compare -metric AE "$a" "$b" null: 2>&1) || rc=$?
    if [ "$rc" -gt 1 ] || ! [[ "${out%% *}" =~ ^[0-9]+([.][0-9]+)?(e[+]?[0-9]+)?$ ]]; then
      echo "ERR: compare exited $rc: ${out:0:200}"
      return 0
    fi
    awk -v v="${out%% *}" 'BEGIN { printf "%d\n", v }'
  }
  # The window's panes at 1280x800: the tree left of x=378, the body from
  # 380 to the context column at 1050, the footer's mode badge (nav, src,
  # edit) near its right end.
  TREE=376x770+0+0 BODY=668x770+382+0 BADGE=80x20+1120+780
  # BADGE is where the mode badge sits while the save status is short
  # ("saved 02:00"): the badges are laid out leftward from the status
  # text, so a long status ("unsaved - autosave in 4s") moves them about
  # 70 px left. A fixed crop can say the footer changed, not which mode
  # it shows. highlight_box finds the highlighted badge (its blue fill,
  # srgb(102,191,255)) anywhere in the footer's right half and prints its
  # geometry, or nothing; same_highlight compares two shots' highlighted
  # badges pixel for pixel, wherever each sits (measured on the 16-cpu
  # box: "nav" 29x16, "src" 25x16; nav against nav after a 71 px shift
  # read 0 px, nav against src 160).
  highlight_box() {
    local g
    g=$(magick "$1" -crop 480x20+800+780 +repage -fill black -fuzz 3% +opaque "srgb(102,191,255)" \
      -fill white -opaque "srgb(102,191,255)" -trim -format "%wx%h+%[fx:page.x+800]+%[fx:page.y+780]" info: 2>/dev/null) || return 0
    # An image with no badge trims to 1x1; a badge is far wider.
    [ "${g%%x*}" -ge 10 ] 2>/dev/null && echo "$g"
  }
  same_highlight() {
    local ga gb d
    ga=$(highlight_box "$1"); gb=$(highlight_box "$2")
    [ -n "$ga" ] && [ -n "$gb" ] || die "$3: no highlighted mode badge in the footer (${ga:-none} / ${gb:-none})"
    [ "${ga%%+*}" = "${gb%%+*}" ] || die "$3: the highlighted badge is ${gb%%+*}, not ${ga%%+*} -- another mode"
    magick "$1" -crop "$ga" +repage "$work/hl-a.png" && magick "$2" -crop "$gb" +repage "$work/hl-b.png" \
      || die "$3: the badge crop failed"
    d=$(differ "$work/hl-a.png" "$work/hl-b.png")
    [[ "$d" =~ ^[0-9]+$ ]] || die "$3: the pixel compare failed: $d"
    [ "$d" -eq 0 ] || die "$3: the highlighted badge differs from the one expected ($d px) -- another mode"
  }
  changed() {
    local d
    d=$(differ "$1" "$2" "${4:-}")
    [[ "$d" =~ ^[0-9]+$ ]] || die "$3: the pixel compare failed: $d"
    [ "$d" -gt 0 ] || die "$3: the ${4:+targeted pane of the }window did not change -- the input missed, refusing to report an idle window as smooth"
  }
  unchanged() {
    local d
    d=$(differ "$1" "$2" "$4")
    [[ "$d" =~ ^[0-9]+$ ]] || die "$3: the pixel compare failed, so nothing shows the other pane stayed still: $d"
    [ "$d" -eq 0 ] || die "$3: a pane the input was not aimed at changed ($d px) -- the input went somewhere else"
  }
  x() { DISPLAY="$disp" xdotool "$@"; }

  for run in $(seq 1 "$n"); do
    log="$work/frames-$run.tsv"
    # Nothing held over from the last run: a key or button left down in this
    # Xvfb makes the next app redraw every frame as if input were arriving
    # (burl-repaint's trap 2, plan 281). With no --window, so it reaches
    # the server even when the window that took the press is gone.
    x keyup Return Escape ctrl q 2>/dev/null; x mouseup 1 2>/dev/null
    # A burl://note/ argument names its notebook through the recents, so
    # it is passed alone, without the path.
    : >"$log"
    env DISPLAY="$disp" BURL_UI_WINDOW=1280x800 BURL_UI_FRAME_LOG="$log" BURL_UI_IDLE_FPS=60 \
      "$BURL_UI" "burl://note/$scroll_note" >>"$work/app.log" 2>&1 &
    app_pid=$!
    first_frame "$log" >/dev/null
    find_window
    sleep 3
    # A test hook, to prove the window report: BURL_PERF_TEST_KILL=<signal name> sends that signal to the app in run 1,
    # and the run must then say what happened to it (the self-test in perf/flake-module.nix). Unset, nothing happens.
    if [ -n "${BURL_PERF_TEST_KILL:-}" ] && [ "$run" = 1 ]; then echo "test hook: sending SIG$BURL_PERF_TEST_KILL to the app" >&2; kill -"$BURL_PERF_TEST_KILL" "$app_pid"; sleep 1; fi

    # idle: the baseline, no input. The host is sampled across it, and
    # across the scroll and tree windows below (perf/hoststat.sh): the
    # 1-minute load lags, and two 16-cpu stall failures were not separated
    # by it (plan 1509). host_mark and host_take read /proc/stat with cat,
    # not cp: cp keeps its read-only mode, so the next run's cp over it
    # failed and every run re-read run 1's pair (the first box run read
    # 39.5 and 12.2 five times). One pair per window per run.
    host_mark idle
    t0=$(now_ms); sleep 3; t1=$(now_ms)
    # In $( ) a die ends only the subshell, after printing why.
    hs=$(host_take idle) || exit 2
    read -r h_busy h_iowait h_steal <<<"$hs"
    printf 'host.busy\t%d\t%s\nhost.iowait\t%d\t%s\nhost.steal\t%d\t%s\n' "$run" "$h_busy" "$run" "$h_iowait" "$run" "$h_steal"
    printf 'host.load1\t%d\t%s\n' "$run" "$(cut -d' ' -f1 /proc/loadavg)"
    window_frames frames.idle "$t0" "$t1" "$log"
    # Plan 1509 IDLECPU: an idle window draws nothing. The frame log's fifth
    # column says whether a pass drew (`FrameRing.columns`); the quiet
    # passes between are logged too, so the window still has its frames.
    awk -F'\t' -v r="$run" -v a="$t0" -v b="$t1" '$2 >= a && $2 <= b && $5 == 1 { d++ }
      END { printf "frames.idle.redraws\t%d\t%d\n", r, d + 0 }' "$log"

    # scroll: 40 wheel notches down over the note's body, 60 ms apart.
    x mousemove 820 420
    shot "$work/scroll-a-$run.png"
    host_mark scroll
    t0=$(now_ms)
    for _ in $(seq 1 40); do x click 5; sleep 0.06; done
    t1=$(now_ms)
    # After the window's 300 ms tail, which window_frames counts too: the
    # driver's own fork stays out of the window it samples (burl-support2).
    sleep 0.3
    hs=$(host_take scroll) || exit 2
    printf 'host.busy.scroll\t%d\t%s\n' "$run" "${hs%% *}"
    shot "$work/scroll-b-$run.png"
    changed "$work/scroll-a-$run.png" "$work/scroll-b-$run.png" scroll "$BODY"
    window_frames frames.scroll "$t0" $((t1 + 300)) "$log"

    # type: a click gives the body the caret, Enter enters the editor
    # (`#update_read_keys`), then 114 characters typed 25 ms apart. The
    # click and the Enter are held: raylib reads button and key state once
    # a frame, so a press and release inside one frame is never seen.
    # (Typed characters arrive through GLFW's char queue and need no hold.)
    # The click is held 250 ms, not 50: on the synthetic 3,000-line note a
    # frame is longer than 50 ms, and a 50 ms press fell inside one
    # (2026-11-18). Enter is held until the mode badge changes, with a
    # ceiling (hold.sh): a fixed 250 ms still fell inside one frame on the
    # AWS box under load (plan 1509, the held-key item). The hold compares
    # against a shot taken after the click, so a badge the click moved
    # cannot end it before Enter is seen.
    # Xvfb has no window manager to give the window keyboard focus.
    x windowfocus --sync "$win"
    shot "$work/type-0-$run.png"
    x mousemove 820 300 mousedown 1; sleep 0.25; x mouseup 1; sleep 0.5
    shot "$work/type-c-$run.png"
    hold_until_changed "keydown $type_key" "keyup $type_key" "$work/type-c-$run.png" "$BADGE" "type: entering the editor" type.hold "$run"
    sleep 1
    shot "$work/type-a-$run.png"
    # Entered the editor: the footer's mode badge moved off "nav". Then the
    # typing must change the body and leave the tree alone -- keys that
    # reached the tree instead (type-ahead) would change the window too.
    changed "$work/type-0-$run.png" "$work/type-a-$run.png" "type: entering the editor" "$BADGE"
    t0=$(now_ms)
    x type --delay 25 "the quick brown fox jumps over the lazy dog while a frame is timed, "
    x type --delay 25 "and every keystroke is one more line of input."
    t1=$(now_ms); sleep 0.3
    shot "$work/type-b-$run.png"
    changed "$work/type-a-$run.png" "$work/type-b-$run.png" type "$BODY"
    unchanged "$work/type-a-$run.png" "$work/type-b-$run.png" type "$TREE"
    # To the end of the typing, not 300 ms past it: the idle frames after
    # the last key are not typing, and they padded the per-frame samples.
    window_frames frames.type "$t0" "$t1" "$log"
    # Leaving the editor is held until the badge is back on "nav", as
    # entering it is (hold.sh). A tap was a press and release inside one
    # frame, and on the 3,000-line note raylib missed it about 4 runs in
    # 10: the editor stayed open, and the next open (the 1,500-row table)
    # paid for closing it and committing the typing, 960-1090 ms against
    # 320-430 (plan 1509, the table bimodality item: with no Escape 10 of
    # 10 opens were slow, with a held one 10 of 10 were fast).
    # leave.frame: the slowest frame from the Escape to the first frame
    # that starts 1.5 s after it, as an open's window is closed. Leaving
    # the editor on the 3,000-line note redraws it, about 790-860 ms in one
    # frame on the 16-cpu box (plan 1509). Recorded, not judged, until Paul
    # sets a target (burl-coordinator, 2026-11-19).
    leave_t0=$(now_ms)
    # The hold watches the highlighted "src" badge where type-b shows it:
    # the typing has made the status long, so BADGE no longer covers the
    # badges. Escape moves the highlight off it. Then the highlighted badge
    # must be the "nav" one type-0 shows before the click, wherever the
    # status has moved it, or something else ended the hold and Escape may
    # not have been seen (burl-support2).
    src_box=$(highlight_box "$work/type-b-$run.png")
    [ -n "$src_box" ] || die "type: no highlighted mode badge in the footer while editing"
    hold_until_changed "keydown Escape" "keyup Escape" "$work/type-b-$run.png" "$src_box" "type: leaving the editor" leave.hold "$run"
    shot "$work/type-n-$run.png"
    same_highlight "$work/type-0-$run.png" "$work/type-n-$run.png" "type: back on nav after Escape"
    sleep 1
    leave_end=""
    for _ in $(seq 1 300); do
      leave_end=$(awk -F'\t' -v b=$((leave_t0 + 1500)) '$2 > b { print $2; exit }' "$log")
      [ -n "$leave_end" ] && break
      kill -0 "$app_pid" 2>/dev/null || die "burl exited while leaving the editor"
      sleep 0.05
    done
    [ -n "$leave_end" ] || die "leaving the editor: the app drew no frame for 15 s after the Escape"
    keep_window leave.frame "$leave_t0" "$leave_end"
    awk -F'\t' -v r="$run" -v a="$leave_t0" -v b="$leave_end" '
      $2 > a && $2 <= b && $3 > worst + 0 { worst = $3 }
      END { if (worst == "") exit 1; printf "leave.frame\t%d\t%s\n", r, worst }' "$log" \
      || die "leaving the editor: no frames after the Escape"

    # open: each note handed to the running app by link, as a click on a
    # burl:// link elsewhere would. `open.handoff` is how long the
    # delivering burl-ui process takes to return (start-up of that client
    # included), and `open.frame` the slowest frame starting in the 1.5 s
    # after the hand-off: an UPPER bound on what the open cost a frame.
    #
    # There is no "time until the note is on screen" here. An earlier
    # `open.lag` took the start of the frame after the slowest one, and on
    # the real notebook, where no open frame was over 29 ms, the slowest was
    # whichever ordinary frame came last: half its samples read ~1,580 ms
    # for a window that closes at 1,500 (2026-11-18). Naming the frame that
    # draws the note needs the app to say so, a span or a frame-log mark.
    #
    # open_note ITEM [MEASURE]: ITEM is SID or LABEL=SID. With no MEASURE it
    # prints open.handoff, open.frame and, for LABEL=SID, open.frame.LABEL.
    # With MEASURE it prints that one measure only ("-": none), so a step
    # that hands a note over for its own reason leaves those three alone.
    open_note() {
      local item=$1 measure=${2:-} label="" sid=$1 t0 end
      # LABEL=SID also reports this open on its own, as open.frame.LABEL,
      # so a budget can name one note's open (the 1,500-row table) instead
      # of the slowest of all of them (plan 1509 slice 2).
      case $item in *=*) label=${item%%=*} sid=${item#*=} ;; esac
      shot "$work/open-a-$run.png"
      t0=$(now_ms)
      # Under a timeout: a hand-off that finds no socket starts a second
      # burl, which never exits (instance.cr), and would hang the run.
      timeout 10 env DISPLAY="$disp" "$BURL_UI" "burl://note/$sid" >>"$work/app.log" 2>&1 \
        || die "the hand-off of $sid did not return 0 in 10 s: $(tail -3 "$work/app.log")"
      [ -n "$measure" ] || printf 'open.handoff\t%d\t%d\n' "$run" $(($(now_ms) - t0))
      # The window closes at the first frame that STARTS after t0 + 1.5 s,
      # waited for, and that frame's interval is in it: an open whose one
      # frame outlasts 1.5 s (the 1,500-row table did, on a box loaded by a
      # full check, 2026-11-18) would otherwise leave no frame in a fixed
      # window and read as no open at all. The shot waits for the same
      # frame, so a slow open is not taken for a missed one.
      sleep 1.5
      end=""
      for _ in $(seq 1 300); do
        end=$(awk -F'\t' -v b=$((t0 + 1500)) '$2 > b { print $2; exit }' "$log")
        [ -n "$end" ] && break
        kill -0 "$app_pid" 2>/dev/null || die "burl exited during the open of $sid"
        sleep 0.05
      done
      [ -n "$end" ] || die "open $sid: the app drew no frame for 15 s after the hand-off"
      case $measure in -) keep_window open.setup "$t0" "$end" ;; *) keep_window "${measure:-open.frame${label:+.$label}}" "$t0" "$end" ;; esac
      shot "$work/open-b-$run.png"
      changed "$work/open-a-$run.png" "$work/open-b-$run.png" "open $sid"
      awk -F'\t' -v r="$run" -v l="$label" -v m="$measure" -v a="$t0" -v b="$end" '
        $2 > a && $2 <= b && $3 > worst + 0 { worst = $3 }
        END {
          if (worst == "") exit 1
          if (m == "") {
            printf "open.frame\t%d\t%s\n", r, worst
            if (l != "") printf "open.frame.%s\t%d\t%s\n", l, r, worst
          } else if (m != "-") printf "%s\t%d\t%s\n", m, r, worst
        }' "$log" \
        || die "open $sid: no frames after the hand-off"
    }
    for item in "${open_notes[@]}"; do open_note "$item"; done

    # tree: 40 wheel notches over the tree. After the opens, because an
    # open expands the path to its note: the real notebook's tree, folded
    # as it opens, fits the window and does not scroll at all, which the
    # cropped compare caught (2026-11-18). If the tree still fits, the run
    # fails rather than time an idle pane.
    x mousemove 120 420
    shot "$work/tree-a-$run.png"
    host_mark tree
    t0=$(now_ms)
    for _ in $(seq 1 40); do x click 5; sleep 0.06; done
    t1=$(now_ms)
    sleep 0.3
    hs=$(host_take tree) || exit 2
    printf 'host.busy.tree\t%d\t%s\n' "$run" "${hs%% *}"
    shot "$work/tree-b-$run.png"
    changed "$work/tree-a-$run.png" "$work/tree-b-$run.png" tree "$TREE"
    window_frames frames.tree "$t0" $((t1 + 300)) "$log"

    # dirty: switching notes with the editor open and the typing not yet
    # committed, which a person who follows a link mid-edit does. The long
    # note is handed over again, entered, and given a few characters; then
    # the last open note (the small one) is handed over, and the slowest
    # frame after that hand-off is `open.frame.dirty`: the switch commits
    # the edit. The small note opens in about one frame, so the measure is
    # mostly the commit. It was hidden in open.frame.table, about 650 ms,
    # whenever the type step's Escape was missed (plan 1509, the table
    # bimodality item). Recorded, not judged: Paul, 2026-11-19, "Record
    # it, I'll set a target later".
    # With no OPEN_NOTE there is no note to switch to.
    if [ "${#open_notes[@]}" -gt 0 ]; then
      dirty_target=${open_notes[${#open_notes[@]}-1]}
      for item in "${open_notes[@]}"; do case $item in small=*) dirty_target=$item ;; esac; done
      open_note "$scroll_note" -
      x windowfocus --sync "$win"
      x mousemove 820 300 mousedown 1; sleep 0.25; x mouseup 1; sleep 0.5
      shot "$work/dirty-c-$run.png"
      hold_until_changed "keydown $type_key" "keyup $type_key" "$work/dirty-c-$run.png" "$BADGE" "dirty: entering the editor"
      sleep 0.5
      shot "$work/dirty-a-$run.png"
      typed=$(now_ms)
      x type --delay 25 "an edit not yet committed "
      # The switch is handed over inside the body autosave's 1.5 s
      # (`Autosaver.new(idle_seconds: 1.5)`, app.cr): later, the autosave
      # commits the typing first, and this measure times the autosave's
      # frame, not the switch's commit (plan 1509, burl-coordinator's
      # ruling, 2026-11-20; open.frame.dirty's series breaks here). So the
      # shot that proves the typing landed is taken at once and compared
      # after the switch, and the frame log is asked below whether the
      # autosave ran first.
      sleep 0.1
      shot "$work/dirty-b-$run.png"
      open_note "${dirty_target#*=}" open.frame.dirty
      changed "$work/dirty-a-$run.png" "$work/dirty-b-$run.png" "dirty: typing" "$BODY"
      unchanged "$work/dirty-a-$run.png" "$work/dirty-b-$run.png" "dirty: typing" "$TREE"
      # The run fails, rather than timing the race, when the autosave's
      # flush (the log's 17th field, FrameTrace's Flush) ran in any frame
      # between the typing and the hand-off's frame (the first since the
      # typing to carry a note, field 11): on a box too slow to switch
      # inside 1.5 s this step would otherwise go back to timing the race,
      # and say nothing.
      autosaved=$(awk -F'\t' -v t="$typed" '
        $2 < t { next }
        $11 != "-" { handed = 1; exit }
        $17 > 0 && !hit { hit = sprintf("frame %s, a flush of %s ms", $1, $17) }
        END { if (!handed) print "none"; else if (hit) print hit }' "$log")
      [ "$autosaved" != none ] || die "dirty: no frame since the typing carries the hand-off's note"
      [ -z "$autosaved" ] || die "dirty: the body autosave committed the typing before the switch ($autosaved); open.frame.dirty would time the autosave, not the switch's commit"
    fi
    stop_app
    # The run's frame log, kept beside the summary when PERF_FRAMES_OUT is
    # set (run.sh sets it), so a red stall budget leaves the frames it
    # counted: perf/worst-frames.sh reads them (plan 1509).
    if [ -n "${PERF_FRAMES_OUT:-}" ]; then mkdir -p "$PERF_FRAMES_OUT" && cp "$log" "$PERF_FRAMES_OUT/frames-$run.tsv"; fi
  done
  exit 0
fi

# pickup
[ -n "${BURL_MCP:-}" ] && [ -x "$BURL_MCP" ] || die "set BURL_MCP to the built binary"
command -v socat >/dev/null || die "socat must be on PATH"
port=$((43280 + ${disp#:} - 90))
bash "$collector" "$port" "$work/spans" >"$work/collector.log" 2>&1 &
collector_pid=$!
log="$work/frames-pickup.tsv"
launch "$log" BURL_TRACE=1 "BURL_TRACE_ENDPOINT=http://127.0.0.1:$port"
first_frame "$log" >/dev/null
sleep 5
BURL_TRACE=1 BURL_TRACE_ENDPOINT="http://127.0.0.1:$port" perl "$here/mcp-latency.pl" --pickup "$BURL_MCP" "$db" "$n" "$gap" \
  >"$work/writes.tsv" 2>"$work/mcp.log" || die "pickup writer failed: $(tail -3 "$work/mcp.log")"
# The span batch is exported on a timer; give it time to land.
sleep 6
stop_app
[ "$(wc -l <"$work/writes.tsv")" -eq "$n" ] || die "expected $n writes, got $(wc -l <"$work/writes.tsv")"
ls "$work/spans"/*.json >/dev/null 2>&1 || die "the collector received nothing: tracing did not reach it"
perl "$here/pickup-match.pl" "$work/writes.tsv" "$log" "$work"/spans/*.json
