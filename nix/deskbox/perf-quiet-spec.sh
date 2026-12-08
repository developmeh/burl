#!/usr/bin/env bash
# perf-quiet-spec.sh JUSTFILE CHECK_COUNTS UNJUDGED: plan 281,
# PERF-QUIET-B' -- `just check` builds the perf checks first, with the
# builder to themselves (`burl-route quiet`), prints the gate's verdict
# with the window's start load, and a FAIL there stays red whatever the
# unquiet build after it does. Run by checks.burl-perf-quiet.
#
# Against the real recipe, in a throwaway git repo holding this justfile,
# check-counts.sh, perf/unjudged.sh and a components table with the two
# perf checks and one other, with a stub `nix` and a stub `burl-route` on
# record: no nix runs and no lock is taken. The stub nix answers the
# evals, the builds and the store reads the recipe makes; STUB_QUIET_FAIL
# fails the perf gate in the window, STUB_FLAKE_FAIL fails the flake check.
set -uo pipefail
justfile="$1" counts="$2" unjudged="$3"

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
export HOME="$T/home" TMPDIR="$T/tmp"
mkdir -p "$HOME" "$TMPDIR" "$T/bin" "$T/store/perf-out" "$T/store/gate-out"
export GIT_AUTHOR_NAME=spec GIT_AUTHOR_EMAIL=spec@example.invalid
export GIT_COMMITTER_NAME=spec GIT_COMMITTER_EMAIL=spec@example.invalid
export STUB_RECORD="$T/record" STUB_STOREDIR="$T/store"
printf '# burl perf\n# machine: localhost, 32 cpus, Fake CPU, 46.9 GiB, load 2.47 3.00 4.00\nread.large n=5 median=50.0 p10=49.0\n' >"$T/store/perf-out/summary.txt"
echo judged >"$T/store/gate-out/verdict"

fail() { echo "FAIL: $*"; echo "--- last output ---"; cat "$T/out" 2>/dev/null; exit 1; }
ok() { echo "ok: $*"; }

# The stub's interpreter by path: the nix sandbox has no /usr/bin/env.
printf '#!%s\n' "$(command -v bash)" >"$T/bin/nix"
cat >>"$T/bin/nix" <<'STUB'
d() { printf '/nix/store/xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx-%s.drv' "$1"; }
case "$1" in
  --version) echo "nix (stub) 0" ;;
  eval)
    case "$*" in
      *builtins.currentSystem*) printf 'x86_64-linux' ;;
      *--apply*drvPath*) printf 'burl-a-spec\t%s\nburl-perf\t%s\nburl-perf-gate\t%s' "$(d burl-a-spec)" "$(d burl-perf)" "$(d burl-perf-gate)" ;;
      *--apply*) printf 'burl-a-spec\nburl-perf\nburl-perf-gate' ;;
      *burl-perf.outPath*) printf '%s/perf-out' "$STUB_STOREDIR" ;;
      *burl-perf-gate.outPath*) printf '%s/gate-out' "$STUB_STOREDIR" ;;
      *.drvPath*) n="${*%.drvPath}"; d "${n##*.}" ;;
      *) echo "stub nix: unexpected eval: $*" >&2; exit 1 ;;
    esac ;;
  path-info) [ -e "${*: -1}" ] ;;
  store) [ "$2" = cat ] && cat "${*: -1}" ;;
  build)
    case "$*" in *--dry-run*) exit 0 ;; esac
    case "$*" in
      *'.#burl-perf '*'.#burl-perf-synth'*) echo "inputs" >>"$STUB_RECORD" ;;
      *burl-perf-gate*)
        echo "quiet-build $*" >>"$STUB_RECORD"
        # STUB_PERF_CACHED: both perf checks are in the store, so nothing runs.
        [ -n "${STUB_PERF_CACHED:-}" ] || echo "building '$(d burl-perf-gate-run)'..."
        if [ -n "${STUB_QUIET_FAIL:-}" ]; then
          echo "burl-perf-gate> FAIL        read.large  median=70.0  p10=68.0  n=5  budget=60  load=2.47"
          echo "error: Cannot build '$(d burl-perf-gate)'."
          exit 1
        fi
        echo "burl-perf-gate> gate: 30 PASS, 0 FAIL, 0 FLAKY, 1 WARN, 0 NOT JUDGED" ;;
      *) echo "build $*" >>"$STUB_RECORD" ;;
    esac ;;
  flake)
    echo "flake" >>"$STUB_RECORD"
    if [ -n "${STUB_FLAKE_FAIL:-}" ]; then
      echo "error: failed to build attribute 'checks.x86_64-linux.burl-a-spec', build of '$(d burl-a-spec)^*' failed: Cannot build '$(d burl-a-spec)'."
      exit 1
    fi ;;
  log) echo "3 examples, 0 failures, 0 errors, 0 pending" ;;
  *) echo "stub nix: unexpected: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$T/bin/nix"
