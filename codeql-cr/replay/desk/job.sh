#!/usr/bin/env bash
# Runs on the remote machine, as the unit codeql-NAME: one CodeQL job at a time.
# job.sh NAME ARGS...   runs ~/codeql-desk/work/NAME/.script.sh ARGS in that folder.
# It starts only with CODEQL_DESK_START_MIB free (24000) and stops the job when
# free memory falls under CODEQL_DESK_FLOOR_MIB (15000).
set -u
R=$HOME/codeql-desk; name=$1; shift; W=$R/work/$name
start_mib=${CODEQL_DESK_START_MIB:-24000}; floor_mib=${CODEQL_DESK_FLOOR_MIB:-15000}
exec >>"$W/.job.log" 2>&1
echo "== $name start $(date '+%F %T') args: $*"
exec 9>"$R/lock"
if ! flock -n 9; then echo "REFUSED: another CodeQL job holds the desk: $(cat "$R/lock.who" 2>/dev/null)"; exit 75; fi
echo "$name since $(date '+%F %T')" >"$R/lock.who"
free_mib() { awk '/MemAvailable/ { print int($2/1024) }' /proc/meminfo; }
avail=$(free_mib)
if [ "${avail:-0}" -lt "$start_mib" ]; then echo "REFUSED: $avail MiB available, under $start_mib"; rm -f "$R/lock.who"; exit 75; fi
export CODEQL=$R/roots/codeql/bin/codeql PACK=$R/roots/pack WORK=$W QLFLAGS="--threads=12 --ram=8000"
export HOME_REAL=$HOME; lease=${DESK_LEASE:-$R/lease}; mkdir -p "$(dirname "$lease")"
export HOME=$W/home; mkdir -p "$HOME"
cd "$W" || exit 1
# The job in a process group of its own, so the floor can stop all of it.
setsid nice -n 19 bash "$W/.script.sh" "$@" 9>&- &
job=$!
# The sleep hold: a time stamp written to $DESK_LEASE while the job lives, for a
# machine whose sleep is held by such a file (systemd-inhibit can be
# refused over ssh). One failed reading does not end the loop.
( while kill -0 "$job" 2>/dev/null; do
    date +%s >"$lease.tmp.$$" && mv "$lease.tmp.$$" "$lease"
    now=$(free_mib); echo "${now:-?}" >>"$W/.mem.log"
    if [ -n "${now:-}" ] && [ "$now" -lt "$floor_mib" ]; then
      echo "STOPPED: $now MiB available, under the floor of $floor_mib" >>"$W/.job.log"
      touch "$W/.floor"; kill -TERM -- "-$job" 2>/dev/null
    fi
    sleep 30
  done ) 9>&- &
wait "$job"; rc=$?
[ -e "$W/.floor" ] && { rc=76; rm -f "$W/.floor"; }
rm -f "$R/lock.who"
echo "== $name end rc=$rc lowest free $(sort -n "$W/.mem.log" 2>/dev/null | head -1) MiB $(date '+%F %T')"
exit $rc
