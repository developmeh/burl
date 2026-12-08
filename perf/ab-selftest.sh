#!/usr/bin/env bash
# perf/ab-selftest.sh AB_SH AB_NIX BOX_FETCH_SH -- checks.burl-perf-ab-selftest:
# perf/ab.sh against a stub build slot and a stub nix (plan 281,
# PERF-QUIET-A). Nothing is built. The stub nix answers each `nix build
# --expr` with a made-up output holding a summary.txt whose load and
# read.large it takes from a counter, and records the expression, so the
# cases can read the order, the revisions, the stamps and the parts.
set -uo pipefail
ab=$1 abnix=$2 fetch=$3
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export HOME=$T/home
mkdir -p "$HOME"
export GIT_AUTHOR_NAME=spec GIT_AUTHOR_EMAIL=spec@example.invalid
export GIT_COMMITTER_NAME=spec GIT_COMMITTER_EMAIL=spec@example.invalid

repo=$T/repo
mkdir -p "$repo/perf" "$repo/nix/boxrun"
cp "$ab" "$repo/perf/ab.sh"
cp "$abnix" "$repo/perf/ab.nix"
cp "$fetch" "$repo/nix/boxrun/box-fetch.sh"
git -C "$repo" init -q && git -C "$repo" add -A && git -C "$repo" commit -qm A
echo b >"$repo/b.txt" && git -C "$repo" add -A && git -C "$repo" commit -qm B
A=$(git -C "$repo" rev-parse HEAD~1) B=$(git -C "$repo" rev-parse HEAD)

# The slot: records the kind, refuses once if told (a file), then runs.
cat >"$T/slot" <<STUB
#!$BASH
echo "slot \$BURL_BUILD_KIND" >>"$T/calls"
if [ -e "$T/refuse-once" ]; then rm "$T/refuse-once"; echo "burl-buildslot: all 1 of the desktop's lock(s) are busy"; exit 2; fi
exec "\$@"
STUB
# The nix: a build records its expression and makes an output; a build
# whose expression names the rev in $T/fail-rev fails.
cat >"$T/nix" <<STUB
#!$BASH
[ "\$1" = build ] || { echo "stub nix: unexpected \$*" >&2; exit 1; }
for a in "\$@"; do case \$a in import*) e=\$a ;; esac; done
echo "expr \$e" >>"$T/calls"
if [ -s "$T/fail-rev" ] && grep -qF "\$(cat "$T/fail-rev")" <<<"\$e"; then echo "error: builder failed"; exit 1; fi
n=\$(grep -c '^expr ' "$T/calls")
o="$T/store/run\$n"
mkdir -p "\$o"
{ echo "# machine: localhost, 32 cpus, Fake CPU, 1 GiB, load \$((n * 10)).5 1.00 1.00"
  echo "read.large                 n=5    median=\$((50 + n)).0      p10=\$((40 + n)).0      p90=1 min=1 max=1"
  echo "tools_list                 n=5    median=30.0      p10=29.0      p90=1 min=1 max=1"; } >"\$o/summary.txt"
echo "\$o"
STUB
chmod +x "$T/slot" "$T/nix"
mkdir -p "$T/bin"; ln -s "$T/nix" "$T/bin/nix"
export PATH=$T/bin:$PATH BURL_BUILDSLOT=$T/slot AB_RETRY_SLEEP=0

ok=0 notok=0
pass() { echo "ok: $1"; ok=$((ok + 1)); }
fail() { echo "not ok: $1"; sed 's/^/    /' "$T/out"; notok=$((notok + 1)); }
run() { rm -f "$T/calls"; (cd "$repo" && bash perf/ab.sh "$@") >"$T/out" 2>&1; rc=$?; }
exprs() { grep '^expr ' "$T/calls" 2>/dev/null; }

# 1. Two rounds, MCP only: A B A B, each with its own stamp, the parts
#    passed, every build a boxbuild, and a row per run with its load.
run --parts mcp --measures "read.large tools_list" "$A" "$B" 2
revs=$(exprs | sed -E 's/.*rev=([0-9a-f]{9}).*/\1/' | tr '\n' ' ')
want="${A:0:9} ${B:0:9} ${A:0:9} ${B:0:9} "
if [ "$rc" = 0 ] && [ "$revs" = "$want" ] && [ "$(exprs | grep -oE 'stamp = "[^"]*"' | sort -u | wc -l)" = 4 ] &&
  [ "$(exprs | grep -c 'parts = "mcp"')" = 4 ] && [ "$(grep -c '^slot boxbuild$' "$T/calls")" = 4 ] &&
  grep -qE "^A1 +${A:0:9} +10\.5 +51\.0/41\.0 +30\.0/29\.0" "$T/out" &&
  grep -qE "^B4 +${B:0:9} +40\.5 +54\.0/44\.0 " "$T/out"; then
  pass "two rounds alternate A and B, one stamp each, the parts passed, and each row has its load and median/p10"
else
  fail "two rounds (rc=$rc, revs '$revs')"
fi

# 2. Every part by default: parts is empty, so PERF_PARTS is run.sh's default.
run "$A" "$B" 1
if [ "$rc" = 0 ] && [ "$(exprs | grep -c 'parts = ""')" = 2 ]; then
  pass "with no --parts, every part runs"
else
  fail "default parts (rc=$rc)"
fi

# 3. A refusal from the slot is retried, not counted as a failure.
: >"$T/refuse-once"
run --parts mcp "$A" "$B" 1
if [ "$rc" = 0 ] && grep -q 'the slot refused; again in 0 s' "$T/out" && [ "$(exprs | wc -l)" = 2 ]; then
  pass "a slot refusal is retried"
else
  fail "refusal (rc=$rc)"
fi

# 4. A failed build ends the A/B, naming the run.
echo "${B:0:12}" >"$T/fail-rev"
run --parts mcp "$A" "$B" 1
if [ "$rc" = 1 ] && grep -q "^ab: B2 (${B:0:9}) failed (exit 1):" "$T/out"; then
  pass "a failed build ends it, named"
else
  fail "failed build (rc=$rc)"
fi
: >"$T/fail-rev"

# 5. Bad arguments are refused before anything is built.
for args in "nosuchrev $B" "$A $B 0" "--parts frames,mcp $A $B" "$A"; do
  # shellcheck disable=SC2086
  run $args
  if [ "$rc" = 2 ] && [ -z "$(exprs)" ]; then
    pass "refused before building: $args"
  else
    fail "bad arguments: $args (rc=$rc)"
  fi
done

echo "$ok ok, $notok not ok"
[ "$notok" = 0 ]