# burl-route quiet, recorded, saying what the real one says when it has
# the builder at once, then running the command.
printf '#!%s\n' "$(command -v bash)" >"$T/route"
cat >>"$T/route" <<'STUB'
[ "$1" = quiet ] || { echo "stub burl-route: unexpected $*" >&2; exit 1; }
if [ "$2" = -- ]; then echo "probe" >>"$STUB_RECORD"; shift 2; exec "$@"; fi
echo "quiet $2 $3" >>"$STUB_RECORD"
shift 4
echo "burl-route quiet: waiting up to 1800 s for the desktop's other runs to end:"
echo "  deskcheck2: check 42 in /lane at T: nix build x"
echo "burl-route quiet: the desktop to itself after 0 s (its 3 other lock(s) taken)"
exec "$@"
STUB
chmod +x "$T/route"
export PATH="$T/bin:$PATH" BURL_ROUTE="$T/route"

repo="$T/repo"
mkdir -p "$repo/nix/deskbox" "$repo/perf"
cp "$justfile" "$repo/justfile"
if [ ! -x /usr/bin/env ]; then
  sed -i "s|^    #!/usr/bin/env bash\$|    #!$(command -v bash)|" "$repo/justfile"
fi
cp "$counts" "$repo/nix/deskbox/check-counts.sh"
cp "$unjudged" "$repo/perf/unjudged.sh"
printf '# components: backend ui plantuml\nburl-a-spec\tbackend\nburl-perf\tui\nburl-perf-gate\tui\n' >"$repo/nix/check-components.tsv"
git -C "$repo" init -q -b master
git -C "$repo" add -A
git -C "$repo" commit -qm base

run() { : >"$STUB_RECORD"; (cd "$repo" && just "$@") >"$T/out" 2>&1; }
at() { grep -n "^$1" "$STUB_RECORD" | head -1 | cut -d: -f1; }

# 1. The order: the perf inputs unquiet, then the perf checks in the
#    window, then the rest; the verdict names the window's start load.
run check; rc=$?
[ "$rc" = 0 ] || fail "1: just check exited $rc"
i=$(at inputs) q=$(at quiet) b=$(at quiet-build) f=$(at flake)
[ -n "$i" ] && [ -n "$q" ] && [ -n "$b" ] && [ -n "$f" ] && [ "$i" -lt "$q" ] && [ "$q" -lt "$b" ] && [ "$b" -lt "$f" ] \
  || fail "1: the order is not inputs, quiet, the perf build, flake check: $(tr '\n' ';' <"$STUB_RECORD")"
grep -q 'burl-perf\b.*burl-perf-gate' <(grep '^quiet-build' "$STUB_RECORD") || fail "1: the window did not build both perf checks"
grep -q '^quiet --wait 1800$' "$STUB_RECORD" || fail "1: the window's wait is not 1800 s"
grep -qF 'perf gate, quiet window (start load 2.47): PASS' "$T/out" || fail "1: no verdict line with the window's start load"
grep -qF '  burl-route quiet: the desktop to itself after 0 s' "$T/out" || fail "1: the window's own line is not shown"
grep -qF '    deskcheck2: check 42 in /lane at T: nix build x' "$T/out" || fail "1: the holders the window waited for are not shown"
# The stall watchdog follows `logs  ->` lines: a perf log it is not told
# about is silence, and a long build or wait there killed a real run
# (2026-12-08, 20 min after "perf: building its inputs").
grep -qE '^logs  ->  .*-perf-inputs\.log$' "$T/out" || fail "1: the perf inputs' log is not announced to the stall watchdog"
grep -qE '^logs  ->  .*-perf-quiet\.log$' "$T/out" || fail "1: the window's log is not announced to the stall watchdog"
ok "the perf inputs build unquiet, then the perf checks alone in the window, then the rest; the verdict names the start load"

