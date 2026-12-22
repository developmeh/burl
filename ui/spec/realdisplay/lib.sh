# realdisplay: helper
# Shared scaffolding for a real-display pass (#428).
#
# `BURL_UI_SCRIPT` dispatches straight into `App#build_actions` and never
# touches raylib's keyboard or mouse pipeline, so every render scenario
# is **structurally blind** to anything that only exists there. HANDOFF
# says so in general. This file is what makes the exception runnable:
# a private Xvfb, a real binary, a real pointer and real keys.
#
# It is sourced rather than executed, and it owns only the scaffolding
# -- launch, bind, refuse, control -- so that #334's perf suite reuses
# this rather than building a second Xvfb harness beside it. A case file
# sources it, calls `rd_start`, and asserts.
#
# ## Why this is a `just` recipe and NOT part of `nix flake check`
#
# Decided in #428 and confirmed by this harness's own behaviour: it is
# **timing-bound by construction**. `rd_assert_hold_margin` measured
# 0.380s against burl's 0.35s key-repeat threshold while an unrelated
# `rustc` held the box, and refused the run. This repo runs several
# worktrees' checks at once *by design* (#233, #379), so in `flake check`
# that refusal would fire routinely -- and a gate that refuses under
# normal conditions is one people learn to re-run until it passes.
# Correct, and correct in a way that makes it unfit for a gate.
#
# ## The four traps this file closes, each paid for
#
# 1. **A fast click does nothing.** `xdotool click` changed **0 pixels**
#    on the tree; the same gesture with a 0.25s hold changed **37,114**.
#    The events arrived either way -- the pacer flipped 66.667ms to
#    16.667ms and back -- but raylib polls once a frame, so a press and
#    release inside one frame is a transition the app never observes.
#    Every gesture here holds.
# 2. **A window matcher is a pattern matcher.** `xdotool search --class`
#    has matched Paul's own open notebook and driven clicks into it. This
#    binds by the pid it launched, asserts the binding with
#    `getwindowpid`, and **refuses rather than falling back**. Measured
#    live: a stray `burl-ui` on `:0` with 94 minutes of uptime was
#    running during this harness's development.
# 3. **`mousemove` on a bare Xvfb with no window returns 0 and does
#    nothing** -- the one member of that family that reports success. The
#    window is asserted before any pointer call.
# 4. **A verdict off a pipe.** `xdpyinfo | grep -q GLX` can fail
#    *because* it succeeded (#233). Every read here goes through a file.
set -uo pipefail

RD_HOLD="${RD_HOLD:-0.25}"
RD_REPEAT_THRESHOLD=0.35

rd_die()  { echo "FAIL: $*" >&2; exit 1; }
rd_note() { echo "  $*"; }

rd_cleanup() {
  RD_DISP=""
  [ -n "${RD_APP_PID:-}"  ] && kill "$RD_APP_PID"  2>/dev/null
  # After the app, never before it: see `rd_sql_write`.
  [ -n "${RD_WRITER_PID:-}" ] && kill "$RD_WRITER_PID" 2>/dev/null
  [ -n "${RD_XVFB_PID:-}" ] && kill "$RD_XVFB_PID" 2>/dev/null
  [ -n "${RD_WORK:-}"     ] && rm -rf "$RD_WORK"
  return 0
}

# The pid of the process listening on display $1's sockets, as the kernel
# gives it to a client that connects, one a line: the abstract socket and
# the one under /tmp, which two servers can hold separately.
rd_display_owners() { # :N
  perl -MSocket -e '
    for my $path ("\0/tmp/.X11-unix/X$ARGV[0]", "/tmp/.X11-unix/X$ARGV[0]") {
      socket(my $s, AF_UNIX, SOCK_STREAM, 0) or die "socket: $!\n";
      connect($s, pack("S a*", AF_UNIX, $path)) or next;
      my $cred = getsockopt($s, SOL_SOCKET, SO_PEERCRED) or die "SO_PEERCRED: $!\n";
      print unpack("i", $cred), "\n";
    }' "${1#:}" | sort -u
}

