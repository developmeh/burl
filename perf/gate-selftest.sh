#!/usr/bin/env bash
# perf/gate-selftest.sh -- checks.burl-perf-gate-selftest: perf/gate.sh
# on fixture summaries, one arm per verdict and per way a verdict could
# be wrong (plan 1509 slice 2).
#
#   gate-selftest.sh [GATE [BUDGETS]]   (defaults: gate.sh and budgets.tsv beside this file)
set -uo pipefail
gate=${1:-$(dirname "$0")/gate.sh}
real_budgets=${2:-$(dirname "$0")/budgets.tsv}
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
fails=0 arms=0

summary() { # FILE CPU LOAD then lines "measure median p10"
  local f=$1 cpu=$2 load=$3; shift 3
  {
    echo "# burl perf, fixture"
    echo "# machine: localhost, ${CPUS:-32} cpus, $cpu, 61.5 GiB, load $load 1.00 1.00"
    echo "# notebook: synth.burl, 1 bytes; n=5"
    local m md p
    for l in "$@"; do
      read -r m md p <<<"$l"
      printf '%-26s n=5    median=%-9s p10=%-9s p90=%-9s min=%-9s max=%s\n' "$m" "$md" "$p" "$md" "$p" "$md"
    done
  } >"$f"
}
# arm NAME WANT_RC PATTERN... -- runs $cmd, wants exit WANT_RC and every
# PATTERN (an ERE) on some line of the output.
arm() {
  local name=$1 want=$2; shift 2
  arms=$((arms + 1))
  local out rc=0
  out=$("${cmd[@]}" 2>&1) || rc=$?
  local bad=""
  [ "$rc" = "$want" ] || bad="exit $rc, wanted $want"
  for p in "$@"; do
    # A pattern starting with ! must match NO line.
    if [ "${p#!}" != "$p" ]; then
      grep -Eq -- "${p#!}" <<<"$out" && bad="${bad:+$bad; }a line matches /${p#!}/, and none should"
    else
      grep -Eq -- "$p" <<<"$out" || bad="${bad:+$bad; }no line matching /$p/"
    fi
  done
  if [ -n "$bad" ]; then
    fails=$((fails + 1)); echo "FAIL arm $name: $bad"; sed 's/^/    | /' <<<"$out"
  else
    echo "ok   arm $name"
  fi
}

B=$t/budgets.tsv
printf '%s\n' \
  '# fixture budgets' \
  $'32 cpus, AMD EPYC 9R14\tstart.warm\tbudget\t500\tx' \
  $'32 cpus, AMD EPYC 9R14\ttools_list\tbudget\t100\tx' \
  $'32 cpus, AMD EPYC 9R14\tread.large\tpending\t60\tlooser than Paul' \
  $'32 cpus, AMD EPYC 9R14\tframes.type.slow_share\twarn\t5\ttyping (Paul)' \
  $'32 cpus, AMD EPYC 9R14\tstart.cold\trecord\t-\trecorded, not gated (Paul)' \
  $'12 cpus, AMD Ryzen 5 5600G\tstart.warm\tbudget\t900\tx' >"$B"

ok=( "start.warm 400 390" "tools_list 50 49" "read.large 50 48" "frames.type.slow_share 3 2" "start.cold 14000 13900" )
summary "$t/ok.txt" "AMD EPYC 9R14" 2.5 "${ok[@]}"
cmd=(bash "$gate" "$B" "$t/ok.txt")
arm all-under 0 '^PASS +start\.warm +median=400 +p10=390 +n=5 +budget=500 +load=2\.5$' '^PASS +frames\.type\.slow_share .*target=5' \
  '^NOT JUDGED +start\.cold .*why=recorded, not gated \(Paul\)' '^gate: 4 PASS, 0 FAIL, 0 FLAKY, 0 WARN, 1 NOT JUDGED'

