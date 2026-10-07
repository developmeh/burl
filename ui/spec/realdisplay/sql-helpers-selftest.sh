#!/usr/bin/env bash
# realdisplay: case
# lib.sh's own database helpers, against a live app (plan 283, lane-rdsql).
#
# A case reads the .burl the app has open (`rd_sql`, `rd_sql_until`) and
# may need a second writer on it (`rd_sql_write`). A read-write sqlite3
# connection that closes on a live .burl deletes the app's -wal and -shm
# under it; from then on the app never sees another outside write, and
# its own writes stop reaching the file the case reads. Nothing errors:
# the next check simply measures nothing. So the helpers are asserted
# here, on the two things that hazard breaks:
#
#   1. the app's -wal/-shm are still the files on disk after the reads
#      (`/proc/<app>/fd` would say "(deleted)" otherwise), and
#   2. an outside write is SEEN by the app -- twice. The second write is
#      the one that matters: the hazard lets the first through and
#      swallows every one after it.
#   3. the app's own write is in the file a case reads AT ONCE, not
#      after its next save -- which is what any "nothing was written"
#      assertion needs in order to be able to fail.
#
# Red on the plain `sqlite3 "$RD_DB"` read helper (master before this
# case); green on `mode=ro` reads and the held writer.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture

# The tree pane at 800x450, where a root note's title is drawn.
TREE="240 400 0 0"

deleted_fds() { # how many of the app's -wal/-shm descriptors point at unlinked files
  local n=0 f t
  for f in /proc/"$RD_APP_PID"/fd/*; do
    t=$(readlink "$f" 2>/dev/null) || continue
    case "$t" in "$RD_DB"-wal*"(deleted)"|"$RD_DB"-shm*"(deleted)") n=$((n + 1)) ;; esac
  done
  echo "$n"
}
open_fds() { # how many -wal/-shm descriptors the app has at all: the probe's liveness
  local n=0 f t
  for f in /proc/"$RD_APP_PID"/fd/*; do
    t=$(readlink "$f" 2>/dev/null) || continue
    case "$t" in "$RD_DB"-wal*|"$RD_DB"-shm*) n=$((n + 1)) ;; esac
  done
  echo "$n"
}
px_in() { compare -metric AE -extract "$3x$4+$5+$6" "$RD_WORK/$1.png" "$RD_WORK/$2.png" null: 2>&1 | head -1 | awk '{print $1}' | cut -d. -f1; }
more_than() { if [ "$3" -gt "$2" ]; then printf '  PASS %-62s %s px (want more than %s)\n' "$1" "$3" "$2"; else printf '  FAIL %-62s %s px (want more than %s)\n' "$1" "$3" "$2"; RD_RC=1; fi; }

rd_start
rd_control_idle
sleep 1

# The probe can see what it looks for: the app holds both files now.
rd_check_eq "CONTROL: the app has its -wal and -shm open" 2 "$(open_fds)"
rd_check_eq "CONTROL: ...and neither is unlinked before any outside connection" 0 "$(deleted_fds)"

# 1. reads, the way every case here makes them.
rd_sql "SELECT count(*) FROM notes" >/dev/null
rd_sql "SELECT title FROM notes WHERE parent_id IS NULL ORDER BY sort_key" >/dev/null
rd_sql_until "SELECT count(*) FROM notes WHERE title = 'Second root note'" 1 5 >/dev/null
rd_check_eq "after three reads, the app's -wal/-shm are still the files on disk" 0 "$(deleted_fds)"

# 2. two outside writes, each of which the app must show.
rd_sql_write "SELECT 1" >/dev/null   # start the writer at top level
rd_shot w0
rd_sql_write "UPDATE notes SET title = 'Renamed once' WHERE title = 'Second root note'"
sleep 1.5; rd_shot w1
more_than "an outside rename reaches the app's tree" 100 "$(px_in w0 w1 $TREE)"
rd_sql "SELECT count(*) FROM notes" >/dev/null
rd_sql_until "SELECT count(*) FROM notes WHERE title = 'Renamed once'" 1 5 >/dev/null
rd_sql_write "UPDATE notes SET title = 'Renamed twice' WHERE title = 'Renamed once'"
sleep 1.5; rd_shot w2
more_than "a SECOND outside rename, after more reads, reaches it too" 100 "$(px_in w1 w2 $TREE)"
rd_check_eq "...and the file holds it, read back" "Renamed twice" \
  "$(rd_sql "SELECT title FROM notes WHERE title LIKE 'Renamed%'")"

# 3. the app's OWN write, read back at once: one read a second later, not
# a poll. This is what a no-write assertion leans on ("the table is
# byte-identical after the click"): it can only fail if a read made right
# after the gesture sees what the app just wrote. With the WAL orphaned,
# the app's write sits in the unlinked file until its save checkpoints
# it, and that read answers from before the gesture.
rd_key F2
DISPLAY="$RD_DISP" "$RD_XDOTOOL" type --window "$RD_WIN" "Typed in the app"; sleep 0.3
rd_key Return
sleep 1
rd_check_eq "the app's own rename is in the file a case reads, within a second" 1 \
  "$(rd_sql "SELECT count(*) FROM notes WHERE title = 'Typed in the app'")"
rd_check_eq "at the end, the app's -wal/-shm are still the files on disk" 0 "$(deleted_fds)"

alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive" yes "$alive"
if [ -n "${RD_KEEP:-}" ]; then mkdir -p "$RD_KEEP" && cp "$RD_WORK"/*.png "$RD_KEEP"/; fi
rm -rf "$cfg"
echo
echo "idle control was $RD_IDLE_DELTA px."
exit "$RD_RC"
