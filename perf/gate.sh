#!/usr/bin/env bash
# perf/gate.sh -- plan 1509 slice 2: judge a harness summary against the
# budgets.
#
#   gate.sh BUDGETS.tsv SUMMARY.txt [RERUN_SUMMARY.txt]
#
# BUDGETS.tsv rows, tab-separated, `#` lines ignored:
#
#   <cpu>  <measure>  <kind>  <limit>  <note>  [<max load>]
#
# <max load>, when given, is the highest 1-minute load (the summary's
# `load` on its `# machine:` line) at which the row is judged. Above it
# the row is NOT JUDGED, why=load: agent writes run +70-80% on a box at
# load ~40 with no regression (plan 1509, 2026-11-19), and on the desk
# read.large and pickup.frame cross their budgets from about load 30
# (PERF-QUIET-A, 2026-12-08), so a reading there says nothing about burl.
# The last line counts what load skipped, and when it skipped every row
# that has a <max load>, the FIRST line says so, with how many: a gate
# that keeps skipping them has to look like it.
#
# <cpu> is matched as a PREFIX of "<N> cpus, <model>" from the summary's
# `# machine:` line, so each machine the gate can land on has budgets
# measured there (a full check runs on whichever builder takes it). A
# resized box is another machine: same model, another count. The kinds:
#
#   budget   PASS, or FAIL when the median AND p10 are both over <limit>
#            (one slow draw cannot fail it)
#   pending  judged like a budget, but over it is a WARN, not a FAIL: a
#            limit Paul keeps as a warning until the code meets it
#            (plan 1509, ruled 2026-11-19)
#   warn     WARN when the median is over <limit> (a target), PASS when
#            not, never FAIL: typing, until its fix lands (Paul)
#   record   NOT JUDGED, why=<note>: cold start (Paul)
#
# Every line names the measure, its median, p10 and n, the limit and the
# machine's load. A machine with no rows reports every measure the file
# budgets anywhere as NOT JUDGED, and the last line counts them: an
# unjudged gate is never folded into a pass.
#
# The re-run. Without RERUN_SUMMARY, exit 1 means at least one budget is
# over (a FAIL candidate) and the caller runs the harness again. With
# it, a budget over in the first run is judged again on the second: over
# in both is a FAIL with both medians, over only in the first is FLAKY,
# which passes and is printed so a gate that needed a re-run says so.
#
# Exit: 0 no FAIL, 1 a FAIL (or a candidate, without a re-run), 2 bad
# input (a bad budgets row, no machine line, a re-run from another
# machine, two keys matching one machine), 3 nothing was judged (no
# budgets for this machine). checks.burl-perf-gate fails on 3 too: a
# gate that judged nothing is not green.
set -euo pipefail
[ "$#" -ge 2 ] && [ "$#" -le 3 ] || { echo "usage: gate.sh BUDGETS.tsv SUMMARY.txt [RERUN_SUMMARY.txt]" >&2; exit 2; }
budgets=$1 first=$2 second=${3:-}
for f in "$budgets" "$first" ${second:+"$second"}; do
  [ -f "$f" ] || { echo "gate: no file $f" >&2; exit 2; }
done

