#!/usr/bin/env bash
# perf/evidence-selftest.sh -- checks.burl-perf-evidence-selftest:
# perf/hoststat.sh and perf/worst-frames.sh on hand-made inputs (plan
# 1509, the open finding on 16-cpu stalls).
#
#   evidence-selftest.sh [HOSTSTAT WORST]   (default: beside this)
set -uo pipefail
here=$(dirname "$0")
hoststat=${1:-$here/hoststat.sh} worst=${2:-$here/worst-frames.sh}
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
fails=0 arms=0

# arm NAME WANT_RC -- CMD... -- PATTERN...: runs CMD; wants exit WANT_RC
# and every PATTERN (an ERE, `!` in front for must-not-match, `=` in
# front for the whole output exactly).
arm() {
  local name=$1 want=$2; shift 3
  local cmd=()
  while [ "$1" != "--" ]; do cmd+=("$1"); shift; done
  shift
  arms=$((arms + 1))
  local out rc=0 bad=""
  out=$("${cmd[@]}" 2>&1) || rc=$?
  [ "$rc" = "$want" ] || bad="exit $rc, wanted $want"
  for p in "$@"; do
    case ${p:0:1} in
      "!") grep -Eq -- "${p:1}" <<<"$out" && bad="${bad:+$bad; }a line matches /${p:1}/" ;;
      "=") [ "$out" = "${p:1}" ] || bad="${bad:+$bad; }the output is not exactly what was wanted" ;;
      *) grep -Eq -- "$p" <<<"$out" || bad="${bad:+$bad; }no line matching /$p/" ;;
    esac
  done
  if [ -n "$bad" ]; then fails=$((fails + 1)); echo "FAIL arm $name: $bad"; sed 's/^/    | /' <<<"$out"; else echo "ok   arm $name"; fi
}

# /proc/stat's aggregate line: user nice system idle iowait irq softirq
# steal guest guest_nice. Between a and b: 1000 ticks, of which idle 500
# and iowait 100, so busy 40.0, iowait 10.0, steal 0.0. The per-cpu lines
# and the guest columns must not count.
printf '%s\n' 'cpu  1000 0 500 8000 200 0 0 0 999 0' 'cpu0 1 1 1 1 1 1 1 1 1 1' 'intr 5' >"$t/a"
printf '%s\n' 'cpu  1300 0 600 8500 300 0 0 0 1999 0' 'cpu0 9 9 9 9 9 9 9 9 9 9' 'intr 9' >"$t/b"
arm hoststat-busy-and-iowait 0 -- bash "$hoststat" "$t/a" "$t/b" -- '=40.0 10.0 0.0'

# All of it idle.
printf '%s\n' 'cpu  1000 0 500 9000 200 0 0 0 0 0' >"$t/c"
arm hoststat-idle 0 -- bash "$hoststat" "$t/a" "$t/c" -- '=0.0 0.0 0.0'

# Steal is its own number, not busy: 200 of 1000 ticks taken by the
# hypervisor, 300 worked (user 200, irq 50, softirq 50), idle 500.
printf '%s\n' 'cpu  1200 0 500 8500 200 50 50 200 0 0' >"$t/s"
arm hoststat-steal-apart-from-busy 0 -- bash "$hoststat" "$t/a" "$t/s" -- '=30.0 0.0 20.0'

# iowait going backwards (proc(5): it "can decrease"): clamped at 0, so
# no negative sample reaches the summary, which would fail it.
printf '%s\n' 'cpu  1300 0 600 8600 150 0 0 0 0 0' >"$t/back"
arm hoststat-iowait-backwards-clamps 0 -- bash "$hoststat" "$t/a" "$t/back" -- '=40.0 0.0 0.0' '!-'

arm hoststat-no-time-refuses 2 -- bash "$hoststat" "$t/a" "$t/a" -- 'no time passed'
printf '%s\n' 'intr 5' >"$t/nocpu"
arm hoststat-no-cpu-line-refuses 2 -- bash "$hoststat" "$t/nocpu" "$t/b" -- 'no cpu line in BEFORE'

# A run's frame log and its windows. Frame 2 is a 40 ms stall in the
# scroll window; frame 5 is an 883 ms open, handed note 77; frame 3 is a
# 483 ms frame in no window. The global top 2 is the open and frame 3,
# and the stall must still be listed below them (burl-support2).
mkdir -p "$t/run"
printf '%s\n' \
  $'1\t1000\t16.7\t9\t1\t0\t2.0\t3.0\t0.0\t-\t-' \
  $'2\t1017\t40.0\t9\t1\t0\t2.5\t3.5\t0.0\t-\t-' \
  $'3\t1700\t483.0\t9\t1\t0\t450.5\t460.0\t0.0\t-\t-' \
  $'4\t1717\t16.7\t9\t1\t0\t2.0\t3.0\t0.0\t-\t-' \
  $'5\t2400\t883.0\t9\t1\t0\t5.0\t9.0\t0.0\t-\t77' >"$t/run/frames-1.tsv"
printf '%s\n' $'frames.scroll\t1000\t1600' $'open.frame.table\t2300\t2500' >"$t/run/windows-1.tsv"
arm worst-top-and-the-stall-beside-them 0 -- bash "$worst" 2 "$t/run/frames-1.tsv" -- \
  '=frames-1.tsv  frame 5  at 1400  883.0 ms  draw 5.0  composite 9.0  note 77  in open.frame.table  phases -
