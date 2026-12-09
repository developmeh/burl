#!/usr/bin/env bash
# perf/complexity-selftest.sh -- checks.burl-perf-complexity-selftest:
# perf/complexity.cr's early stops, at each site, and its retry of one busy probe (plan 1509).
#
#   complexity-selftest.sh BURL_PERF_COMPLEXITY
#
# A partial exponent over the early-stop line, and a call over the time
# ceiling, each have to end the run with its reason before any 800 KB call.
# Correct code at the defaults has to run to the end: without that arm, a
# stop that fired on every run would pass the other two.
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
  out=$(env "${envs[@]}" "$bin" 1 2>&1) || rc=$?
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

# Any growth is over a line of 0, so correct code stands in for a
# regression here, and the stop must come before the 800 KB calls.
arm early-exponent-stops nonzero BURL_PERF_COMPLEXITY_EARLY_EXPONENT=0 -- \
  '^complexity\.markdown: regression: exponent [0-9.]+ over budget between 100k and 400k \(early stop over 0\.0; [0-9.]+ ms at 400 KB\)$' \
  '!complexity\.markdown\.800k'

arm over-the-ceiling-stops nonzero BURL_PERF_COMPLEXITY_CEILING_MS=0.001 -- \
  '^complexity\.markdown: regression: over the time ceiling: [0-9.]+ ms at 100 KB, ceiling 0\.001 ms$' \
  '!complexity\.markdown\.800k'

# The arm above trips on the first call, at 100 KB, so it says nothing of
# the probe's call or the 800 KB calls: each site has its own arm
# (burl-support2's S2). The 800 KB one bounds a regression that is
# superlinear only above 400 KB.
#
# Each lifts the early-exponent line out of reach (100): complexity.cr
# judges the probe's 400 KB call by its exponent before its ceiling, so a
# probe that read steep -- a loaded builder, s29's 2.1 -- stopped these
# runs as an exponent regression instead, and the arm went red on a
# path it was not about. With the line lifted the ceiling is the only
# stop left to take, whatever the timing (plan 1509, COMPLEXITY-ARM).
arm ceiling-at-400k-stops nonzero BURL_PERF_COMPLEXITY_EARLY_EXPONENT=100 BURL_PERF_COMPLEXITY_CEILING_MS=0.001 BURL_PERF_COMPLEXITY_CEILING_AT=400 -- \
  '^complexity\.markdown: regression: over the time ceiling: [0-9.]+ ms at 400 KB, ceiling 0\.001 ms$' \
  '!complexity\.markdown\.800k'

# The same stop with the probe made steep on purpose (a 20x first probe
# call, an exponent of about 3.2): a steep probe is what a loaded builder
# gives, and it must not turn the ceiling stop into the exponent one.
arm ceiling-at-400k-stops-on-a-steep-probe nonzero BURL_PERF_COMPLEXITY_EARLY_EXPONENT=100 BURL_PERF_COMPLEXITY_CEILING_MS=0.001 BURL_PERF_COMPLEXITY_CEILING_AT=400 BURL_PERF_COMPLEXITY_PROBE_STRETCH=20 -- \
  '^complexity\.markdown: regression: over the time ceiling: [0-9.]+ ms at 400 KB, ceiling 0\.001 ms$' \
  '!complexity\.markdown\.800k'

arm ceiling-at-800k-stops nonzero BURL_PERF_COMPLEXITY_EARLY_EXPONENT=100 BURL_PERF_COMPLEXITY_CEILING_MS=0.001 BURL_PERF_COMPLEXITY_CEILING_AT=800 -- \
  '^complexity\.markdown: regression: over the time ceiling: [0-9.]+ ms at 800 KB, ceiling 0\.001 ms$' \
  '!complexity\.markdown\.exponent'

# One busy moment: the first probe call is stretched 20x (an exponent of
# about 3.2), and the second is not. One probe over the line is retried,
# never believed, so the run must go on to its 800 KB calls (burl-support2's
# S1). The retry line shows the stretch fired. The ceiling is lifted so a
# slow builder cannot turn the stretched call into a ceiling stop: this arm
# is about the retry, not the ceiling.
arm one-busy-probe-is-retried 0 BURL_PERF_COMPLEXITY_PROBE_STRETCH=20 BURL_PERF_COMPLEXITY_CEILING_MS=600000 -- \
  '^complexity\.markdown: probe exponent [0-9.]+ over 2\.0 once; probing again$' \
  '^complexity\.markdown\.exponent	1	[0-9.]+$' \
  '!regression'

# Correct code runs every op to its 800 KB calls. A probe retried once on
# the way is allowed: it is what a busy builder does to correct code, and
# batch 18 went red here when paragraph's probe read 2.4 over its 2.2 line
# once and its retry passed at 1.38 (the residual burl-support2 predicted).
# What may not happen is a regression stop, which is what a retry that is
# over the line again ends in -- so `!regression` is the line that holds
# the retry to account, and `early-exponent-stops` proves it fires.
arm linear-runs-to-800k 0 BURL_PERF_COMPLEXITY_UNUSED=1 -- \
  '^complexity\.markdown\.800k	1	[0-9.]+$' \
  '^complexity\.markdown\.probe	1	[0-9.]+$' \
  '^complexity\.markdown\.exponent	1	[0-9.]+$' \
  '^complexity\.align\.exponent	1	[0-9.]+$' \
  '^complexity\.paragraph\.exponent	1	[0-9.]+$' \
  '^complexity\.fence\.exponent	1	[0-9.]+$' \
  '!^complexity\.[a-z]+\.probe	1	0\.000$' \
  '!regression'

# The same run with every op's first probe made busy (stretched 20x), so
# each op retries once on purpose: all four still reach their exponents.
# This is the busy builder of batch 18, forced rather than waited for, and
# it fails the arm above as it was (with `!probing again`). The probe
# sample is the HIGHEST try, the reading that was over the line, so the
# summary shows how close the op came: a passing try is at most 2.2, so a
# sample over 2.2 is the over-the-line reading and not the retry's
# (burl-support2's nit on 761148b0: the last try's value hid batch 18's
# 2.4 behind its 1.38).
arm linear-runs-to-800k-through-a-busy-probe 0 BURL_PERF_COMPLEXITY_PROBE_STRETCH=20 BURL_PERF_COMPLEXITY_CEILING_MS=600000 -- \
  '^complexity\.paragraph: probe exponent [0-9.]+ over 2\.2 once; probing again$' \
  '^complexity\.paragraph\.probe	1	(2\.2[0-9]*[1-9]|2\.[3-9]|[3-9]\.|[1-9][0-9]+\.)[0-9]*$' \
  '^complexity\.markdown\.exponent	1	[0-9.]+$' \
  '^complexity\.align\.exponent	1	[0-9.]+$' \
  '^complexity\.paragraph\.exponent	1	[0-9.]+$' \
  '^complexity\.fence\.exponent	1	[0-9.]+$' \
  '!regression'

echo "complexity selftest: $arms arm(s), $fails failed"
[ "$fails" = 0 ]
