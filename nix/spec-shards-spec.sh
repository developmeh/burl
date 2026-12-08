#!/usr/bin/env bash
# spec-shards-spec.sh SPEC_SHARDS_SH: checks.burl-spec-shards. Runs the
# shard runner over a stub spec binary that honors SPEC_SPLIT and
# --dry-run like Crystal's, and requires that it passes only a whole,
# green suite, names every failing example in its last block, runs its
# shards at once, and gives each its own HOME and TMPDIR.
set -uo pipefail
shards="$1"
T="$(mktemp -d)"
trap 'rm -rf "$T" "$T".*' EXIT
failed=0
ok() { echo "ok: $1"; }
bad() { echo "FAIL: $1"; failed=1; }

# A ten-example suite. Example k belongs to shard i when k % N == i, as
# Crystal's SplitFilter assigns them. STUB_FAIL=k fails example k;
# STUB_DROP=i makes shard i skip one of its examples; STUB_CRASH=i makes
# shard i die before its summary; STUB_SLEEP=s makes every shard sleep.
stub="$T/spec-binary"
# The stub's interpreter is this shell's: the nix sandbox has no
# /usr/bin/env.
printf '#!%s\n' "$BASH" >"$stub"
cat >>"$stub" <<'EOF'
dry=0
for a in "$@"; do [ "$a" = --dry-run ] && dry=1; done
r=0 m=1
# Crystal dies on a SPEC_SPLIT that is set and empty; so does the stub.
if [ "${SPEC_SPLIT+set}" = set ] && [ -z "$SPEC_SPLIT" ]; then echo "Unhandled exception: Invalid Int32: \"\" (ArgumentError)"; exit 1; fi
if [ -n "${SPEC_SPLIT:-}" ]; then r=${SPEC_SPLIT%%%*} m=${SPEC_SPLIT##*%}; fi
echo "$HOME $TMPDIR" >"$OUT/env.$r"
[ "$dry" = 1 ] || sleep "${STUB_SLEEP:-0}"
[ "$dry" = 1 ] || [ "${STUB_CRASH:-x}" != "$r" ] || { echo "Segmentation fault"; exit 139; }
ran=0 fails=0 dropped=0 lines=""
for k in $(seq 0 9); do
  [ $((k % m)) = "$r" ] || continue
  if [ "$dry" = 0 ] && [ "${STUB_DROP:-x}" = "$r" ] && [ "$dropped" = 0 ]; then dropped=1; continue; fi
  ran=$((ran + 1))
  if [ "$dry" = 0 ] && [ "${STUB_FAIL:-x}" = "$k" ]; then
    fails=$((fails + 1))
    lines="${lines}crystal spec spec/stub_spec.cr:$((k + 1)) # example $k fails
"
  fi
done
echo "$ran examples, $fails failures, 0 errors, 0 pending"
if [ "$fails" -gt 0 ]; then echo; echo "Failed examples:"; echo; printf '%s' "$lines"; exit 1; fi
exit 0
EOF
chmod +x "$stub"

run() { # N, env assignments...: runs the runner; rc in $T/rc, output in $T/out
  local n=$1
  shift
  rm -f "$T"/env.*
  env OUT="$T" TMPDIR="$T" "$@" bash "$shards" "$n" "$stub" >"$T/out" 2>&1
  echo $? >"$T/rc"
}
rc() { cat "$T/rc"; }
has() { grep -qF -- "$1" "$T/out"; }

run 4
if [ "$(rc)" = 0 ] && has "spec-shards: every shard passed, 10 of 10 examples"; then ok "a green suite passes, all 10 examples counted"; else bad "a green suite: rc $(rc)"; cat "$T/out"; fi

run 4 STUB_FAIL=6
last=$(tail -3 "$T/out")
if [ "$(rc)" = 1 ] && grep -qF "crystal spec spec/stub_spec.cr:7 # example 6 fails" <<<"$last" && has "spec-shards: FAILED"; then
  ok "a failing example fails the run, and its line is in the last block"
else bad "a failing example: rc $(rc), last lines: $last"; fi

run 4 STUB_DROP=2
if [ "$(rc)" = 1 ] && has "the shards ran 9 examples and the suite has 10"; then ok "a shard that drops an example fails the run, by count"; else bad "a dropped example: rc $(rc)"; cat "$T/out"; fi

run 4 STUB_CRASH=1
if [ "$(rc)" = 1 ] && has "shard 1: exit 139" && has "no summary"; then ok "a shard that dies before its summary fails the run"; else bad "a crashed shard: rc $(rc)"; cat "$T/out"; fi

run 4
homes=$(cut -d' ' -f1 "$T"/env.[0-3] | sort -u | wc -l)
tmps=$(cut -d' ' -f2 "$T"/env.[0-3] | sort -u | wc -l)
# Beside the caller's TMPDIR and at most 3 characters longer: the suite
# binds sockets under it, and a socket path is capped at 107 bytes.
short=$(cut -d' ' -f2 "$T"/env.[0-3] | awk -v t="$T" 'index($0, t ".") == 1 && length($0) <= length(t) + 3' | wc -l)
if [ "$homes" = 4 ] && [ "$tmps" = 4 ] && [ "$short" = 4 ]; then ok "each shard has its own HOME and TMPDIR, beside the caller's TMPDIR and as short"; else bad "isolation: $homes homes, $tmps tmpdirs, $short beside TMPDIR and short: $(cut -d' ' -f2 "$T"/env.[0-3] | paste -sd' ')"; fi

start=$(date +%s)
run 4 STUB_SLEEP=3
took=$(($(date +%s) - start))
if [ "$(rc)" = 0 ] && [ "$took" -lt 9 ]; then ok "the shards run at once ($took s for four 3-s shards)"; else bad "the shards ran one after another: $took s, rc $(rc)"; fi

run 1
if [ "$(rc)" = 0 ] && has "every shard passed, 10 of 10"; then ok "one shard is the whole suite"; else bad "one shard: rc $(rc)"; fi

run 0
if [ "$(rc)" = 2 ]; then ok "zero shards is refused"; else bad "zero shards: rc $(rc)"; fi

if [ "$failed" = 0 ]; then echo "spec-shards-spec: every case holds"; fi
exit "$failed"
