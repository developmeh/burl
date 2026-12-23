#!/usr/bin/env bash
# spec-cap-watch.sh PID NOW: stops PID, a spec process or a render
# scenario's burl-ui, and what it started, when it grows past SPEC_CAP_MB
# (resident plus swap, the whole tree) or when NOW has not changed for
# SPEC_CAP_QUIET_S seconds. NOW is a file the spec process rewrites as
# each example starts (nix/spec-cap.cr), or a name that never changes, and
# then the time is for the whole process. It says which example was
# running, the limit, and "stopped by the cap", so nobody reads it as a
# crash. A kernel that runs out of memory picks its own victim and says
# nothing here, which is what this is in front of (2026-12-23: two shards
# at 35 and 46 GB). Ends by itself when PID does.
set -u
pid=$1 now=$2
max=${SPEC_CAP_MB:?} quiet=${SPEC_CAP_QUIET_S:?}
me=$$

# The pids of PID and of everything under it, this watcher's own tree left
# out, then their summed VmRSS and VmSwap in MB on the first line.
tree() {
  if [ -r "/proc/$pid/status" ]; then
    cat /proc/[0-9]*/status 2>/dev/null |
      awk '/^Pid:/{p=$2} /^PPid:/{pp[p]=$2} /^VmRSS:|^VmSwap:/{kb[p]+=$2} END{for(p in pp) print p, pp[p], kb[p]+0}'
  else
    ps -axo pid=,ppid=,rss=
  fi | awk -v root="$pid" -v me="$me" '
    {parent[$1]=$2; kb[$1]=$3}
    END {
      for (p in parent) {
        q = p; in_tree = 0
        for (i = 0; i < 64 && q > 1; i++) {
          if (q == me) break
          if (q == root) { in_tree = 1; break }
          q = parent[q]
        }
        if (in_tree) { list = list " " p; sum += kb[p] }
      }
      printf "%d%s\n", sum / 1024, list
    }'
}

last= since=$SECONDS
while kill -0 "$pid" 2>/dev/null; do
  if [ -f "$now" ]; then read -r line <"$now" 2>/dev/null || line=$last; else line=$now; fi
  [ "$line" = "$last" ] || { last=$line since=$SECONDS; }
  read -r mb pids <<<"$(tree)"
  why=
  if [ "${mb:-0}" -gt "$max" ]; then
    why="memory ${mb} MB, limit ${max} MB"
  elif [ $((SECONDS - since)) -ge "$quiet" ]; then
    why="no example finished in $((SECONDS - since)) s, limit ${quiet} s"
    [ -f "$now" ] || why="still running after $((SECONDS - since)) s, limit ${quiet} s"
  fi
  if [ -n "$why" ]; then
    echo >&2
    echo "spec-cap: stopped by the cap: $why; running: ${last#*	}" >&2
    # shellcheck disable=SC2086
    kill -KILL $pids "$pid" 2>/dev/null
    exit 1
  fi
  sleep 1
done
[ ! -f "$now" ] || rm -f "$now"