# Over on median AND p10: a FAIL candidate without a re-run.
summary "$t/over.txt" "AMD EPYC 9R14" 3 "start.warm 700 650" "tools_list 50 49" "read.large 50 48" "frames.type.slow_share 3 2" "start.cold 1 1"
cmd=(bash "$gate" "$B" "$t/over.txt")
arm over-is-candidate 1 '^FAIL +start\.warm +median=700 .*budget=500 .*candidate'

# Median over, p10 not: one slow draw does not fail.
summary "$t/onedraw.txt" "AMD EPYC 9R14" 3 "start.warm 700 450" "tools_list 50 49" "read.large 50 48" "frames.type.slow_share 3 2" "start.cold 1 1"
cmd=(bash "$gate" "$B" "$t/onedraw.txt")
arm median-only-passes 0 '^PASS +start\.warm +median=700 +p10=450'

# Exactly at the budget is not over it.
summary "$t/edge.txt" "AMD EPYC 9R14" 3 "start.warm 500 500" "tools_list 50 49" "read.large 50 48" "frames.type.slow_share 3 2" "start.cold 1 1"
cmd=(bash "$gate" "$B" "$t/edge.txt")
arm at-budget-passes 0 '^PASS +start\.warm +median=500'

# Re-run: over in both is a FAIL with both medians; over only in the
# first is FLAKY, which passes and is printed.
summary "$t/over2.txt" "AMD EPYC 9R14" 4 "start.warm 720 690" "tools_list 50 49" "read.large 50 48" "frames.type.slow_share 3 2" "start.cold 1 1"
cmd=(bash "$gate" "$B" "$t/over.txt" "$t/over2.txt")
arm over-twice-fails 1 '^FAIL +start\.warm +median=700 .* re-run median=720 .*load=3/4$' '^gate: .* 1 FAIL, 0 FLAKY'
cmd=(bash "$gate" "$B" "$t/over.txt" "$t/ok.txt")
arm over-then-under-is-flaky 0 '^FLAKY +start\.warm +over, then not: median=700 .* re-run median=400' '^gate: .* 0 FAIL, 1 FLAKY'

# pending: over is a WARN, never a FAIL.
summary "$t/pend.txt" "AMD EPYC 9R14" 3 "start.warm 400 390" "tools_list 50 49" "read.large 90 80" "frames.type.slow_share 3 2" "start.cold 1 1"
cmd=(bash "$gate" "$B" "$t/pend.txt")
arm pending-over-warns 0 '^WARN +read\.large .*pending budget=60 .*warn only, as Paul ruled'

# warn: over its target warns with the numbers, never fails.
summary "$t/type.txt" "AMD EPYC 9R14" 3 "start.warm 400 390" "tools_list 50 49" "read.large 50 48" "frames.type.slow_share 25 20" "start.cold 1 1"
cmd=(bash "$gate" "$B" "$t/type.txt")
arm typing-warns 0 '^WARN +frames\.type\.slow_share +median=25 +p10=20 +n=5 +target=5'

# A budgeted measure the harness did not take fails, and is not skipped.
summary "$t/missing.txt" "AMD EPYC 9R14" 3 "start.warm 400 390" "read.large 50 48" "frames.type.slow_share 3 2" "start.cold 1 1"
cmd=(bash "$gate" "$B" "$t/missing.txt")
arm missing-measure-fails 1 '^FAIL +tools_list +not in the summary'

# A machine with no budgets: every measure NOT JUDGED, counted, and said
# to be no pass.
summary "$t/intel.txt" "Intel Xeon Foo" 1 "${ok[@]}"
cmd=(bash "$gate" "$B" "$t/intel.txt")
arm unknown-cpu-is-loud 3 '^NOT JUDGED +start\.warm +median=400 .*why=no budgets for 32 cpus, Intel Xeon Foo' \
  '^gate: NOTHING WAS JUDGED -- this is not a pass$' '^gate: 0 PASS, 0 FAIL, 0 FLAKY, 0 WARN, 5 NOT JUDGED \(5 no budgets for 32 cpus, Intel Xeon Foo\)'

