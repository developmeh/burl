#!/usr/bin/env bash
#
# A netns-serve.sh or netns397.sh run killed with SIGKILL leaves nothing
# running.
#
# netns-serve.sh's EXIT trap stops each serve it started, and SIGKILL
# skips the trap. Measured 2026-10-17: the trap ran on TERM, HUP and
# `timeout`, and not on SIGKILL, after which the child it would have
# stopped stayed up. 18 serves and 16 of netns397.sh's responders were
# found running a day after runs that ended that way, each in an orphaned
# namespace. Each script's inside now runs as PID 1 of its own PID
# namespace, and these arms show it matters: each starts a run, waits
# until its servers are up, kills the inside with SIGKILL, and counts
# what is left. A namespace and its veth go with their last process, so
# a count of 0 means neither is left either.
#
# Everything a run starts inherits the user namespace the inside runs
# in, so "what is left" is every process still in that namespace, read
# before the kill and after it. The read before is the presence control:
# a count that was already 1 would make an empty count after it say
# nothing.
#
#     backend/spec/discovery/netns-reap.sh BURL_BACKEND DISCOVER397
#
# Prints PASS and FAIL lines in netns-serve.sh's form, which
# `checks.burl-discovery-netns` counts with that script's.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
die() { echo "netns-reap: $*" >&2; exit 1; }
[ -x "${1:-}" ] && [ -x "${2:-}" ] || die "usage: $0 BURL_BACKEND DISCOVER397"
# Both harnesses run them by these paths, so a survivor's argv[0] is one.
backend="$(readlink -f "$1")"
discover="$(readlink -f "$2")"

fails=0
check() { # check NAME CONDITION-COMMAND...
  local name=$1; shift
  if "$@"; then echo "PASS  $name"; else echo "FAIL  $name"; fails=$((fails + 1)); fi
}

# read_stat PID: the fields of /proc/PID/stat after the comm, which can
# hold spaces, into SF. Field N is ${SF[N-3]} (4 is the parent, 22 the
# start time). Builtins only: a scan of /proc calls this once per
# process, and a fork each made one scan take 1.1 s with 410 processes
# (2026-10-30), longer than netns397.sh's whole run after its setup.
read_stat() {
  local s
  { read -r s <"/proc/$1/stat"; } 2>/dev/null || return 1
  [ -n "$s" ] || return 1
  read -r -a SF <<<"${s##*) }"
}
stat_field() { # stat_field PID N: field N of /proc/PID/stat
  read_stat "$1" || return 1
  echo "${SF[$(($2 - 3))]}"
}
children_of() { # children_of PID: every pid whose parent is PID
  local p
  for p in /proc/[0-9]*; do
    read_stat "${p#/proc/}" && [ "${SF[1]}" = "$1" ] && echo "${p#/proc/}"
  done
}

# is_inside KIND PID: PID is the inside of a run of that kind. netns-serve.sh
# re-runs itself with `--inside`; netns397.sh's inside is a `bash -c`.
is_inside() {
  local argv
  mapfile -d '' argv <"/proc/$2/cmdline" 2>/dev/null || return 1
  case "$1" in
    serve) [ "${argv[1]:-}" = "$here/netns-serve.sh" ] && [ "${argv[2]:-}" = "--inside" ] ;;
    397) [ "${argv[0]:-}" = bash ] && [ "${argv[1]:-}" = -c ] ;;
  esac
}

# A process is the run's only if it is in the run's namespace and was born
# inside the run: at or after the run started, and at or before the tick
# the inside was killed. Its inode is freed with its last process and the
# kernel can give it to a stranger's new namespace (a browser sandbox,
# another lane's unshare), and such a stranger is born after the kill, so
# the upper bound is the one that excludes it. Start times are clock
# ticks after boot (field 22), compared with each other only. Until the
# kill there is no upper bound. The start time is read first because it
# needs no fork, and most processes on a host fail it.
in_run() { # in_run PID
  local t
  read_stat "$1" || return 1
  t="${SF[19]}"
  [ "$t" -ge "$run_start" ] || return 1
  [ -z "$kill_tick" ] || [ "$t" -le "$kill_tick" ] || return 1
  [ "$(readlink "/proc/$1/ns/user" 2>/dev/null)" = "$userns" ]
}
in_userns() {
  local n=0 p
  for p in /proc/[0-9]*; do
    in_run "${p#/proc/}" && n=$((n + 1))
  done
  echo "$n"
}
# running_in_run ARG0 ARG1: a process of the run has that argv[0] and argv[1].
running_in_run() {
  local p argv
  for p in /proc/[0-9]*; do
    in_run "${p#/proc/}" || continue
    mapfile -d '' argv <"$p/cmdline" 2>/dev/null || continue
    [ "${argv[0]:-}" = "$1" ] && [ "${argv[1]:-}" = "$2" ] && return 0
  done
  return 1
}

