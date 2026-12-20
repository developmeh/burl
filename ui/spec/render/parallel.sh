#!/usr/bin/env bash
# Runs harness.sh as several workers, one per X display, then one sweep
# over everything they wrote (plan 281, UICHECK lever 1).
#
#   HARNESS=<harness.sh> RENDER_DISPLAYS=":1 :2 :3 :4" <harness.sh's env> \
#     bash parallel.sh
#
# Why: harness.sh judges its scenarios one after another, and nearly all
# of a scenario's time is starting burl-ui and six `magick` calls, not
# drawing. Measured on 49 scenarios (2026-10-31, load 6-9): four workers,
# each on its own Xvfb, took 29.2 s against 72-87 s for one, with every
# frame byte-identical (`cmp`), while each call got about 10% slower.
# One Xvfb per worker, not four clients on one, because `+iglx` is
# indirect GLX: the server's own swrast draws for all of its clients.
#
# The verdict is the same one a single run gives, assembled in three
# steps:
#
#   1. one prune of stale outputs, against the WHOLE list (a worker's
#      share does not list the others' scenarios, so it must not prune);
#   2. the workers, each on a round-robin share, which render, compare
#      and run the rules, and end with a `WORKER` line of counts. They
#      skip the region sweep: a share cannot draw every promised panel,
#      so the sweep fails on any share by design;
#   3. one sweep, given the summed counts, which prints the gate line,
#      runs the region sweep over every worker's manifests, checks for
#      temp paths and prints the verdict.
#
# Two failures belong to this file alone. A worker that ends without its
# `WORKER` line (killed, or its Xvfb gone and harness.sh with it) fails
# the run, naming the worker. And the shares' `listed` counts must add
# up to the scenarios in `$SCENARIOS`, so a run can fail but never
# silently judge fewer scenarios than the list holds.
#
# With one display, or fewer than two scenarios, it is harness.sh alone,
# unchanged (`HARNESS_STAGE=all`).
set -uo pipefail

: "${HARNESS:?HARNESS is the path to harness.sh}"
: "${SCENARIOS:?}"
: "${OUT_DIR:?}"
read -ra displays <<<"${RENDER_DISPLAYS:-${DISPLAY:-}}"

total=0
while IFS=$'\t' read -r name _ || [ -n "${name:-}" ]; do
  case "$name" in ''|'#'*) continue ;; esac
  total=$((total + 1))
done <"$SCENARIOS"

workers=${#displays[@]}
[ "$workers" -gt "$total" ] && workers=$total
if [ "$workers" -le 1 ]; then
  [ "${#displays[@]}" -gt 0 ] && export DISPLAY="${displays[0]}"
  HARNESS_STAGE=all exec bash "$HARNESS"
fi

work_dir=""
pids=()
on_exit() { if [ -n "$work_dir" ]; then rm -rf "$work_dir"; fi; }
trap on_exit EXIT
# Hand a signal to every worker, by pid, and wait for them: harness.sh's
# own traps remove its temp directories, which they cannot do if this
# exits first and the sandbox is torn down around them.
on_signal() {
  trap "" TERM INT HUP
  for p in "${pids[@]}"; do kill -TERM "$p" 2>/dev/null || true; done
  for p in "${pids[@]}"; do wait "$p" 2>/dev/null || true; done
  exit "$1"
}
trap 'on_signal 143' TERM
trap 'on_signal 130' INT
trap 'on_signal 129' HUP

mkdir -p "$OUT_DIR"
if ! HARNESS_STAGE=sweep SWEEP_PRUNE_ONLY=1 bash "$HARNESS"; then
  echo "FAIL: pruning $OUT_DIR before the workers started failed"
  exit 1
fi

work_dir="$(mktemp -d "${TMPDIR:-/tmp}/burl-render-workers.XXXXXX")"
# A scenario whose script has the `serve-start` step binds Serve's own
# port on loopback, and the workers share one loopback: two of them on
# two workers at once leave one drawing "could not start". So every
# such scenario goes to worker 0, which runs its share one at a time,
# and the rest are dealt round-robin as before.
binds_port() { # a scenarios.tsv line
  local rest="${1#*$'\t'}"
  case ",${rest%%$'\t'*}," in *,serve-start,*) return 0 ;; esac
  return 1
}
i=0
while IFS= read -r line || [ -n "${line:-}" ]; do
  name="${line%%$'\t'*}"
  case "$name" in ''|'#'*) continue ;; esac
  if binds_port "$line"; then
    printf '%s\n' "$line" >>"$work_dir/share0.tsv"
    continue
  fi
  printf '%s\n' "$line" >>"$work_dir/share$((i % workers)).tsv"
  i=$((i + 1))