# The other machine's rows apply there, and only there: 700 passes the
# desk's 900 and is not judged against the box's 500.
CPUS=12 summary "$t/desk.txt" "AMD Ryzen 5 5600G with Radeon Graphics" 1 "start.warm 700 650"
cmd=(bash "$gate" "$B" "$t/desk.txt")
arm per-machine-rows 0 '^PASS +start\.warm +median=700 .*budget=900' '^gate: 1 PASS, 0 FAIL'

# A resized box (same model, 16 cpus) is another machine: its numbers
# are not judged against the 32-cpu budgets.
CPUS=16 summary "$t/big.txt" "AMD EPYC 9R14" 1 "${ok[@]}"
cmd=(bash "$gate" "$B" "$t/big.txt")
arm resized-box-not-judged 3 '^NOT JUDGED +start\.warm .*why=no budgets for 16 cpus, AMD EPYC 9R14' '^gate: NOTHING WAS JUDGED'

# The key is a prefix: 32 cpus is not 132 cpus.
CPUS=132 summary "$t/huge.txt" "AMD EPYC 9R14" 1 "${ok[@]}"
cmd=(bash "$gate" "$B" "$t/huge.txt")
arm key-is-a-prefix 3 '^NOT JUDGED +start\.warm .*why=no budgets for 132 cpus, AMD EPYC 9R14'

# The standing build box (r6i.2xlarge, Paul's REVIEW 1659 Q2 "A",
# 2026-11-22): its key is the exact model string /proc/cpuinfo gives it.
# It is judged under that string and under no near one -- another
# instance type reads NOT JUDGED, which is honest (plan 1509 BOXBUDGETS).
XEON="Intel(R) Xeon(R) Platinum 8375C CPU @ 2.90GHz"
XB=$t/xeon-budgets.tsv
printf '%s\n' \
  $'8 cpus, '"$XEON"$'\tstart.warm\tbudget\t500\tx' \
  $'8 cpus, '"$XEON"$'\tstart.cold\trecord\t-\trecorded, not gated (Paul)' >"$XB"
CPUS=8 summary "$t/xeon.txt" "$XEON" 2.5 "start.warm 400 390" "start.cold 14000 13900"
cmd=(bash "$gate" "$XB" "$t/xeon.txt")
arm standing-box-judged 0 '^PASS +start\.warm +median=400 .*budget=500' '^gate: 1 PASS, 0 FAIL'
CPUS=8 summary "$t/xeon-other-model.txt" "Intel(R) Xeon(R) Platinum 8488C" 2.5 "start.warm 400 390" "start.cold 14000 13900"
cmd=(bash "$gate" "$XB" "$t/xeon-other-model.txt")
arm other-xeon-not-judged 3 '^NOT JUDGED +start\.warm .*why=no budgets for 8 cpus, Intel\(R\) Xeon\(R\) Platinum 8488C' '^gate: NOTHING WAS JUDGED'
CPUS=16 summary "$t/xeon16.txt" "$XEON" 2.5 "start.warm 400 390" "start.cold 14000 13900"
cmd=(bash "$gate" "$XB" "$t/xeon16.txt")
arm xeon-resized-not-judged 3 '^gate: NOTHING WAS JUDGED'
CPUS=8 summary "$t/xeon-clock.txt" "Intel(R) Xeon(R) Platinum 8375C CPU @ 3.50GHz" 2.5 "start.warm 400 390" "start.cold 14000 13900"
cmd=(bash "$gate" "$XB" "$t/xeon-clock.txt")
arm xeon-other-clock-not-judged 3 '^gate: NOTHING WAS JUDGED'