# Starts an Xvfb of our own, $1 for a screen, on the first free display
# from :90, and leaves `$RD_DISP` and `$RD_XVFB_PID`.
#
# A free number is one with no lock file, and that is not proof: a server
# can be there without its lock. Our Xvfb then dies, the other one
# answers, and burl would open, and be clicked, on somebody else's
# display. So the display has to belong to the pid started here, and to no
# other; if it does not, the next number is tried, five in all.
rd_start_xvfb() { # WxHx24
  local d owners tries=0
  command -v perl >/dev/null || rd_die "perl not on PATH -- it is what asks a display who owns it"
  RD_DISP=""
  # Never reuse a display this process has already used. A second
  # `rd_start` after an `rd_cleanup` would otherwise pick the same
  # number while the old Xvfb was still releasing it, and the new server
  # and the dying one fight over it -- which surfaces as `BadWindow` on
  # `X_SendEvent` and a case that fails for a reason nothing on screen
  # explains. Measured: the manifest case did exactly this.
  for d in $(seq 90 99); do
    [ -e "/tmp/.X${d}-lock" ] && continue
    case " ${RD_USED_DISPLAYS:-} " in *" :$d "*) continue ;; esac
    [ "$tries" -lt 5 ] || break
    tries=$((tries + 1))
    RD_USED_DISPLAYS="${RD_USED_DISPLAYS:-} :$d"
    Xvfb ":$d" -screen 0 "$1" +extension GLX >"$RD_WORK/xvfb.log" 2>&1 &
    RD_XVFB_PID=$!
    owners=""
    for _ in $(seq 1 50); do
      if DISPLAY=":$d" xdpyinfo >"$RD_WORK/xdpy.txt" 2>&1; then
        owners="$(rd_display_owners ":$d")"
        break
      fi
      kill -0 "$RD_XVFB_PID" 2>/dev/null || break
      sleep 0.1
    done
    if [ "$owners" = "$RD_XVFB_PID" ]; then
      RD_DISP=":$d"
      return 0
    fi
    rd_note "display :$d is not ours (pid ${owners:-none} answers, we started $RD_XVFB_PID) -- trying the next"
    kill "$RD_XVFB_PID" 2>/dev/null
    RD_XVFB_PID=""
  done
  rd_die "no display of our own after $tries tries between :90 and :99; the last Xvfb said: $(tail -3 "$RD_WORK/xvfb.log" 2>/dev/null)"
}

# What burl said when it did not start. A log this short is given whole: its
# last lines are only advice when burl could not open a window, and the line
# that says so comes before them. A long one is given as its two ends.
rd_launch_error() { # LOG
  if [ "$(wc -l <"$1")" -le 30 ]; then
    cat "$1"
  else
    head -20 "$1"
    echo "..."
    tail -10 "$1"
  fi
}

