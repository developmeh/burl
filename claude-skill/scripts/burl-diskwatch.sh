#!/usr/bin/env bash
# Track disk use as the burl fleet works (the owner, 2026-10-11: "we probably
# need to find a way to track the disk usage as agents progress").
#
# Why: on 2026-10-11 / filled to 100% (18 MB free of 434 GB) in the middle
# of a wave. One support seat's 8x renders and dumps held 40 GB, 2,604
# stale build-temp dirs held 32 GB more, and every lane's check died with
# ENOSPC -- which reads like a code failure in a log.
#
# Each sample appends ONE line to the log: the time, free GB, and every
# session temp tree (/tmp/nix-shell.*) with its size, named after the
# Claude session whose TMPDIR it is (cc-uds socket pid -> environ), or
# "-" for a tree no live session owns. It prints a line on stdout only
# when something needs acting on:
#   LOW     free space under BURL_DISK_LOW_GB (default 30)
#   GROWTH  a tree grew more than BURL_DISK_GROWTH_GB (default 5) since
#           the previous sample -- the early sign of a runaway dump
# so a coordinator can watch stdout and stay quiet otherwise.
#
# Usage:  burl-diskwatch.sh            one sample (log line + alerts)
#         burl-diskwatch.sh --loop N   sample every N seconds, forever
# Log:    ${BURL_DISK_LOG:-$XDG_STATE_HOME/burl-diskwatch.log}
# Trees:  BURL_DISK_TREES, a glob of per-session temp trees (default
#         /tmp/nix-shell.*, where nix develop puts them)
# Owners: CC_SOCKS_DIR, the folder of per-session sockets named <pid>.sock
#         (default $XDG_RUNTIME_DIR/cc-socks)
set -u
log=${BURL_DISK_LOG:-${XDG_STATE_HOME:-$HOME/.local/state}/burl-diskwatch.log}
mkdir -p "$(dirname "$log")"
low=${BURL_DISK_LOW_GB:-30}
grow=${BURL_DISK_GROWTH_GB:-5}
state=${XDG_RUNTIME_DIR:-/tmp}/burl-diskwatch.prev

owners() {  # TMPDIR -> session name, for every live cc-uds session
  local s p t n
  for s in "${CC_SOCKS_DIR:-${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/cc-socks}"/*.sock; do
    p=$(basename "$s" .sock); [ -e "/proc/$p" ] || continue
    t=$(tr '\0' '\n' < "/proc/$p/environ" 2>/dev/null | sed -n 's/^TMPDIR=//p')
    n=$(tr '\0' '\n' < "/proc/$p/environ" 2>/dev/null | sed -n 's/^CLAUDE_SESSION_NAME=//p')
    [ -n "$t" ] && echo "$t ${n:-pid$p}"
  done
}

sample() {
  local now free line d kb name gb pgb
  now=$(date '+%F %T')
  free=$(df -BG --output=avail / | tail -1 | tr -dc 0-9)
  declare -A own=(); while read -r t n; do own[$t]=$n; done < <(owners)
  declare -A prev=(); [ -f "$state" ] && while read -r d kb; do prev[$d]=$kb; done < "$state"
  line="$now free=${free}G"
  : > "$state.new"
  for d in ${BURL_DISK_TREES:-/tmp/nix-shell.*}; do
    [ -d "$d" ] || continue
    kb=$(du -xsk "$d" 2>/dev/null | cut -f1); kb=${kb:-0}
    echo "$d $kb" >> "$state.new"
    name=${own[$d]:--}
    gb=$(( kb / 1048576 ))
    [ "$gb" -ge 1 ] && line="$line ${d#/tmp/nix-shell.}[$name]=${gb}G"
    if [ -n "${prev[$d]:-}" ]; then
      pgb=$(( (kb - prev[$d]) / 1048576 ))
      [ "$pgb" -ge "$grow" ] && echo "GROWTH $now ${d} (${name}) +${pgb}G in one interval, now ${gb}G; free ${free}G"
    fi
  done
  mv "$state.new" "$state"
  echo "$line" >> "$log"
  [ "$free" -lt "$low" ] && echo "LOW $now free=${free}G (threshold ${low}G); biggest: $(sort -k2 -nr "$state" | head -3 | awk '{printf "%s=%dG ", $1, $2/1048576}')"
  return 0
}

# --mine: what THIS agent holds, for an agent tracking and cleaning up
# after itself (the owner, same day: "each agent needs to track and cleanup
# after itelf"). Its temp tree ($TMPDIR, scratchpad and build temps
# under it) and the burl worktrees whose branch or HEAD it names with
# its arguments. Prints one line and exits 1 when over the budget.
#
# Pass YOUR scratchpad first, then your worktrees: the budget is their
# sum. $TMPDIR is reported for context only, because several sessions
# can share one temp tree (burl-fb, 2026-10-11: its VmeXy4 read 2G, of
# which its own scratchpad was 56M).
mine() {
  local budget=${BURL_DISK_BUDGET_GB:-10} t=${TMPDIR:-} kb tot=0 p line
  [ $# -gt 0 ] || { echo "usage: --mine <your scratchpad> [your worktrees...]"; return 2; }
  line="mine:"
  for p in "$@"; do
    [ -e "$p" ] || { line="$line $p=missing"; continue; }
    kb=$(du -xsk "$p" 2>/dev/null | cut -f1); tot=$(( tot + ${kb:-0} ))
    line="$line $p=$(( ${kb:-0} / 1024 ))M"
  done
  line="$line total=$(( tot / 1024 ))M (budget ${budget}G); free=$(df -BG --output=avail / | tail -1 | tr -dc 0-9)G"
  [ -n "$t" ] && [ -d "$t" ] && line="$line; shared temp tree $t=$(du -xsh "$t" 2>/dev/null | cut -f1) (context, not budgeted)"
  echo "$line"
  [ "$tot" -le $(( budget * 1048576 )) ]
}

if [ "${1:-}" = "--mine" ]; then
  shift; mine "$@"; exit $?
elif [ "${1:-}" = "--loop" ]; then
  while :; do sample; sleep "${2:-300}"; done
else
  sample
fi