# The real budgets.tsv judges the standing box: a summary built from the
# file's own rows for that key (every measure, at its limit, so nothing
# is over) must judge and not exit 3. Red until the rows land.
{
  echo "# burl perf, built from perf/budgets.tsv's own rows"
  echo "# machine: localhost, 8 cpus, $XEON, 61.5 GiB, load 1.00 1.00 1.00"
  awk -F'\t' -v k="8 cpus, $XEON" '$1 == k { v = ($4 == "-" ? 1 : $4); printf "%-26s n=5    median=%s p10=%s p90=%s min=%s max=%s\n", $2, v, v, v, v, v }' "$real_budgets"
} >"$t/real-xeon.txt"
cmd=(bash "$gate" "$real_budgets" "$t/real-xeon.txt")
arm real-budgets-judge-the-standing-box 0 '^PASS ' '!NOTHING WAS JUDGED' '!^FAIL'

# The upgraded desktop (a Ryzen 9 5950X, plan 1509 DESKBUDGETS): judged
# under the exact string /proc/cpuinfo gives it, and under no near one.
RYZEN="AMD Ryzen 9 5950X 16-Core Processor"
RB=$t/ryzen-budgets.tsv
printf '%s\n' \
  $'32 cpus, '"$RYZEN"$'\tstart.warm\tpending\t500\tx' \
  $'32 cpus, '"$RYZEN"$'\ttools_list\tbudget\t100\tx' >"$RB"
CPUS=32 summary "$t/ryzen.txt" "$RYZEN" 1.5 "start.warm 455 450" "tools_list 37 36"
cmd=(bash "$gate" "$RB" "$t/ryzen.txt")
arm desk-judged 0 '^PASS +start\.warm +median=455 ' '^PASS +tools_list ' '^gate: 2 PASS'
CPUS=32 summary "$t/ryzen-slow.txt" "$RYZEN" 1.5 "start.warm 571 556" "tools_list 37 36"
cmd=(bash "$gate" "$RB" "$t/ryzen-slow.txt")
arm desk-start-warm-over-only-warns 0 '^WARN +start\.warm ' '!^FAIL'
CPUS=32 summary "$t/ryzen-other.txt" "AMD Ryzen 9 5900X 12-Core Processor" 1.5 "start.warm 455 450" "tools_list 37 36"
cmd=(bash "$gate" "$RB" "$t/ryzen-other.txt")
arm other-ryzen-not-judged 3 '^gate: NOTHING WAS JUDGED'
CPUS=12 summary "$t/ryzen12.txt" "$RYZEN" 1.5 "start.warm 455 450" "tools_list 37 36"
cmd=(bash "$gate" "$RB" "$t/ryzen12.txt")
arm desk-other-cpu-count-not-judged 3 '^gate: NOTHING WAS JUDGED'
{
  echo "# burl perf, built from perf/budgets.tsv's own rows"
  echo "# machine: localhost, 32 cpus, $RYZEN, 46.9 GiB, load 1.00 1.00 1.00"
  awk -F'\t' -v k="32 cpus, $RYZEN" '$1 == k { v = ($4 == "-" ? 1 : $4); printf "%-26s n=5    median=%s p10=%s p90=%s min=%s max=%s\n", $2, v, v, v, v, v }' "$real_budgets"
} >"$t/real-ryzen.txt"
cmd=(bash "$gate" "$real_budgets" "$t/real-ryzen.txt")
arm real-budgets-judge-the-desk 0 '^PASS ' '!NOTHING WAS JUDGED' '!^FAIL'