# Launches Xvfb and burl, binds to our own window, and leaves
# `$RD_DISP`, `$RD_WIN`, `$RD_APP_PID`, `$RD_DB` and `$RD_WORK` set.
rd_start() {
  RD_XDOTOOL="$(command -v xdotool)" || rd_die "xdotool not on PATH -- enter the shell ONCE; wrapping each call in \`nix shell\` is what #428 blames for a hold stretching past the repeat threshold"
  RD_IMPORT="$(command -v import)"   || rd_die "imagemagick's import not on PATH"
  command -v sqlite3 >/dev/null      || rd_die "sqlite3 not on PATH -- the database is the strong assertion here"
  [ -n "${BURL_UI:-}" ] || rd_die "set BURL_UI to the built binary (nix build .#burl-ui)"
  [ -x "$BURL_UI" ]     || rd_die "BURL_UI=$BURL_UI is not executable"

  RD_WORK="$(mktemp -d)"
  trap rd_cleanup EXIT

  rd_start_xvfb "${RD_WINDOW:-800x450}x24"
  grep -q "^    GLX$" "$RD_WORK/xdpy.txt" || rd_die "Xvfb came up without GLX"
  rd_note "display $RD_DISP up, GLX present (read off a file, never a pipe -- #233)"

  # A path that does not exist yet: burl seeds the demo tree itself,
  # exactly as `harness.sh` does. So a failure here is comparable against
  # a scenario there, because both start from one world.
  #
  # `RD_NO_PATH=1` launches with no path instead, which is the in-memory
  # session `ui.cr` opens for a bare `burl`: an empty tree and no file.
  # `RD_DB` is still set, but nothing is ever written there. It runs from
  # inside `$RD_WORK`, so the untitled path is the work dir's and never a
  # file of the caller's, and so `BURL_UI` must be an absolute path.
  #
  # `RD_SEED=<file>` opens a copy of that notebook instead of the demo,
  # for a case whose other side has to share its history.
  #
  # `RD_RUN_IN=<command>` runs burl under that command, which must exec it
  # (so `$!` stays burl's pid): `nsenter --net=/proc/<pid>/ns/net` puts a
  # second burl on another network namespace's address, for a case with two
  # burls on one network (PAIR-PERSON's person-pair-gesture.sh). Split on
  # spaces, so it names no path with one.
  #
  # `RD_DB_AT=<path>` opens that path itself, outside `$RD_WORK`, so a
  # second `rd_start` after an `rd_cleanup` opens the same file: what
  # burl remembers about a file is keyed on its real path (SHADER-TRUST's
  # Enable, which has to survive a restart).
  RD_DB="${RD_DB_AT:-$RD_WORK/probe.burl}"
  if [ -n "${RD_SEED:-}" ]; then
    cp "$RD_SEED" "$RD_DB" || rd_die "could not copy RD_SEED=$RD_SEED"
  fi
  # `RD_MENU_PROBE=1` reads the File menu's rows before the app starts,
  # for `rd_file_menu`: see `rd_probe_file_menu`.
  RD_FILE_MENU=""
  [ -n "${RD_MENU_PROBE:-}" ] && rd_probe_file_menu
  if [ -n "${RD_NO_PATH:-}" ]; then
    (cd "$RD_WORK" && BURL_UI_WINDOW="${RD_WINDOW:-800x450}" DISPLAY="$RD_DISP" exec "$BURL_UI") >"$RD_WORK/app.log" 2>&1 &
  else
    # shellcheck disable=SC2086 # RD_RUN_IN is a command prefix, split on purpose
    BURL_UI_WINDOW="${RD_WINDOW:-800x450}" DISPLAY="$RD_DISP" ${RD_RUN_IN:-} "$BURL_UI" "$RD_DB" >"$RD_WORK/app.log" 2>&1 &
  fi
  RD_APP_PID=$!

  RD_WIN=""
  for _ in $(seq 1 100); do
    kill -0 "$RD_APP_PID" 2>/dev/null || rd_die "burl exited: $(rd_launch_error "$RD_WORK/app.log")"
    RD_WIN="$(DISPLAY="$RD_DISP" "$RD_XDOTOOL" search --pid "$RD_APP_PID" --onlyvisible 2>/dev/null | head -1)"
    [ -n "$RD_WIN" ] && break
  done
  [ -n "$RD_WIN" ] || rd_die "no window for pid $RD_APP_PID -- REFUSING to fall back to a search by class or name"
  owner="$(DISPLAY="$RD_DISP" "$RD_XDOTOOL" getwindowpid "$RD_WIN" 2>/dev/null)"
  [ "$owner" = "$RD_APP_PID" ] || rd_die "window $RD_WIN belongs to pid $owner, not $RD_APP_PID"
  rd_note "window $RD_WIN bound to pid $RD_APP_PID and asserted"
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" windowactivate --sync "$RD_WIN" 2>/dev/null
  sleep 2
}