# Survivors are this arm's to clean up, by pid: a red run must not leak.
# A survivor must be in the run (above) and also be running a program a
# run starts, both read again just before its kill.
ours() { # ours PID
  local argv
  in_run "$1" || return 1
  mapfile -d '' argv <"/proc/$1/cmdline" 2>/dev/null || return 1
  case "${argv[0]:-}" in
    "$backend" | "$discover" | sleep | timeout) return 0 ;;
    bash | */bash) [ "${argv[1]:-}" = "$here/netns-serve.sh" ] || [ "${argv[1]:-}" = -c ] ;;
    *) return 1 ;;
  esac
}

# reap KIND SETUP-NAME COUNT-NAME: start one run of that kind, kill its
# inside with SIGKILL once its servers are up, and check what is left.
reap() {
  local kind=$1 setup_name=$2 count_name=$3
  local out run inside found u c tick before after p
  out="$(mktemp -d -t netns-reap-XXXXXX)"
  # TMPDIR points into $out so netns397.sh's own mktemp lands where this
  # arm deletes it: a killed run never reaches its own cleanup.
  case "$kind" in
    serve)
      NETNS_SERVE_OUT="$out" bash "$here/netns-serve.sh" "$backend" "$discover" >"$out/run.log" 2>&1 &
      ;;
    397)
      TMPDIR="$out" bash "$here/netns397.sh" "$discover" >"$out/run.log" 2>&1 &
      ;;
  esac
  run=$!
  run_start="$(stat_field "$run" 22)" || die "could not read the $kind run's start time"
  kill_tick=""

  # The inside by ancestry, not by its argv alone: a second run has the
  # same argv. The run's outer bash ($run) starts `unshare ... bash ...`,
  # and with --fork the inside is that unshare's child (without --fork,
  # it is $run's).
  inside=""
  for _ in $(seq 1 100); do
    found=()
    for u in "$run" $(children_of "$run"); do
      for c in $(children_of "$u"); do
        is_inside "$kind" "$c" && found+=("$c")
      done
    done
    [ "${#found[@]}" -gt 1 ] && die "more than one $kind inside under this run: ${found[*]}"
    [ "${#found[@]}" = 1 ] && { inside="${found[0]}"; break; }
    sleep 0.1
  done
  [ -n "$inside" ] || die "the $kind run's inside never appeared; its log: $(cat "$out/run.log")"
  userns="$(readlink "/proc/$inside/ns/user")"
  # An empty read would make in_userns count every process it cannot read,
  # and this script's own namespace would count every process it can.
  [ -n "$userns" ] || die "could not read the $kind inside's user namespace"
  [ "$userns" != "$(readlink /proc/self/ns/user)" ] || die "the $kind inside is in this script's user namespace ($userns)"

  # Up means: for netns-serve.sh, arm 3 (A and B both serving on the LAN);
  # for netns397.sh, its responder advertising while its browser asks,
  # which lasts the 3 s the browser is given.
  for _ in $(seq 1 300); do
    case "$kind" in
      serve) [ -f "$out/3-b-serve.log" ] && grep -q '^code ' "$out/3-b-serve.log" && break ;;
      397) running_in_run "$discover" advertise && running_in_run "$discover" browse && break ;;
    esac
    [ -e "/proc/$inside" ] || die "the $kind run ended before its servers were up; its log: $(cat "$out/run.log")"
    sleep 0.1
  done

  before="$(in_userns)"
  # The tick at the kill, read off a throwaway process started just before
  # it. Read before the kill, so it can be early and never late: a process
  # the run forks after this read is left out of the count, but its parent,
  # born earlier, is not.
  sleep 5 &
  tick=$!
  kill_tick="$(stat_field "$tick" 22)" || die "could not read the tick at the kill"
  kill "$tick"
  wait "$tick" 2>/dev/null
  kill -KILL "$inside"
  for _ in $(seq 1 50); do [ "$(in_userns)" = 0 ] && break; sleep 0.1; done
  after="$(in_userns)"

  # The names stay constant and the counts go on a line of their own: the
  # check counts distinct PASS lines, so a count in a name would let a
  # copied arm pass as a second one.
  echo "      reap counts ($kind): $before in the namespace before the kill, $after after"
  check "$setup_name" [ "$before" -gt 1 ]
  check "$count_name" [ "$after" = 0 ]

  if [ "$after" != 0 ]; then
    for p in /proc/[0-9]*; do
      ours "${p#/proc/}" && kill -KILL "${p#/proc/}" 2>/dev/null
    done
  fi
  wait "$run" 2>/dev/null
  rm -rf "$out"
}

reap serve \
  "reap 1 setup: the run had started processes when it was killed" \
  "reap 2 nothing the run started outlives SIGKILL of it"
reap 397 \
  "reap 3 setup: the netns397 run had started processes when it was killed" \
  "reap 4 nothing a netns397 run started outlives SIGKILL of it"

[ "$fails" -eq 0 ] && { echo "netns-reap: ok"; exit 0; }
echo "netns-reap: FAILED ($fails arm(s))"
exit 1