# PERF-QUIET-A (plan 281): on the desk, read.large and pickup.frame cross
# their budgets on load alone (measured 2026-12-08: read.large's p10 68.3
# at load 33 and 79.0 at 46 against 60; pickup.frame's 90.7 at 29 against
# 100), so the real rows carry a load line of 24, as the writes do. Over
# the line both are NOT JUDGED for load; under it they are judged.
deskload() { # FILE LOAD: the desk's real rows at their limits, the two over
  {
    echo "# burl perf, built from perf/budgets.tsv's own rows"
    echo "# machine: localhost, 32 cpus, $RYZEN, 46.9 GiB, load $2 1.00 1.00"
    awk -F'\t' -v k="32 cpus, $RYZEN" '$1 == k {
      v = ($4 == "-" ? 1 : $4)
      if ($2 == "read.large") v = 70
      if ($2 == "pickup.frame") v = 140
      printf "%-26s n=5    median=%s p10=%s p90=%s min=%s max=%s\n", $2, v, v, v, v, v }' "$real_budgets"
  } >"$1"
}
deskload "$t/desk-busy.txt" 30
cmd=(bash "$gate" "$real_budgets" "$t/desk-busy.txt")
arm desk-read-large-over-the-line-skips 0 '^NOT JUDGED +read\.large +median=70 .*why=load 30 > 24, its line +limit=60' \
  '^NOT JUDGED +pickup\.frame +median=140 .*why=load 30 > 24, its line +limit=100' '!^FAIL'
deskload "$t/desk-quiet.txt" 20
cmd=(bash "$gate" "$real_budgets" "$t/desk-quiet.txt")
arm desk-read-large-under-the-line-judges 1 '^FAIL +read\.large +median=70 .*budget=60 +load=20' \
  '^FAIL +pickup\.frame +median=140 .*budget=100 +load=20'

# Bad input is exit 2, not a pass.
printf 'EPYC 9R14\tstart.warm\tbugdet\t500\tx\n' >"$t/bad.tsv"
cmd=(bash "$gate" "$t/bad.tsv" "$t/ok.txt")
arm bad-kind-refused 2 'bad budgets row'
grep -v '^# machine' "$t/ok.txt" >"$t/nomachine.txt"
cmd=(bash "$gate" "$B" "$t/nomachine.txt")
arm no-machine-line-refused 2 'no # machine: line'

# A bad row BETWEEN good ones is still exit 2, and does not drop the rows
# after it into a pass (burl-support2: awk's END replaced the exit value).
printf '%s\n' $'32 cpus, AMD EPYC 9R14\ttools_list\tbudget\t100\tx' 'this row is bad' \
  $'32 cpus, AMD EPYC 9R14\tread.small\tbudget\t10\tx' >"$t/midbad.tsv"
summary "$t/slowread.txt" "AMD EPYC 9R14" 1 "tools_list 50 49" "read.small 20 15"
cmd=(bash "$gate" "$t/midbad.tsv" "$t/slowread.txt")
arm bad-row-in-the-middle-refused 2 'bad budgets row 2'

# A re-run from another machine cannot clear run 1: refused, not FLAKY.
CPUS=12 summary "$t/otherbox.txt" "AMD Ryzen 5 5600G with Radeon Graphics" 1 "${ok[@]}"
cmd=(bash "$gate" "$B" "$t/over.txt" "$t/otherbox.txt")
arm rerun-from-another-machine-refused 2 're-run is from another machine'

# Two keys matching one machine would judge each measure twice.
{ cat "$B"; printf '%s\n' $'32 cpus, AMD\ttools_list\tbudget\t100\tx'; } >"$t/twokeys.tsv"
cmd=(bash "$gate" "$t/twokeys.tsv" "$t/ok.txt")
arm two-keys-refused 2 'more than one budgets key matches'

# Load-limited rows (the sixth column): judged at or under their line,
# NOT JUDGED over it, counted, and named in the FIRST line when every one
# of them was skipped (burl-coordinator, 2026-11-19).
LB=$t/load-budgets.tsv
printf '%s\n' \
  $'32 cpus, AMD EPYC 9R14\tstart.warm\tbudget\t500\tx' \
  $'32 cpus, AMD EPYC 9R14\twrite.set_line\tbudget\t150\tx\t20' \
  $'32 cpus, AMD EPYC 9R14\tquestion.ask\tbudget\t150\tx\t20' >"$LB"
