#!/usr/bin/env bash
# box-mutant-spec.sh BOX_MUTANT_SH BOX_FETCH_SH: `just box-mutant` gives
# every check a verdict, and stops a build that hangs, on any route (plan
# 281, SSHNG-MUTANT).
#
# On the desk-pinned route the build runs in the desktop's own store over
# ssh-ng, which forwards no client setting (nix 2.34.8's
# SSHStore::setOptions is empty): `--keep-going`, `--timeout` and
# `--max-silent-time` never reach the daemon. So a run over two checks
# stopped at the first failure and left the second with no verdict, and a
# hung mutant ran until the stall watchdog. Measured 2026-12-07: a client
# killed under `timeout` stops its build in the desktop's store (a stamped
# sleep derivation was listed by the desk's stat at t+33 s, the client was
# killed at t+75 s, and it was gone at t+105 s and after).
#
# Nothing is built and no builder is asked. Stubs stand in for the slot
# wrapper (runs its command), `burl-route` (prints a `pin:` line when
# told) and `nix`, which answers the checks' names and derivations, keeps
# a directory of what it has "built", and builds as STUB_MODE says:
#   keep      as a local daemon: every target gets built or fails
#   first     as an ssh-ng store: stops at the first failing target
#   tick      prints a line every 0.2 s and never finishes
#   quiet     prints one line and then nothing, and never finishes
#   mute      fails naming nothing, and builds nothing
# STUB_FAILING names the checks that fail.
set -uo pipefail
mutant=$1 fetch=$2
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export HOME=$T/home
mkdir -p "$HOME"
export GIT_AUTHOR_NAME=spec GIT_AUTHOR_EMAIL=spec@example.invalid
export GIT_COMMITTER_NAME=spec GIT_COMMITTER_EMAIL=spec@example.invalid

repo=$T/repo
mkdir -p "$repo/nix/boxrun"
cp "$mutant" "$repo/nix/boxrun/box-mutant.sh"
cp "$fetch" "$repo/nix/boxrun/box-fetch.sh"
echo one >"$repo/src.txt"
git -C "$repo" init -q && git -C "$repo" add -A && git -C "$repo" commit -qm base
printf -- '--- a/src.txt\n+++ b/src.txt\n@@ -1 +1 @@\n-one\n+two\n' >"$T/mutant.patch"

cat >"$T/slot" <<STUB
#!$BASH
echo "slot \$BURL_BUILD_KIND" >>"$T/calls"
exec "\$@"
STUB
cat >"$T/route" <<STUB
#!$BASH
[ -z "\${STUB_PIN-}" ] || echo "pin: on deskbox: NIX_CONFIG+=store = \$STUB_PIN"
STUB
# Derivations are /nix/store/<32 x's>-<check>.drv; "built" is a file per
# check under $T/built (the mutated tree's builds) or always (the
# unmutated tree, so every kill is confirmed from the store).
cat >"$T/nix" <<STUB
#!$BASH
drv() { printf '/nix/store/xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx-%s.drv' "\$1"; }
case "\$1" in
  eval) echo '["chk-a","chk-b"]' ;;
  path-info)
    shift
    [ "\$1" = --derivation ] && { drv "\${2##*.}"; exit 0; }
    while [ "\${1#--}" != "\$1" ]; do shift 2; done
    case "\$1" in "$repo#"*) exit 0 ;; esac
    [ -e "$T/built/\${1##*.}" ] ;;
  log) exit 1 ;;
  build)
    echo "build \$*" >>"$T/calls"
    shift
    targets=()
    for a in "\$@"; do case "\$a" in *#*) targets+=("\${a##*.}") ;; esac; done
    case "\${STUB_MODE:-keep}" in
      tick) while :; do echo "building, still"; sleep 0.2; done ;;
      quiet) echo "building '\$(drv chk-a)'..."; exec sleep 30 ;;
      mute) echo "error: the stub fails and names nothing"; exit 1 ;;
    esac
    rc=0
    for c in "\${targets[@]}"; do
      case " \${STUB_FAILING-} " in
        *" \$c "*)
          echo "error: Cannot build '\$(drv "\$c")'."
          echo "       Reason: builder failed with exit code 1."
          echo "       Last 1 log lines:"
          echo "       > crystal spec spec/\${c}_spec.cr:3 # \$c fails"
          rc=1
          [ "\${STUB_MODE:-keep}" = first ] && exit 1 ;;
        *) mkdir -p "$T/built"; : >"$T/built/\$c" ;;
      esac
    done
    exit \$rc ;;
  *) echo "stub nix: unexpected: \$*" >&2; exit 1 ;;
esac
STUB
chmod +x "$T/slot" "$T/route" "$T/nix"
mkdir -p "$T/bin"; ln -s "$T/nix" "$T/bin/nix"
export PATH=$T/bin:$PATH BURL_BUILDSLOT=$T/slot BURL_ROUTE=$T/route

