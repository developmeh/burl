#!/usr/bin/env bash
# spec-shards.sh N BIN [ARGS...]: run a compiled spec binary as N
# processes at once, each taking every Nth example (Crystal's own
# SPEC_SPLIT=i%N), and pass only if together they ran the whole suite
# and every one of them passed (plan 281, SPECSHARD).
#
# Measured on the desk (2026-12-08, backend, start load 15): one process
# 7:43, four 2:26. The suite is serial within a process, so a 32-core
# builder had been running it on one core.
#
# Each shard gets its own HOME and its own TMPDIR, beside the caller's
# TMPDIR (see below), so nothing one writes under either is another's. The suite's total
# comes from a --dry-run of the same binary with the same ARGS, which
# runs no example; the shards' example counts must add up to it, so a
# filter that dropped examples cannot pass for a green run.
#
# Prints each shard's whole log, in order, then one block: every shard's
# summary, every failing example's `crystal spec FILE:LINE # ...` line
# from all of them, and the verdict last. That block is what a kept log
# tail shows (box-mutant reads the failing-example lines from it).
#
# Exit 0 when all passed and the counts add up; 1 otherwise; 2 for bad
# arguments.
set -uo pipefail
die() { echo "spec-shards: $*" >&2; exit 2; }
[ $# -ge 2 ] || die "usage: spec-shards.sh N BIN [ARGS...]"
n=$1 bin=$2
shift 2
case $n in '' | *[!0-9]* | 0) die "N is a whole number of shards, 1 or more: $n" ;; esac
[ -x "$bin" ] || die "no spec binary at $bin"

base=$(mktemp -d "${TMPDIR:-/tmp}/spec-shards.XXXXXX") || exit 2
# Each shard's TMPDIR and HOME sit BESIDE the caller's TMPDIR, not
# under it: $TMPDIR.<i> and $TMPDIR.<i>.h. The suite binds Unix sockets
# under both (the account site, File.tempname("bh"), is under TMPDIR),
# and a socket path has a 107-byte cap; a shard directory nested under
# TMPDIR made eight examples fail to bind (measured, 2026-12-08), where
# a sibling is two characters longer than the serial run's.
root=${TMPDIR:-$(mktemp -d /tmp/s.XXXXXX)}
summary_re='^([0-9]+) examples, ([0-9]+) failures, ([0-9]+) errors, ([0-9]+) pending'

# The suite's size, from the binary itself: a dry run reports every
# example it would run as passed and runs none of them. SPEC_SPLIT is
# unset rather than emptied: Crystal reads an empty one as a split and
# dies on it ("Invalid Int32").
env -u SPEC_SPLIT "$bin" --dry-run --no-color "$@" >"$base/dry" 2>&1
total=$(grep -E "$summary_re" "$base/dry" | tail -1 | cut -d' ' -f1)
if [ -z "$total" ]; then
  echo "spec-shards: a dry run of $bin printed no summary, so the suite's size is unknown; its last lines:"
  tail -10 "$base/dry"
  exit 1
fi

pids=()
for i in $(seq 0 $((n - 1))); do
  d="$base/$i"
  mkdir -p "$d" "$root.$i" "$root.$i.h"
  (
    export HOME="$root.$i.h" TMPDIR="$root.$i" SPEC_SPLIT="$i%$n"
    start=$(date +%s)
    "$bin" "$@" >"$d/log" 2>&1
    echo "$? $(($(date +%s) - start))" >"$d/rc"
  ) &
  pids+=($!)
done
for p in "${pids[@]}"; do wait "$p"; done

failed=0 sum=0
for i in $(seq 0 $((n - 1))); do
  read -r rc secs <"$base/$i/rc"
  echo "== shard $i of $n (SPEC_SPLIT=$i%$n): exit $rc, ${secs} s"
  cat "$base/$i/log"
done

echo
echo "== spec-shards: $n shards"
for i in $(seq 0 $((n - 1))); do
  read -r rc secs <"$base/$i/rc"
  line=$(grep -E "$summary_re" "$base/$i/log" | tail -1)
  if [ -z "$line" ]; then
    echo "shard $i: exit $rc, ${secs} s, and no summary: it did not finish"
    failed=1
    continue
  fi
  echo "shard $i: exit $rc, ${secs} s: $line"
  [ "$rc" = 0 ] || failed=1
  sum=$((sum + ${line%% *}))
done
grep -hE '^crystal spec [^ ]+:[0-9]+ # ' "$base"/*/log | sort -u
# A shard the cap stopped has no summary of its own; this says why.
grep -H '^spec-cap: stopped by the cap' "$base"/*/log | sed 's|^.*/\([0-9]*\)/log:|shard \1: |'
if [ "$failed" = 0 ] && [ "$sum" != "$total" ]; then
  echo "spec-shards: the shards ran $sum examples and the suite has $total"
  failed=1
fi
if [ "$failed" = 0 ]; then
  echo "spec-shards: every shard passed, $sum of $total examples"
else
  echo "spec-shards: FAILED"
fi
exit "$failed"