summary "$t/quiet.txt" "AMD EPYC 9R14" 10 "start.warm 400 390" "write.set_line 120 110" "question.ask 120 110"
cmd=(bash "$gate" "$LB" "$t/quiet.txt")
arm under-the-line-judges 0 '^PASS +write\.set_line +median=120 .*budget=150 +load=10$' '^gate: load 10, 0 measure\(s\) skipped for load$' '!EVERY LOAD-LIMITED'

# Over the line, a slow write is not judged: no FAIL, no candidate.
summary "$t/busy.txt" "AMD EPYC 9R14" 39.5 "start.warm 400 390" "write.set_line 219 136" "question.ask 208 163"
cmd=(bash "$gate" "$LB" "$t/busy.txt")
arm over-the-line-skips 0 '^gate: EVERY LOAD-LIMITED MEASURE WAS SKIPPED \(2 of them\): load 39\.5 is over their line$' \
  '^NOT JUDGED +question\.ask +median=208 .*why=load 39\.5 > 20, its line' '^PASS +start\.warm' \
  '^gate: load 39\.5, 2 measure\(s\) skipped for load$' '!^FAIL'
# ... and the EVERY line is the first line of all.
out=$(bash "$gate" "$LB" "$t/busy.txt" 2>&1 | head -1)
arms=$((arms + 1))
if grep -q '^gate: EVERY LOAD-LIMITED' <<<"$out"; then echo "ok   arm every-skipped-is-the-first-line"; else fails=$((fails + 1)); echo "FAIL arm every-skipped-is-the-first-line: first line is: $out"; fi

# Some skipped, not all: counted, and no EVERY line.
printf '%s\n' $'32 cpus, AMD EPYC 9R14\twrite.set_line\tbudget\t150\tx\t20' \
  $'32 cpus, AMD EPYC 9R14\tquestion.ask\tbudget\t300\tx\t50' >"$t/some.tsv"
cmd=(bash "$gate" "$t/some.tsv" "$t/busy.txt")
arm some-skipped-is-not-every 0 '^gate: load 39\.5, 1 measure\(s\) skipped for load$' '^PASS +question\.ask +median=208 .*budget=300' '!EVERY LOAD-LIMITED'

# A re-run over the line cannot clear a reading taken under it.
summary "$t/quietover.txt" "AMD EPYC 9R14" 10 "start.warm 400 390" "write.set_line 200 190" "question.ask 120 110"
cmd=(bash "$gate" "$LB" "$t/quietover.txt" "$t/busy.txt")
arm busy-rerun-cannot-clear 1 '^FAIL +write\.set_line +median=200 .*re-run at load 39\.5, over its line 20: it cannot clear run 1'

# The sixth column has to be a number.
printf '%s\n' $'32 cpus, AMD EPYC 9R14\twrite.set_line\tbudget\t150\tx\tforty' >"$t/badload.tsv"
cmd=(bash "$gate" "$t/badload.tsv" "$t/quiet.txt")
arm bad-load-column-refused 2 'bad budgets row 1'

# A machine line with no numeric load is a broken summary, not an idle
# machine: refused (burl-support2: it read as load 0 and judged the writes).
sed 's/, load [0-9.]* .*$//' "$t/busy.txt" >"$t/noload.txt"
cmd=(bash "$gate" "$LB" "$t/noload.txt")
arm no-load-refused 2 'no numeric load on the # machine: line'
sed 's/, load [0-9.]* .*$/, load /' "$t/busy.txt" >"$t/emptyload.txt"
cmd=(bash "$gate" "$LB" "$t/emptyload.txt")
arm empty-load-refused 2 'no numeric load on the # machine: line'

# One row per machine key and measure.
{ cat "$B"; printf '%s\n' $'32 cpus, AMD EPYC 9R14\ttools_list\tbudget\t200\tx'; } >"$t/dup.tsv"
cmd=(bash "$gate" "$t/dup.tsv" "$t/ok.txt")
arm repeated-row-refused 2 'repeats tools_list for 32 cpus, AMD EPYC 9R14'

echo "gate selftest: $arms arm(s), $fails failed"
[ "$fails" = 0 ]
