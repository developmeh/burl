#!/usr/bin/env bash
# perf/hoststat.sh -- how busy the host was between two reads of
# /proc/stat (plan 1509, the open finding on 16-cpu stalls).
#
#   hoststat.sh BEFORE AFTER     (two copies of /proc/stat)
#
# Prints `<busy> <iowait> <steal>`: the percentage of all cpus' time
# between the two reads spent working, idle waiting on I/O, and taken by
# the hypervisor, from the aggregate `cpu ` line. The 1-minute load
# average lags the moment a run is in, and two 16-cpu stall failures
# (load 16.0 and 31.8) sat beside passes at 20.1, 30.7 and 67.4, so the
# frames part samples the host itself during its idle, scroll and tree
# windows.
#
# The columns are user nice system idle iowait irq softirq steal (guest
# time is already inside user, so it is not added again). busy is user,
# nice, system, irq and softirq: not idle, not iowait, and not steal,
# which on an EC2 guest is exactly "a frame waited for a core the
# hypervisor took", one of the stall finding's candidates, so it is kept
# apart from neighbour builds (burl-support2). busy includes burl's own
# rendering on llvmpipe and Xvfb, which is roughly constant.
#
# Each column's change is clamped at 0: proc(5) says iowait "can
# decrease in certain conditions", and a negative sample would fail the
# whole summary (summarize.sh's impossible-value rule). Exits 2, printing
# why, when either file has no `cpu ` line or no time passed.
set -uo pipefail
[ "$#" -eq 2 ] || { echo "usage: hoststat.sh BEFORE AFTER" >&2; exit 2; }
awk '
  FNR == 1 { f++ }
  $1 == "cpu" { for (i = 2; i <= 9; i++) v[f, i] = $i; seen[f] = 1 }
  END {
    if (!seen[1] || !seen[2]) { print "hoststat: no cpu line in " (seen[1] ? "AFTER" : "BEFORE") > "/dev/stderr"; exit 2 }
    dt = 0
    for (i = 2; i <= 9; i++) { d[i] = v[2, i] - v[1, i]; if (d[i] < 0) d[i] = 0; dt += d[i] }
    if (dt <= 0) { print "hoststat: no time passed between the two reads" > "/dev/stderr"; exit 2 }
    busy = d[2] + d[3] + d[4] + d[7] + d[8]
    printf "%.1f %.1f %.1f\n", 100 * busy / dt, 100 * d[6] / dt, 100 * d[9] / dt
  }' "$1" "$2"
