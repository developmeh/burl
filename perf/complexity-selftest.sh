#!/usr/bin/env bash
# perf/complexity-selftest.sh -- checks.burl-perf-complexity-selftest:
# perf/complexity.cr's early stops, at each site, its retry of one busy probe and
# what it records (plan 1509), on call times the arms give it (plan 281).
#
#   complexity-selftest.sh BURL_PERF_COMPLEXITY
#
# A partial exponent over the early-stop line, and a call over the time
# ceiling, each have to end the run with its reason before any 800 KB call.
# Times shaped like linear code, at the default lines, have to run to the
# end: without that arm, a stop that fired on every run would pass the rest.
set -uo pipefail
bin=${1:?usage: complexity-selftest.sh BURL_PERF_COMPLEXITY}
fails=0 arms=0

# arm NAME WANT_RC ENV... -- PATTERN... : one run (N=1) with ENV set;
# wants exit WANT_RC (0, or "nonzero") and every PATTERN (an ERE) in its
# output, or, for a PATTERN starting with !, none.
arm() {
  local name=$1 want=$2; shift 2
  local envs=()
  while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do envs+=("$1"); shift; done
  shift
  arms=$((arms + 1))
  local out rc=0 bad=""
  out=$(env BURL_PERF_COMPLEXITY_TIMES_MS=10,40,80 "${envs[@]}" "$bin" 1 2>&1) || rc=$?
  case $want in
    0) [ "$rc" = 0 ] || bad="exit $rc, wanted 0" ;;
    nonzero) [ "$rc" != 0 ] || bad="exit 0, wanted a failure" ;;
  esac
  for p in "$@"; do
    if [ "${p:0:1}" = "!" ]; then
      grep -Eq -- "${p:1}" <<<"$out" && bad="${bad:+$bad; }a line matching /${p:1}/"
    else
      grep -Eq -- "$p" <<<"$out" || bad="${bad:+$bad; }no line matching /$p/"
    fi
  done
  if [ -n "$bad" ]; then fails=$((fails + 1)); echo "FAIL arm $name: $bad"; sed 's/^/    | /' <<<"$out"; else echo "ok   arm $name"; fi
}

# Each arm gives the call times itself (BURL_PERF_COMPLEXITY_TIMES_MS, for
# 100, 400 and 800 KB), so the builder's speed and load decide nothing: by
# default 10, 40 and 80 ms, which is linear. Only the last arm reads the
# clock, with every stop lifted. Correct code held to the real lines is the
# perf gate's part (perf/run.sh), which measures on a quiet builder.

# Any growth is over a line of 0: the override replaces every op's line.
arm early-exponent-stops nonzero BURL_PERF_COMPLEXITY_EARLY_EXPONENT=0 -- \
  '^complexity\.markdown: regression: exponent 1\.0 over budget between 100k and 400k \(early stop over 0\.0; 40\.0 ms at 400 KB\)$' \
  '!complexity\.markdown\.800k'

# The default lines: a probe over one is tried again, and believed when the
# second agrees.
arm quadratic-is-stopped-at-the-second-probe nonzero BURL_PERF_COMPLEXITY_TIMES_MS=10,200,800 -- \
  '^complexity\.markdown: probe exponent 2\.16 over 2\.0 once; probing again$' \
  '^complexity\.markdown: regression: exponent 2\.16 over budget between 100k and 400k \(early stop over 2\.0; 200\.0 ms at 400 KB\)$' \
  '!complexity\.markdown\.800k'

# A probe that is over the ceiling too is believed at once, and is named as
# the exponent's stop, not the ceiling's.
arm slow-and-steep-is-believed-at-once nonzero BURL_PERF_COMPLEXITY_TIMES_MS=100,6000,9000 -- \
  '^complexity\.markdown: regression: exponent 2\.95 over budget between 100k and 400k \(early stop over 2\.0; 6000\.0 ms at 400 KB\)$' \
  '!probing again' \
  '!time ceiling'

arm over-the-ceiling-stops nonzero BURL_PERF_COMPLEXITY_CEILING_MS=0.001 -- \
  '^complexity\.markdown: regression: over the time ceiling: 10\.0 ms at 100 KB, ceiling 0\.001 ms$' \
  '!complexity\.markdown\.800k'