# --- gestures, all of which HOLD -------------------------------------
rd_key() {
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" keydown --window "$RD_WIN" "$1"
  sleep "$RD_HOLD"
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" keyup --window "$RD_WIN" "$1"
  sleep 0.5
}
rd_click() {
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" mousemove --sync --window "$RD_WIN" "$1" "$2"
  sleep 0.1
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" mousedown --window "$RD_WIN" "${3:-1}"
  sleep "$RD_HOLD"
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" mouseup --window "$RD_WIN" "${3:-1}"
  sleep 0.5
}
rd_shot() {
  DISPLAY="$RD_DISP" "$RD_IMPORT" -window "$RD_WIN" "$RD_WORK/$1.png" 2>/dev/null
  # A failed capture and an absent thing both measure zero, and zero is
  # the passing answer for most checks here. So the capture asserts
  # itself rather than quietly satisfying them.
  [ -s "$RD_WORK/$1.png" ] || rd_die "capture '$1' produced no file -- every absence check after this would pass on nothing"
}
rd_diff()   { compare -metric AE "$RD_WORK/$1.png" "$RD_WORK/$2.png" null: 2>&1 | head -1; }
# Reads, READ-ONLY. A plain `sqlite3 "$RD_DB"` opens read-write and, on
# closing, deletes the app's -wal and -shm (see `rd_sql_write` for the
# mechanism and what it costs); a `mode=ro` connection cannot.
# `sql-helpers-selftest.sh` is red on the plain form and green on this.
rd_sql()    { sqlite3 "file:$RD_DB?mode=ro" "$1"; }

# A second WRITER on the live file -- an outside delete, an outside lock --
# on ONE read-write connection, opened on first use and held until
# `rd_cleanup` has killed the app. Prints any rows the statement returns.
#
# Held, because closing it is the hazard: a read-write sqlite3 connection
# that closes while it can take the database's EXCLUSIVE lock believes it
# is the last one, checkpoints, and DELETES the -wal and -shm the app
# still has open (`ls -l /proc/$RD_APP_PID/fd` shows them "(deleted)").
# From then on the app shares nothing with the file: every later outside
# write is invisible to it, and its own writes go to an orphaned WAL.
# Measured in lane-decorate, 2026-10-07: the first outside write was
# followed and every one after it was not.
#
# Refuses to START inside `$(...)`: the coprocess would belong to that
# subshell and close when it exits, which is the hazard itself. Start it
# at top level (a bare `rd_sql_write "SELECT 1"`); after that a
# substitution inherits the pipes and is fine.
rd_sql_write() { # sql
  if [ -z "${RD_WRITER_PID:-}" ]; then
    [ "$BASHPID" = "$$" ] || rd_die "rd_sql_write first called inside \$(...) -- start it at top level, or the writer closes with the subshell"
    command -v stdbuf >/dev/null || rd_die "stdbuf not on PATH -- the writer's answers would sit in a pipe buffer"
    coproc RD_WRITER { stdbuf -oL sqlite3 "$RD_DB" 2>&1; }
  fi
  printf '%s;\nSELECT %s;\n' "$1" "'rd-sql-write-sync'" >&"${RD_WRITER[1]}"
  local line
  while IFS= read -t 20 -r line <&"${RD_WRITER[0]}"; do
    case "$line" in
      rd-sql-write-sync) return 0 ;;
      Error*|Parse\ error*|Runtime\ error*) rd_die "rd_sql_write: $line -- in: $1" ;;
      *) printf '%s\n' "$line" ;;
    esac
  done
  rd_die "rd_sql_write: no answer in 20s -- in: $1"
}

# --- the three controls ----------------------------------------------
#
# They answer three different questions and none substitutes for another.

# 1. Does the instrument itself read what it claims to? Measured against
#    known input rather than trusted: the field-splitting version of the
#    red counter returned 0 for a pure red block, because `-F'srgb\\('`
#    in single quotes reaches awk as a literal backslash. It failed in
#    the half-flattering direction -- every absence check would have
#    PASSED and only the presence ones failed, reading as "the feature
#    does not work" rather than "the ruler is broken".
rd_count_red() {
  convert "$RD_WORK/$1.png" -crop "${RD_PANE_CROP:-220x400+0+8}" +repage txt:- 2>/dev/null \
    | awk '
      match($0, /srgb\([0-9]+,[0-9]+,[0-9]+\)/) {
        split(substr($0, RSTART + 5, RLENGTH - 6), c, ",")
        if (c[1] >= 150 && c[2] <= 90 && c[3] <= 90) n++
      }
      END { print n + 0 }'
}