# 2. A FAIL in the window stays red when the unquiet build after it passes.
STUB_QUIET_FAIL=1 run check; rc=$?
[ "$rc" = 1 ] || fail "2: a quiet FAIL with a green flake check exited $rc, not 1"
grep -qF 'perf gate FAILED in its quiet window (start load 2.47); the unquiet build after it does not change that' "$T/out" \
  || fail "2: the quiet FAIL is not named as the verdict"
grep -qF '  FAIL        read.large  median=70.0' "$T/out" || fail "2: the gate's FAIL line is not shown"
grep -q '^flake' "$STUB_RECORD" || fail "2: the rest of the check did not run"
grep -q '^nix flake check: exit 0' "$T/out" || fail "2: the green flake check is not reported as it was"
ok "a FAIL in the quiet window stays the verdict when the unquiet build after it passes"

# 3. Both red: the quiet line comes before flake check's own FAILED line.
STUB_QUIET_FAIL=1 STUB_FLAKE_FAIL=1 run check; rc=$?
[ "$rc" != 0 ] || fail "3: two failures exited 0"
fl=$(grep -n '^nix flake check FAILED' "$T/out" | cut -d: -f1)
[ -n "$fl" ] || fail "3: no FAILED line"
sed -n "$((fl - 1))p" "$T/out" | grep -qF 'perf gate, quiet window (start load 2.47): FAIL' \
  || fail "3: the line just above flake check's FAILED line is not the quiet verdict"
ok "with flake check red too, the quiet FAIL is printed right above its verdict"

# 4. No burl-route: the perf checks build unquiet, and it says so.
BURL_ROUTE="$T/nowhere" run check; rc=$?
[ "$rc" = 0 ] || fail "4: just check exited $rc"
grep -q '^quiet ' "$STUB_RECORD" && fail "4: a missing burl-route was called"
grep -qF "burl-route quiet: no burl-route at $T/nowhere; the perf checks build unquiet" "$T/out" || fail "4: not said"
grep -q '^quiet-build' "$STUB_RECORD" || fail "4: the perf checks were not built"
ok "with no burl-route the perf checks build unquiet, and the log says so"

# 5. A component without the perf gate takes no window.
run check backend; rc=$?
[ "$rc" = 0 ] || fail "5: just check backend exited $rc"
grep -qE '^(inputs|quiet)' "$STUB_RECORD" && fail "5: a check without the perf gate took a window: $(tr '\n' ';' <"$STUB_RECORD")"
grep -q 'perf gate, quiet window' "$T/out" && fail "5: a verdict line with no window"
ok "a check without the perf gate takes no window"

# 6. BURL_PERF_QUIET_WAIT is the window's wait.
BURL_PERF_QUIET_WAIT=5 run check; rc=$?
grep -q '^quiet --wait 5$' "$STUB_RECORD" || fail "6: BURL_PERF_QUIET_WAIT was not passed"
ok "BURL_PERF_QUIET_WAIT sets the window's wait"

# 7. A burl-route from before `quiet` (it answers usage, exit 64) is not a
#    perf FAIL: the perf checks build unquiet, and the log says to deploy.
printf '#!%s\necho "usage: burl-route plan ..." >&2\nexit 64\n' "$(command -v bash)" >"$T/oldroute"
chmod +x "$T/oldroute"
BURL_ROUTE="$T/oldroute" run check; rc=$?
[ "$rc" = 0 ] || fail "7: an old burl-route made the check exit $rc"
grep -qF "burl-route quiet: $T/oldroute has no quiet (deploy this revision's burl-route); the perf checks build unquiet" "$T/out" || fail "7: not said"
grep -qF 'perf gate, quiet window (start load 2.47): PASS' "$T/out" || fail "7: no verdict line"
ok "a burl-route from before quiet builds the perf checks unquiet, and the log says to deploy it"

# 8. Perf checks already in the store: nothing ran in the window, so the
#    line says the verdict is the store's and names the load it was
#    measured at, never a quiet window.
STUB_PERF_CACHED=1 run check; rc=$?
[ "$rc" = 0 ] || fail "8: just check exited $rc"
grep -qF 'perf gate, from the store (measured at load 2.47 by an earlier run, not in this window): PASS' "$T/out" \
  || fail "8: a stored verdict is not said to be the store's"
grep -q 'perf gate, quiet window' "$T/out" && fail "8: a stored verdict is called a quiet window"
ok "perf checks already in the store are reported as the store's verdict, with the load they were measured at"

echo "perf-quiet-spec: every case holds"
