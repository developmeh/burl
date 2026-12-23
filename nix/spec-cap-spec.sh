#!/usr/bin/env bash
# spec-cap-spec.sh SPEC_SHARDS_SH BIN: checks.burl-spec-cap. BIN is a
# four-example suite with the cap's hook compiled in, run as three shards
# with a small cap: the first and last examples pass, the second grows
# without end and the third never ends. Each of those two is stopped with
# the words, and the shard beside them finishes and reports.
set -uo pipefail
shards=$1 bin=$2
failed=0
ok() { echo "ok: $1"; }
bad() { echo "FAIL: $1"; failed=1; }
log=$(mktemp)
start=$SECONDS
bash "$shards" 3 "$bin" --no-color >"$log" 2>&1
rc=$?
took=$((SECONDS - start))
cat "$log"
has() { grep -qE -- "$1" "$log"; }
[ "$rc" = 1 ] && ok "the run fails" || bad "the run exited $rc, not 1"
has '^shard 0: exit 0, [0-9]+ s: 2 examples, 0 failures' &&
  ok "the shard beside them finishes and reports" || bad "shard 0 did not report its two examples"
has '^shard 1: spec-cap: stopped by the cap: memory [0-9]+ MB, limit 300 MB; running: .*cap_spec.cr:[0-9]+ # cap grows without end$' &&
  ok "the example that grows is stopped by the cap, and named" || bad "no memory stop for the example that grows"
has '^shard 2: spec-cap: stopped by the cap: no example finished in [0-9]+ s, limit 10 s; running: .*cap_spec.cr:[0-9]+ # cap never ends$' &&
  ok "the example that never ends is stopped by the cap, and named" || bad "no time stop for the example that never ends"
[ "$took" -lt 120 ] && ok "all of it in $took s" || bad "it took $took s"
[ "$failed" = 0 ] && echo "spec-cap-spec: every case holds"
exit "$failed"