# 2. Does the screen move on its own? burl's footer was documented as
#    repainting unprompted; on a build with #324's compositor it moved
#    **0 pixels** over two seconds. Take it anyway -- the point was never
#    the number, it is that no later delta is readable without it.
rd_control_idle() {
  rd_shot rd_idle_a; sleep 2; rd_shot rd_idle_b
  RD_IDLE_DELTA="$(rd_diff rd_idle_a rd_idle_b)"
  rd_note "CONTROL (idle): $RD_IDLE_DELTA px over 2s with no input at all"
}

# 3. **Does my input arrive?** A separate question from (2), and the idle
#    control is structurally blind to it: a dead input path produces
#    exactly the idle reading. This harness shipped a version where every
#    click was too fast to register, and it reported four PASSes -- "no
#    question on screen" being the right answer to a question nobody
#    asked. This drives a key whose effect is known and insists on it.
rd_control_input() {
  rd_shot rd_in_a
  rd_key Down
  rd_shot rd_in_b
  local moved; moved="$(rd_diff rd_in_a rd_in_b | awk '{print $1}')"
  rd_note "CONTROL (input): Down from the boot state moved $moved px"
  [ "${moved%%.*}" -gt 1000 ] 2>/dev/null \
    || rd_die "a Down with a known effect moved only $moved px -- input is not reaching the app, and every absence check below would pass on nothing"
  rd_key Up
}

# 4. Is the instrument's timing inside burl's key-repeat threshold?
#    0.25s against 0.35s is a 100ms margin, and a busy box spends it --
#    one press silently becomes four. Refuses the whole run rather than
#    reporting numbers it cannot stand behind.
rd_assert_hold_margin() {
  local t0 t1 elapsed
  t0=$(date +%s.%N)
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" keydown --window "$RD_WIN" shift
  sleep "$RD_HOLD"
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" keyup --window "$RD_WIN" shift
  t1=$(date +%s.%N)
  elapsed=$(awk -v a="$t0" -v b="$t1" 'BEGIN{printf "%.3f", b-a}')
  rd_note "CONTROL (timing): one hold measured at ${elapsed}s against a ${RD_REPEAT_THRESHOLD}s repeat threshold"
  awk -v e="$elapsed" -v t="$RD_REPEAT_THRESHOLD" 'BEGIN{exit !(e < t)}' \
    || rd_die "hold took ${elapsed}s, at or past ${RD_REPEAT_THRESHOLD}s -- one press would become several. The box is too busy; do not read any result from this run."
}

RD_RC=0
rd_check() { # description, yes|no, count
  local verdict
  if [ "$2" = "yes" ]; then
    [ "$3" -gt 20 ] && verdict=PASS || { verdict=FAIL; RD_RC=1; }
  else
    [ "$3" -le 20 ] && verdict=PASS || { verdict=FAIL; RD_RC=1; }
  fi
  printf '  %-4s %-56s red=%s (want %s)\n' "$verdict" "$1" "$3" "$2"
}
rd_check_eq() { # description, expected, actual
  local verdict
  [ "$2" = "$3" ] && verdict=PASS || { verdict=FAIL; RD_RC=1; }
  printf '  %-4s %-56s %s (want %s)\n' "$verdict" "$1" "$3" "$2"
}

# A modifier chord, held the same way a bare key is.
#
# `@accel_down` is LeftControl/RightControl on Linux (LeftSuper/RightSuper
# on darwin), and it is read with `.down?` while the letter is read with
# `.pressed?` -- so the modifier has to still be held when the letter's
# edge arrives. `xdotool key ctrl+q` sends both and releases both inside
# one frame, which is the same too-fast problem a bare `click` has.
rd_chord() { # modifier, key
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" keydown --window "$RD_WIN" "$1"
  sleep 0.1
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" keydown --window "$RD_WIN" "$2"
  sleep "$RD_HOLD"
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" keyup --window "$RD_WIN" "$2"
  sleep 0.1
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" keyup --window "$RD_WIN" "$1"
  sleep 0.5
}

