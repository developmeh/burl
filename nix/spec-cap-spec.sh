#!/usr/bin/env bash
# spec-cap-spec.sh SPEC_SHARDS_SH BIN: checks.burl-spec-cap. BIN is a
# four-example suite with the cap's hook compiled in, run as three shards
# with a small cap: the first and last examples pass, the second grows
# without end and the third never ends. Each of those two is stopped with
# the words, and the shard beside them finishes and reports. The watcher,
# SPEC_CAP_WATCH, is then run by itself on what it has to measure.
set -uo pipefail
shards=$1 bin=$2
failed=0
ok() { echo "ok: $1"; }
bad() { echo "FAIL: $1"; failed=1; }
log=$(mktemp)
start=$SECONDS
bash "$shards" 3 "$bin" --no-color >"$log" 2>&1
rc=$?
took=$((SECONDS - start))
cat "$log"
has() { grep -qE -- "$1" "$log"; }
[ "$rc" = 1 ] && ok "the run fails" || bad "the run exited $rc, not 1"
has '^shard 0: exit 0, [0-9]+ s: 2 examples, 0 failures' &&
  ok "the shard beside them finishes and reports" || bad "shard 0 did not report its two examples"
has '^shard 1: spec-cap: stopped by the cap: memory [0-9]+ MB, limit 300 MB; running: .*cap_spec.cr:[0-9]+ # grows without end$' &&
  ok "the example that grows is stopped by the cap, and named" || bad "no memory stop for the example that grows"
has '^shard 2: spec-cap: stopped by the cap: no example finished in [0-9]+ s, limit 10 s; running: .*cap_spec.cr:[0-9]+ # never ends$' &&
  ok "the example that never ends is stopped by the cap, and named" || bad "no time stop for the example that never ends"
[ "$took" -lt 120 ] && ok "all of it in $took s" || bad "it took $took s"
dir=$(mktemp -d)
mkfifo "$dir/hold"
exec 3<>"$dir/hold" # what a held process reads, and never gets a line from
# watch MB PID: the watcher on PID with that cap, in the background.
watch() {
  SPEC_CAP_MB=$1 SPEC_CAP_QUIET_S=60 bash "$SPEC_CAP_WATCH" "$2" "case" 2>"$dir/watch" &
  watcher=$!
}
ready() {
  local i
  for i in $(seq 300); do [ -f "$dir/ready" ] && { rm "$dir/ready"; return 0; }; sleep 0.1; done
  bad "a held process was never ready"
}
rss_mb() { awk '/^VmRSS:|^VmSwap:/{kb+=$2} END{printf "%d\n", kb / 1024}' "$@"; }

# 24 forks of one process that holds 30 MB: resident sizes count it 25 times.
(
  printf -v held '%030000000d' 0
  forks=()
  for i in $(seq 24); do (read -r _ <&3) & forks+=($!); done
  echo "${forks[*]}" >"$dir/forks"
  : >"$dir/ready"
  wait
) &
target=$!
ready
read -r -a forks <"$dir/forks"
statuses=("/proc/$target/status")
for f in "${forks[@]}"; do statuses+=("/proc/$f/status"); done
resident=$(rss_mb "${statuses[@]}")
watch 300 "$target"
sleep 4
[ "$resident" -gt 300 ] && ok "the forks' resident sizes sum to $resident MB" || bad "the forks' resident sizes sum to only $resident MB"
kill -0 "$target" 2>/dev/null && [ ! -s "$dir/watch" ] &&
  ok "processes that share their pages stay under a cap of 300 MB" || bad "shared pages were counted more than once: $(cat "$dir/watch")"
# What one round of the watcher's reads costs over these 25 processes.
(
  pid=$target me=$$ proc=/proc
  eval "$(sed -n '/^tree() {/,/^}/p' "$SPEC_CAP_WATCH")"
  from=$(date +%s%N)
  for i in $(seq 10); do tree >/dev/null; done
  echo "cost: one round over 25 processes takes $((($(date +%s%N) - from) / 10000000)) ms"
)
kill "${forks[@]}" "$target" 2>/dev/null
wait "$watcher"

# One process whose memory is its own is stopped, at what it holds.
(
  printf -v held '%080000000d' 0
  : >"$dir/ready"
  read -r _ <&3
) &
target=$!
ready
resident=$(rss_mb "/proc/$target/status")
watch 50 "$target"
wait "$watcher"
counted=$(sed -n 's/^spec-cap: stopped by the cap: memory \([0-9]*\) MB.*/\1/p' "$dir/watch")
[ -n "$counted" ] && [ $((counted * 100)) -ge $((resident * 90)) ] &&
  ok "a process that takes the memory is stopped, counted $counted MB of $resident MB resident" ||
  bad "its own memory: counted '$counted' MB of $resident MB resident"
kill "$target" 2>/dev/null

# Processes that end between the watcher's reads of them.
(
  end=$((SECONDS + 5))
  while [ "$SECONDS" -lt "$end" ]; do
    for i in $(seq 30); do sleep 0.01 & done
    wait
  done
) &
target=$!
watch 300 "$target"
wait "$target"
wait "$watcher"
[ ! -s "$dir/watch" ] && ok "processes that end between two reads are no error" || bad "ending processes: $(cat "$dir/watch")"

# A process whose smaps_rollup cannot be read counts its resident size.
sleep 60 &
target=$!
mkdir -p "$dir/proc/$target"
printf 'Name:\tsleep\nPid:\t%s\nPPid:\t1\nVmRSS:\t512000 kB\n' "$target" >"$dir/proc/$target/status"
SPEC_CAP_PROC=$dir/proc watch 100 "$target"
wait "$watcher"
grep -q '^spec-cap: stopped by the cap: memory 500 MB, limit 100 MB' "$dir/watch" &&
  ok "without smaps_rollup the resident size is counted" || bad "no smaps_rollup: $(cat "$dir/watch")"
kill "$target" 2>/dev/null
[ "$failed" = 0 ] && echo "spec-cap-spec: every case holds"
exit "$failed"