ok=0 notok=0
pass() { echo "ok: $1"; ok=$((ok + 1)); }
fail() { echo "not ok: $1"; sed 's/^/    /' "$T/out"; notok=$((notok + 1)); }
# Every run is bounded here, so a box-mutant that never stops fails its
# case instead of hanging the spec.
run() { # checks...: box-mutant over them with the patch, bounded at 40 s
  rm -rf "$T/built" "$T/calls"
  local t0=$SECONDS
  (cd "$repo" && timeout 40 bash nix/boxrun/box-mutant.sh "$@" -- --patch "$T/mutant.patch") >"$T/out" 2>&1
  rc=$? took=$((SECONDS - t0))
}
builds() { grep -c '^build ' "$T/calls" 2>/dev/null || echo 0; }
clean() { [ "$(git -C "$repo" worktree list | wc -l)" = 1 ] && [ -z "$(git -C "$repo" status --porcelain)" ]; }

# 1. The ssh-ng store stops at the first failure: chk-a fails, chk-b is
#    never built in round one. Both still get a verdict.
STUB_PIN="ssh-ng://samuraipanzer@deskbox" STUB_MODE=first STUB_FAILING=chk-a run chk-a chk-b
if [ "$rc" = 1 ] && grep -q '^KILLED   chk-a, by 1 example' "$T/out" && grep -q '^SURVIVED chk-b$' "$T/out" \
  && [ "$(builds)" = 2 ] && clean; then
  pass "a store that stops at the first failure: both checks get a verdict, in two rounds"
else
  fail "first-failure store (rc=$rc, builds=$(builds))"
fi

# 2. Both fail on that store: each is named in its own round.
STUB_PIN="ssh-ng://samuraipanzer@deskbox" STUB_MODE=first STUB_FAILING="chk-a chk-b" run chk-a chk-b
if [ "$rc" = 0 ] && grep -q '^KILLED   chk-a, by 1 example' "$T/out" && grep -q '^KILLED   chk-b, by 1 example' "$T/out" \
  && [ "$(builds)" = 2 ]; then
  pass "a store that stops at the first failure: two kills, each named"
else
  fail "first-failure store, two kills (rc=$rc, builds=$(builds))"
fi

# 3. A local daemon, where --keep-going works: the same verdicts in one
#    build, and the route line says so.
STUB_MODE=keep STUB_FAILING=chk-a run chk-a chk-b
if [ "$rc" = 1 ] && grep -q '^KILLED   chk-a, by 1 example' "$T/out" && grep -q '^SURVIVED chk-b$' "$T/out" \
  && [ "$(builds)" = 1 ] && grep -q "^box-mutant: route: not pinned" "$T/out"; then
  pass "a keep-going store: the same verdicts from one build"
else
  fail "keep-going store (rc=$rc, builds=$(builds))"
fi
STUB_PIN="ssh-ng://samuraipanzer@deskbox" STUB_MODE=keep STUB_FAILING=chk-a run chk-a chk-b
if grep -q "^box-mutant: route: pinned to ssh-ng://samuraipanzer@deskbox" "$T/out"; then
  pass "the route line names the pinned store"
else
  fail "route line, pinned"
fi

# 4. A build that keeps printing and never ends stops at BOX_MUTANT_TIMEOUT,
#    here, on any route, and is no verdict.
BOX_MUTANT_TIMEOUT=3 BOX_MUTANT_SILENT=30 STUB_PIN="ssh-ng://samuraipanzer@deskbox" STUB_MODE=tick run chk-a
if [ "$rc" = 2 ] && [ "$took" -lt 20 ] && grep -q 'did not run to a verdict: timed out after 3 s' "$T/out" \
  && ! grep -q '^KILLED' "$T/out" && clean; then
  pass "a build that never ends stops at BOX_MUTANT_TIMEOUT ($took s) and is not a kill"
else
  fail "timeout (rc=$rc, took $took s)"
fi

# 5. A build that goes silent stops at BOX_MUTANT_SILENT.
BOX_MUTANT_TIMEOUT=60 BOX_MUTANT_SILENT=2 STUB_PIN="ssh-ng://samuraipanzer@deskbox" STUB_MODE=quiet run chk-a
if [ "$rc" = 2 ] && [ "$took" -lt 20 ] && grep -q 'did not run to a verdict: silent for 2 s' "$T/out" \
  && ! grep -q '^KILLED' "$T/out" && clean; then
  pass "a build that goes silent stops at BOX_MUTANT_SILENT ($took s) and is not a kill"
else
  fail "silence (rc=$rc, took $took s)"
fi

# 6. A round that gives no check a verdict ends the run, naming the checks
#    still without one, instead of building them again for ever.
STUB_PIN="ssh-ng://samuraipanzer@deskbox" STUB_MODE=mute run chk-a chk-b
if [ "$rc" = 2 ] && grep -q 'round 1 gave no new verdict; still none for: chk-a chk-b' "$T/out" && [ "$(builds)" = 1 ] && clean; then
  pass "a round that names nothing new stops the run, naming the checks with no verdict"
else
  fail "no progress (rc=$rc, builds=$(builds))"
fi

echo "$ok ok, $notok not ok"
[ "$notok" = 0 ]