# Reads the File menu's rows, as the app about to launch will draw them,
# into `$RD_FILE_MENU`, one label a line, and the menu's rectangle into
# `$RD_FILE_MENU_BOX` as "x y w h". `rd_start` calls it under
# `RD_MENU_PROBE=1`, after `$RD_DB` is ready and before the app opens it.
#
# The rows a notebook shows depend on its state: Open recent, Proposals,
# Tasks and Dictionary come and go, so a fixed count of Downs goes stale
# (`file_menu_entries`, app_file_menu.cr). The labels come from a run
# that opens the menu through F10's own action, `file-menu`, and leaves
# through `BURL_UI_SCREENSHOT`, which ends the frame loop with the menu
# still open. Ctrl+Q cannot be used: its `quit` action closes the menu,
# and the frame drawn after it is the one the manifest reports, so
# `menu` reads [] (app_actions_file.cr's "quit").
#
# The run opens a copy of the notebook, with a copy of the config the
# app will start with and an empty cache, so the app's own files are
# untouched.
rd_probe_file_menu() {
  local dir="$RD_WORK/menu-probe" db rc v named=()
  [ -z "${RD_NO_PATH:-}" ] || rd_die "RD_MENU_PROBE needs a notebook path, and RD_NO_PATH gives none"
  command -v perl >/dev/null || rd_die "perl not on PATH -- the menu probe reads its manifest with JSON::PP"
  mkdir -p "$dir/config" "$dir/cache" || rd_die "could not make $dir"
  if [ -n "${XDG_CONFIG_HOME:-}" ] && [ -d "$XDG_CONFIG_HOME" ]; then
    cp -a "$XDG_CONFIG_HOME/." "$dir/config/" || rd_die "could not copy $XDG_CONFIG_HOME for the menu probe"
  fi
  # A case may name these two files itself, outside the config directory.
  for v in BURL_UI_SETTINGS BURL_UI_SHADER_TRUST; do
    [ -n "${!v:-}" ] || continue
    if [ -e "${!v}" ]; then cp "${!v}" "$dir/$v.json" || rd_die "could not copy ${!v} for the menu probe"; fi
    named+=("$v=$dir/$v.json")
  done
  # A path that does not exist yet seeds the demo, as it will for the app.
  db="$dir/$(basename "$RD_DB")"
  if [ -e "$RD_DB" ]; then cp "$RD_DB" "$db" || rd_die "could not copy $RD_DB for the menu probe"; fi
  # shellcheck disable=SC2086 # RD_RUN_IN is a command prefix, split on purpose
  env "${named[@]}" XDG_CONFIG_HOME="$dir/config" XDG_CACHE_HOME="$dir/cache" \
    BURL_UI_SCRIPT=file-menu BURL_UI_SCREENSHOT="$dir/menu.png" BURL_UI_MANIFEST="$dir/manifest.json" \
    BURL_UI_WINDOW="${RD_WINDOW:-800x450}" DISPLAY="$RD_DISP" \
    timeout "${RD_MENU_PROBE_TIMEOUT:-60}" ${RD_RUN_IN:-} "$BURL_UI" "$db" >"$dir/app.log" 2>&1
  rc=$?
  [ "$rc" -eq 0 ] || rd_die "the menu probe exited $rc: $(rd_launch_error "$dir/app.log")"
  [ -s "$dir/manifest.json" ] || rd_die "the menu probe wrote no manifest"
  # `mode` is the presence control: an empty list from a menu that never
  # opened would otherwise read as a menu with no rows.
  RD_FILE_MENU="$(perl -MJSON::PP -e '
    local $/; open my $f, "<", $ARGV[0] or die "$ARGV[0]: $!\n";
    my $j = decode_json(<$f>);
    $j->{mode} eq "FileMenu" or die "the probe quit in mode $j->{mode}, not FileMenu\n";
    print map { "$_\n" } @{ $j->{menu} };
  ' "$dir/manifest.json")" || rd_die "could not read the File menu off the probe's manifest"
  [ -n "$RD_FILE_MENU" ] || rd_die "the probe's File menu has no rows"
  RD_FILE_MENU_BOX="$(perl -MJSON::PP -e '
    local $/; open my $f, "<", $ARGV[0] or die "$ARGV[0]: $!\n";
    my @m = grep { $_->{name} eq "menu" } @{ decode_json(<$f>)->{regions} };
    @m == 1 or die scalar(@m) . " regions named menu, not one\n";
    print join " ", @{ $m[0]{bbox} };
  ' "$dir/manifest.json")" || rd_die "could not read where the File menu is off the probe's manifest"
  rd_note "File menu: $(paste -sd '|' <<<"$RD_FILE_MENU")"
}

