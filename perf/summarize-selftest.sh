#!/usr/bin/env bash
# perf/summarize-selftest.sh -- checks.burl-perf-summarize-selftest:
# perf/summarize.sh on hand-made samples (plan 1509).
#
#   summarize-selftest.sh [SUMMARIZE]   (default: summarize.sh beside this)
set -uo pipefail
summarize=${1:-$(dirname "$0")/summarize.sh}
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
fails=0 arms=0

# arm NAME WANT_RC PATTERN... -- summarize $t/s.tsv; wants exit WANT_RC
# and every PATTERN (an ERE) on some line of its output.
arm() {
  local name=$1 want=$2; shift 2
  arms=$((arms + 1))
  local out rc=0 bad=""
  out=$(bash "$summarize" "$t/s.tsv" 2>&1) || rc=$?
  [ "$rc" = "$want" ] || bad="exit $rc, wanted $want"
  for p in "$@"; do grep -Eq -- "$p" <<<"$out" || bad="${bad:+$bad; }no line matching /$p/"; done
  if [ -n "$bad" ]; then fails=$((fails + 1)); echo "FAIL arm $name: $bad"; sed 's/^/    | /' <<<"$out"; else echo "ok   arm $name"; fi
}
samples() { printf '%s\n' "$@" | tr ' ' '\t' >"$t/s.tsv"; }

samples "start.warm 1 600" "start.warm 2 620" "start.warm 3 610"
arm ordinary 0 '^start\.warm +n=3 +median=610\.0 '

# Minus the epoch: what startup.cold read when first_frame failed inside
# $( ) (2026-11-19). Impossible, so the summary fails, though the gate
# would only have recorded it.
samples "startup.cold 1 15000" "startup.cold 2 -1795072162736"
arm negative-fails 1 'impossible value: startup\.cold.2.-1795072162736'

samples "startup.cold 1 15000" "startup.cold 2 600001"
arm over-ten-minutes-fails 1 'impossible value: startup\.cold.2.600001'

samples "startup.cold 1 600000"
arm ten-minutes-exactly-passes 0 '^startup\.cold +n=1 +median=600000\.0'

# KiB, not ms: a large notebook's cache control can pass 600,000.
samples "startup.cold.cached_kib 1 900000"
arm cached-kib-exempt 0 '^startup\.cold\.cached_kib +n=1 +median=900000\.0'

samples "start.warm 1 600" "start.warm 2"
arm not-a-sample-fails 1 'not a sample'

echo "summarize selftest: $arms arm(s), $fails failed"
[ "$fails" = 0 ]
