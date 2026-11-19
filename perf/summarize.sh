#!/usr/bin/env bash
# perf/summarize.sh -- one line per measure from the harness's samples.
#
#   summarize.sh SAMPLES.tsv...
#
# Reads `<measure>\t<run>\t<value>` lines (perf/mcp-latency.pl, perf/ui.sh)
# and prints, per measure in first-seen order:
#
#   <measure>  n=<n>  median=<v>  p10=<v>  p90=<v>  min=<v>  max=<v>
#
# Percentiles are nearest-rank, rank ceil(p*n) on the sorted samples: with
# n=10, p10 is rank 1, THE MINIMUM, and p90 is rank 9, the largest-but-one.
# The two ends are not symmetric, and with few samples a percentile is a
# sample, not an interpolation (burl-support measured this, 2026-11-18). Values are ms, except
# a measure ending .cached_kib, which is KiB (the cache controls).
#
# An IMPOSSIBLE value fails the summary too, recorded-only measures
# included: a negative sample, or one over 600,000 (ten minutes, past the
# longest wait in the harness, 180 s), .cached_kib excepted. startup.cold
# once read -1,795,072,162,736 ms, minus the epoch, and passed because cold
# start is recorded and not judged (plan 1509, 2026-11-19).
set -euo pipefail
[ "$#" -gt 0 ] || { echo "usage: summarize.sh SAMPLES.tsv..." >&2; exit 2; }
awk -F'\t' '
  NF != 3 || $3 !~ /^-?[0-9]+([.][0-9]+)?$/ { bad++; print "summarize: not a sample: " $0 > "/dev/stderr"; next }
  $3 + 0 < 0 || ($1 !~ /[.]cached_kib$/ && $3 + 0 > 600000) { bad++; print "summarize: impossible value: " $0 > "/dev/stderr"; next }
  {
    if (!($1 in n)) order[++k] = $1
    v[$1, ++n[$1]] = $3 + 0
  }
  function rank(m, p,   r) { r = int(p * n[m] + 0.999999); if (r < 1) r = 1; if (r > n[m]) r = n[m]; return s[r] }
  END {
    # A dropped sample would shorten a list without a word, so any line
    # that is not a sample fails the summary.
    if (bad) exit 1
    for (i = 1; i <= k; i++) {
      m = order[i]
      for (j = 1; j <= n[m]; j++) s[j] = v[m, j]
      # insertion sort: n is tens, not thousands
      for (a = 2; a <= n[m]; a++) { x = s[a]; b = a - 1; while (b >= 1 && s[b] > x) { s[b + 1] = s[b]; b-- } s[b + 1] = x }
      med = (n[m] % 2) ? s[(n[m] + 1) / 2] : (s[n[m] / 2] + s[n[m] / 2 + 1]) / 2
      printf "%-26s n=%-4d median=%-9.1f p10=%-9.1f p90=%-9.1f min=%-9.1f max=%.1f\n", m, n[m], med, rank(m, 0.1), rank(m, 0.9), s[1], s[n[m]]
    }
  }' "$@"