done <"$SCENARIOS"
# The dealing above is the only thing keeping two of them apart, so it
# is checked on what it wrote: a `serve-start` scenario in any share
# but worker 0's fails the run before anything is drawn.
for ((k = 1; k < workers; k++)); do
  [ -f "$work_dir/share$k.tsv" ] || continue
  while IFS= read -r line; do
    if binds_port "$line"; then
      echo "FAIL: ${line%%$'\t'*} starts Serve and was dealt to worker $k;" \
        "every serve-start scenario must run on worker 0"
      exit 1
    fi
  done <"$work_dir/share$k.tsv"
done

# The workers that have a share, which is how many are started below.
started=0
for ((k = 0; k < workers; k++)); do
  if [ -f "$work_dir/share$k.tsv" ]; then started=$((started + 1)); fi
done
echo "rendering $total scenario(s) on $started workers, one Xvfb each;" \
  "each worker's log follows as it finishes"
declare -A worker_of
for ((k = 0; k < workers; k++)); do
  # A share is empty when the scenarios that would have filled it all
  # went to worker 0: no worker is started for it.
  [ -f "$work_dir/share$k.tsv" ] || continue
  DISPLAY="${displays[$k]}" HARNESS_STAGE=worker SCENARIOS="$work_dir/share$k.tsv" \
    bash "$HARNESS" >"$work_dir/worker$k.log" 2>&1 &
  pids+=("$!")
  worker_of[$!]=$k
done

listed=0 ran=0 failed=0 exact=0 loose=0 broken=0
# Only the workers still running are waited for: given a pid it has
# already reaped, `wait -n` returns that one again at once, and the
# first worker to finish is counted for all of them (it was, here,
# before the count check below refused the run).
running=("${pids[@]}")
while [ "${#running[@]}" -gt 0 ]; do
  done_pid=""
  wait -n -p done_pid "${running[@]}"
  status=$?
  k="${worker_of[$done_pid]}"
  still=()
  for p in "${running[@]}"; do [ "$p" = "$done_pid" ] || still+=("$p"); done
  running=("${still[@]}")
  echo "--- worker $k (DISPLAY=${displays[$k]}), exit $status"
  cat "$work_dir/worker$k.log"
  summary="$(grep '^WORKER ' "$work_dir/worker$k.log" | tail -n 1)"
  if [ -z "$summary" ]; then
    echo "FAIL: worker $k (DISPLAY=${displays[$k]}) ended with exit $status and" \
      "no WORKER line, so its $(grep -c . "$work_dir/share$k.tsv") scenario(s) were" \
      "not all judged"
    broken=$((broken + 1))
    continue
  fi
  for field in listed ran failed exact loose; do
    value="$(printf '%s\n' "$summary" | sed -n "s/.* $field=\([0-9]*\).*/\1/p")"
    printf -v "$field" '%d' "$(( ${!field} + ${value:-0} ))"
  done
done

if [ "$broken" -gt 0 ] || [ "$listed" -ne "$total" ]; then
  echo "FAIL: the workers accounted for $listed of the $total scenario(s) in" \
    "$SCENARIOS ($broken worker(s) ended without counts)"
  echo "$((total - listed)) of $total render scenario(s) unaccounted for"
  exit 1
fi

SWEEP_RAN=$ran SWEEP_FAILED=$failed SWEEP_EXACT=$exact SWEEP_LOOSE=$loose \
  HARNESS_STAGE=sweep bash "$HARNESS"