# Sets `$RD_ROW` to the position, from 1, of the File menu row labelled $1.
# The label must be there exactly once. A variable, not output: inside
# `$(...)` a refusal would end only the subshell.
rd_file_menu_row() { # label
  local hits
  [ -n "${RD_FILE_MENU:-}" ] || rd_die "no File menu rows to count -- start the app with RD_MENU_PROBE=1"
  hits="$(grep -cxF -- "$1" <<<"$RD_FILE_MENU")"
  [ "$hits" = 1 ] || rd_die "the File menu has $hits rows labelled '$1', not one: $(paste -sd '|' <<<"$RD_FILE_MENU")"
  RD_ROW="$(grep -nxF -- "$1" <<<"$RD_FILE_MENU" | cut -d: -f1)"
  rd_note "File > $1 is row $RD_ROW"
}

# Sets `$RD_X` and `$RD_Y` to the middle of the File menu row labelled $1,
# for a case that clicks it. Every row is the same height, so the
# rectangle the probe's manifest gives, split by the number of rows, is
# where each one is drawn.
rd_file_menu_point() { # label
  local x y w h rows
  rd_file_menu_row "$1"
  rows="$(grep -c '' <<<"$RD_FILE_MENU")"
  read -r x y w h <<<"$RD_FILE_MENU_BOX"
  RD_X=$((x + w / 2))
  RD_Y=$((y + h * (2 * RD_ROW - 1) / (2 * rows)))
}

# Opens the File menu row labelled $1 with real keys: F10, a Down per row
# down to it, Return. F10 highlights no row, and the first Down lands on
# the first row. The File menu has no headings for Down to pass over, so
# the row's position in `$RD_FILE_MENU` is its count. The label must be
# there exactly once. A row the probe saw that the app does not draw
# still lands on the wrong row, so a caller asserts the mode it opened.
rd_file_menu() { # label
  rd_file_menu_row "$1"
  rd_key F10
  for _ in $(seq 1 "$RD_ROW"); do rd_key Down; done
  rd_key Return
}

# Poll a scalar query until it reaches an expected value, or give up.
#
# **The database is not a synchronous witness to a UI gesture here**, and
# a fixed sleep encodes a guess about how unsynchronous it is. burl's
# footer says `unsaved - autosave in 3s`: a write lands in the file when
# the autosaver runs, not when the row changes on screen. So a read
# taken 0.8s after a confirm sees the value from before it -- and
# reports `0 (want 1)`, which reads as *"the gesture did nothing"* when
# the frame at that instant showed `Archive (1)` and a footer saying
# `archived "Second root note"`.
#
# That is the most expensive kind of wrong answer available: the number
# is correctly computed, from the right file, about the wrong moment.
#
# It cost an hour here, and it very nearly cost a defect report against
# the app -- the harness had been believed twice already that day.
# Polling makes the timeout the only thing being guessed, and a timeout
# that expires says so in its own words rather than as a wrong count.
rd_sql_until() { # sql, expected, seconds
  local deadline=$(( SECONDS + ${3:-10} )) got=""
  while [ "$SECONDS" -lt "$deadline" ]; do
    got="$(rd_sql "$1")"
    [ "$got" = "$2" ] && { echo "$got"; return 0; }
    sleep 0.5
  done
  echo "${got:-<no answer>} (still, after ${3:-10}s -- not persisted, which is not the same as not done)"
  return 1
}