awk -F'\t' -v second="$second" '
  function machine(file,   line, cpu, load, w, kv, i, m) {
    while ((getline line < file) > 0) {
      if (line ~ /^# machine: /) {
        cpu = line; sub(/^# machine: [^,]*, /, "", cpu); sub(/, [0-9.]+ GiB.*/, "", cpu)
        load = line; sub(/.*, load /, "", load); sub(/ .*/, "", load)
        MCPU[file] = cpu; MLOAD[file] = load
      } else if (line !~ /^#/ && line ~ / median=/) {
        split(line, w, /[ ]+/)
        m = w[1]
        for (i = 2; i in w; i++) { split(w[i], kv, "="); S[file, m, kv[1]] = kv[2] }
        S[file, m] = 1
      }
    }
    close(file)
    if (!(file in MCPU)) { print "gate: no # machine: line in " file > "/dev/stderr"; exit 2 }
    # A summary whose machine line carries no numeric load is broken: the
    # load lines would read it as 0, an idle machine (burl-support2).
    if (MLOAD[file] !~ /^[0-9]+([.][0-9]+)?$/) { print "gate: no numeric load on the # machine: line in " file " (read \"" MLOAD[file] "\")" > "/dev/stderr"; exit 2 }
  }
  function over(file, m, limit) { return S[file, m, "median"] + 0 > limit + 0 && S[file, m, "p10"] + 0 > limit + 0 }
  function vals(file, m) { return sprintf("median=%s  p10=%s  n=%s", S[file, m, "median"], S[file, m, "p10"], S[file, m, "n"]) }
  function say(verdict, rest) { printf "%-11s %s\n", verdict, rest; count[verdict]++ }
  NR == FNR {
    if ($0 ~ /^#/ || $0 ~ /^[ \t]*$/) next
    if ((NF != 5 && NF != 6) || $3 !~ /^(budget|pending|warn|record)$/ || ($3 != "record" && $4 !~ /^[0-9]+([.][0-9]+)?$/) || (NF == 6 && $6 !~ /^[0-9]+([.][0-9]+)?$/)) {
      # `exit` in a main rule still runs END, and an exit there would
      # replace this value, so END checks `bad` first (burl-support2:
      # a bad row in the middle exited 0 and dropped the rows after it).
      print "gate: bad budgets row " FNR ": " $0 > "/dev/stderr"; bad = 1; exit
    }
    # One row per machine key and measure: a second would be judged and
    # counted twice (burl-support2).
    if (($1 SUBSEP $2) in pair) { print "gate: budgets row " FNR " repeats " $2 " for " $1 > "/dev/stderr"; bad = 1; exit }
    pair[$1, $2]
    rows++; RCPU[rows] = $1; RM[rows] = $2; RK[rows] = $3; RL[rows] = $4; RN[rows] = $5; RML[rows] = (NF == 6 ? $6 : "")
    next
  }
  END {
    if (bad) exit 2
    if (!rows) { print "gate: no budgets" > "/dev/stderr"; exit 2 }
    f = ARGV[2]
    machine(f); if (second != "") machine(second)
    cpu = MCPU[f]; load = MLOAD[f]
    # A re-run on another machine cannot confirm or clear a reading
    # judged against the budgets of this machine (burl-support2).
    if (second != "" && MCPU[second] != cpu) {
      print "gate: the re-run is from another machine (" MCPU[second] ") than run 1 (" cpu "): it cannot judge run 1" > "/dev/stderr"; exit 2
    }
    # Rows judged only up to a load: how many apply here, and how many
    # the load of this run puts out of reach. When it is all of them, the first
    # line says so (burl-coordinator).
    for (r = 1; r <= rows; r++) if (index(cpu, RCPU[r]) == 1 && RML[r] != "") { loadrows++; if (load + 0 > RML[r] + 0) loadskipped++ }
    if (loadrows && loadskipped == loadrows) printf "gate: EVERY LOAD-LIMITED MEASURE WAS SKIPPED (%d of them): load %s is over their line\n", loadrows, load
    printf "gate: machine %s, load %s%s\n", cpu, load, (second != "" ? ", re-run at load " MLOAD[second] : "")
    for (r = 1; r <= rows; r++) if ((index(cpu, RCPU[r]) == 1)) { mine++; if (!(RCPU[r] in keys)) { keys[RCPU[r]]; nkeys++ } }
    if (nkeys > 1) { print "gate: more than one budgets key matches " cpu ": each measure would be judged twice" > "/dev/stderr"; exit 2 }
    fails = 0
    if (!mine) {
      for (r = 1; r <= rows; r++) if (!seen[RM[r]]++) {
        say("NOT JUDGED", sprintf("%s  %s  why=no budgets for %s  load=%s", RM[r], (S[f, RM[r]] ? vals(f, RM[r]) : "not measured"), cpu, load))
        unjudged_why["no budgets for " cpu]++
      }
    }
    for (r = 1; r <= rows; r++) {
      if (!(index(cpu, RCPU[r]) == 1)) continue
      m = RM[r]; k = RK[r]; lim = RL[r]
      if (!S[f, m]) {
        if (k == "record") { say("NOT JUDGED", m "  not measured  why=" RN[r]); unjudged_why[RN[r]]++; continue }
        say("FAIL", sprintf("%s  not in the summary: the harness did not take it  limit=%s  load=%s", m, lim, load)); fails++; continue
      }
      if (k == "record") { say("NOT JUDGED", sprintf("%s  %s  why=%s  load=%s", m, vals(f, m), RN[r], load)); unjudged_why[RN[r]]++; continue }
      if (RML[r] != "" && load + 0 > RML[r] + 0) {
        say("NOT JUDGED", sprintf("%s  %s  why=load %s > %s, its line  limit=%s", m, vals(f, m), load, RML[r], lim)); unjudged_why["load over the line"]++; continue
      }
      if (k == "warn") {
        say(S[f, m, "median"] + 0 > lim + 0 ? "WARN" : "PASS", sprintf("%s  %s  target=%s  load=%s  (warn only: %s)", m, vals(f, m), lim, load, RN[r]))
        continue
      }
      if (!over(f, m, lim)) { say("PASS", sprintf("%s  %s  %s=%s  load=%s", m, vals(f, m), (k == "pending" ? "pending budget" : "budget"), lim, load)); continue }
      if (k == "pending") { say("WARN", sprintf("%s  %s  pending budget=%s  load=%s  (over; warn only, as Paul ruled: %s)", m, vals(f, m), lim, load, RN[r])); continue }
      if (second == "") { say("FAIL", sprintf("%s  %s  budget=%s  load=%s  (candidate: re-run before reporting)", m, vals(f, m), lim, load)); fails++; continue }
      if (!S[second, m]) { say("FAIL", sprintf("%s  %s  budget=%s  load=%s  re-run: not in its summary", m, vals(f, m), lim, load)); fails++; continue }
      # A re-run above the line cannot clear a reading taken below it.
      if (RML[r] != "" && MLOAD[second] + 0 > RML[r] + 0) {
        say("FAIL", sprintf("%s  %s  budget=%s  load=%s  re-run at load %s, over its line %s: it cannot clear run 1", m, vals(f, m), lim, load, MLOAD[second], RML[r])); fails++; continue
      }
      if (over(second, m, lim)) {
        say("FAIL", sprintf("%s  %s  re-run %s  budget=%s  load=%s/%s", m, vals(f, m), vals(second, m), lim, load, MLOAD[second])); fails++
      } else {
        say("FLAKY", sprintf("%s  over, then not: %s  re-run %s  budget=%s  load=%s/%s", m, vals(f, m), vals(second, m), lim, load, MLOAD[second]))
      }
    }
    why = ""
    for (u in unjudged_why) why = why (why == "" ? "" : "; ") unjudged_why[u] " " u
    nothing = !count["PASS"] && !count["FAIL"] && !count["FLAKY"] && !count["WARN"]
    if (nothing) print "gate: NOTHING WAS JUDGED -- this is not a pass"
    printf "gate: %d PASS, %d FAIL, %d FLAKY, %d WARN, %d NOT JUDGED%s\n", count["PASS"], count["FAIL"], count["FLAKY"], count["WARN"], count["NOT JUDGED"], (why != "" ? " (" why ")" : "")
    printf "gate: load %s, %d measure(s) skipped for load\n", load, loadskipped + 0
    exit fails ? 1 : (nothing ? 3 : 0)
  }' "$budgets" "$first"