frames-1.tsv  frame 3  at 700  483.0 ms  draw 450.5  composite 460.0  note -  in -  phases -
frames-1.tsv  stall in frames.scroll  frame 2  at 17  40.0 ms  draw 2.5  composite 3.5  phases -
frames-1.tsv  stalls: frames.idle 0, frames.scroll 1'

# A log with the five phase columns (plan 1509): the table's second
# frame, 1652 ms, with 2 ms of draw, as the evidence run saw it. Its time
# is in update (1610, of which 3.5 a database refresh), and other is the
# interval less update, yield, jobs and composite: 1652 - 1610 - 0.5 -
# 1.0 - 4.4 = 36.1.
printf '%s\n' \
  $'1\t1000\t16.7\t9\t1\t0\t2.0\t3.0\t0.0\t-\t-\t10.0\t0.5\t0.0\t1.0\t0.2' \
  $'2\t2652\t1652.0\t9\t1\t0\t2.0\t4.4\t0.0\t-\t-\t1610.0\t3.5\t0.125\t0.5\t1.0' >"$t/run/frames-4.tsv"
printf '%s\n' $'open.frame.table\t1000\t3000' >"$t/run/windows-4.tsv"
arm worst-names-the-phase 0 -- bash "$worst" 1 "$t/run/frames-4.tsv" -- \
  '=frames-4.tsv  frame 2  at 1652  1652.0 ms  draw 2.0  composite 4.4  note -  in open.frame.table  update 1610.0 (db 3.5/0.125)  yield 0.5  jobs 1.0  other 36.1
frames-4.tsv  stalls: frames.idle 0, frames.scroll 0'

# With the write's three parts (nineteen columns): the same frame, its
# write 1607 ms of which the compaction 1604.
printf '%s\n' \
  $'1\t1000\t16.7\t9\t1\t0\t2.0\t3.0\t0.0\t-\t-\t10.0\t0.5\t0.0\t1.0\t0.2\t0.0\t0.0\t0.0' \
  $'2\t2652\t1652.0\t9\t1\t0\t2.0\t4.4\t0.0\t-\t-\t1610.0\t0.1\t1607.0\t0.5\t1.0\t2.0\t0.0\t1604.0' >"$t/run/frames-5.tsv"
printf '%s\n' $'open.frame.table\t1000\t3000' >"$t/run/windows-5.tsv"
arm worst-names-the-write-part 0 -- bash "$worst" 1 "$t/run/frames-5.tsv" -- \
  '^frames-5\.tsv  frame 2  .*  update 1610\.0 \(db 0\.1/1607\.0: flush 2\.0 save 0\.0 compact 1604\.0\)  yield 0\.5  jobs 1\.0  other 36\.1$'

# More than 20 stalls: 20 listed, then a count.
awk 'BEGIN { for (i = 1; i <= 30; i++) printf "%d\t%d\t50.0\t9\t1\t0\t1.0\t2.0\t0.0\t-\t-\n", i, 1000 + i * 50 }' >"$t/run/frames-3.tsv"
printf '%s\n' $'frames.idle\t1000\t9000' >"$t/run/windows-3.tsv"
arm worst-stalls-capped-at-20 0 -- bash "$worst" 1 "$t/run/frames-3.tsv" -- \
  '^frames-3\.tsv  stall in frames\.idle  frame 20 ' '!stall in frames\.idle  frame 21 ' '^frames-3\.tsv  \.\.\. and 10 more stalls$'

# The old four-column log (before plan 186's frame ring), with no
# windows file: `-` for what it lacks, and it says what it cannot do.
printf '%s\n' $'1\t1000\t16.7\t9' $'2\t1100\t100.0\t9' >"$t/frames-2.tsv"
arm worst-short-columns-no-windows 0 -- bash "$worst" 1 "$t/frames-2.tsv" -- \
  '=frames-2.tsv  (no windows file: frames are not labelled, stalls not listed)
frames-2.tsv  frame 2  at 100  100.0 ms  draw -  composite -  note -  in -  phases -
frames-2.tsv  stalls: frames.idle 0, frames.scroll 0'

# A long log (a real run has about 2,500 frames; 50,000 makes sure the
# pipe fills): the cut must not break sort's pipe and fail under pipefail.
awk 'BEGIN { for (i = 1; i <= 50000; i++) printf "%d\t%d\t%.1f\t9\t1\t0\t1.0\t2.0\t0.0\t-\t-\n", i, 1000 + i * 17, (i == 777 ? 999.0 : 16.7) }' >"$t/frames-big.tsv"
arm worst-long-log-keeps-its-pipe 0 -- bash "$worst" 2 "$t/frames-big.tsv" -- \
  '^frames-big\.tsv  frame 777  at 13192  999\.0 ms' '!Broken pipe' '!write error'

arm worst-missing-log-says-so 0 -- bash "$worst" 3 "$t/frames-9.tsv" -- '^frames-9\.tsv  \(empty or missing\)$'
arm worst-bad-count-refuses 2 -- bash "$worst" 0 "$t/run/frames-1.tsv" -- 'N must be a positive count'

echo "evidence-selftest: $((arms - fails)) of $arms arms passed"
[ "$fails" -eq 0 ]