# The arm above trips on the first call, at 100 KB, so it says nothing of
# the probe's call or the 800 KB calls: each site has its own arm
# (burl-support2's S2). The 800 KB one bounds a regression that is
# superlinear only above 400 KB.
arm ceiling-at-400k-stops nonzero BURL_PERF_COMPLEXITY_CEILING_MS=0.001 BURL_PERF_COMPLEXITY_CEILING_AT=400 -- \
  '^complexity\.markdown: regression: over the time ceiling: 40\.0 ms at 400 KB, ceiling 0\.001 ms$' \
  '!complexity\.markdown\.800k'

arm ceiling-at-800k-stops nonzero BURL_PERF_COMPLEXITY_CEILING_MS=0.001 BURL_PERF_COMPLEXITY_CEILING_AT=800 -- \
  '^complexity\.markdown: regression: over the time ceiling: 80\.0 ms at 800 KB, ceiling 0\.001 ms$' \
  '!complexity\.markdown\.exponent'

arm linear-runs-to-800k 0 -- \
  '^complexity\.markdown\.100k[[:space:]]+1[[:space:]]+10\.000$' \
  '^complexity\.markdown\.800k[[:space:]]+1[[:space:]]+80\.000$' \
  '^complexity\.markdown\.probe[[:space:]]+1[[:space:]]+1\.000$' \
  '^complexity\.markdown\.exponent[[:space:]]+1[[:space:]]+1\.000$' \
  '^complexity\.align\.exponent[[:space:]]+1[[:space:]]+1\.000$' \
  '^complexity\.paragraph\.exponent[[:space:]]+1[[:space:]]+1\.000$' \
  '^complexity\.fence\.exponent[[:space:]]+1[[:space:]]+1\.000$' \
  '!probing again' \
  '!regression'

# One busy moment: every op's first probe call is stretched 20x and the
# second is not, so each is tried again and goes on to its 800 KB calls
# (burl-support2's S1). The probe sample is the HIGHEST try, the reading that
# was over the line, not the passing try's 1.000: the summary shows how close
# an op came (burl-support2's nit on 761148b0).
arm linear-runs-to-800k-through-a-busy-probe 0 BURL_PERF_COMPLEXITY_PROBE_STRETCH=20 -- \
  '^complexity\.markdown: probe exponent 3\.16 over 2\.0 once; probing again$' \
  '^complexity\.paragraph: probe exponent 3\.16 over 2\.2 once; probing again$' \
  '^complexity\.markdown\.probe[[:space:]]+1[[:space:]]+3\.161$' \
  '^complexity\.paragraph\.probe[[:space:]]+1[[:space:]]+3\.161$' \
  '^complexity\.markdown\.exponent[[:space:]]+1[[:space:]]+1\.000$' \
  '^complexity\.align\.exponent[[:space:]]+1[[:space:]]+1\.000$' \
  '^complexity\.paragraph\.exponent[[:space:]]+1[[:space:]]+1\.000$' \
  '^complexity\.fence\.exponent[[:space:]]+1[[:space:]]+1\.000$' \
  '!regression'

# The clock itself: no table, and every stop out of reach, so nothing the
# builder's load does can end the run. Each op has to report times that are
# not zero.
arm the-clock-is-read 0 BURL_PERF_COMPLEXITY_TIMES_MS= BURL_PERF_COMPLEXITY_EARLY_EXPONENT=1000 BURL_PERF_COMPLEXITY_CEILING_MS=1000000000 -- \
  '^complexity\.markdown\.800k[[:space:]]' \
  '^complexity\.align\.800k[[:space:]]' \
  '^complexity\.paragraph\.800k[[:space:]]' \
  '^complexity\.fence\.800k[[:space:]]' \
  '!^complexity\.[a-z]+\.(100k|800k)[[:space:]]+1[[:space:]]+0\.000$' \
  '!regression'

echo "complexity selftest: $arms arm(s), $fails failed"
[ "$fails" = 0 ]
