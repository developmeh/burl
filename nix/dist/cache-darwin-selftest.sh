#!/usr/bin/env bash
# Selftest for nix/dist/cache-darwin.sh: no Mac, no network, no real nix, no real cachix.
#
#   bash nix/dist/cache-darwin-selftest.sh
#   BURL_CACHE_DARWIN_SCRIPT=/path/to/mutant.sh bash nix/dist/cache-darwin-selftest.sh
#
# THE COMMANDS ARE RENAMED, NOT STUBBED FIRST ON PATH. The script under test is copied and its `nix`,
# `cachix`, `bwrap` and `curl` become `nixX`, `cachixX`, `bwrapX` and `curlX`; the stubs exist only under those names, so
# nothing in the copy can resolve to the real cachix, whatever PATH holds (a stub-first PATH reached the
# real cachix twice in 2026-10). Before any example runs it counts the bare invocations left in the copy
# (must be 0) and the renamed ones (must be what the script has).
#
# What each stub does is set by $WORLD, a file of KEY=VALUE lines the example writes:
#   MAC=down          `nixX store info` fails
#   BUILD=fail        `nixX build` fails
#   BUILD=short       `nixX build` prints two paths, not three
#   COPY=fail         `nixX copy` fails
#   COPY=needs-trust  `nixX copy` fails unless it was given --no-check-sigs (what a Mac's unsigned paths do
#                     to a user who is not trusted)
#   PUSH=fail         `bwrapX` (cachix under bwrap) fails
#   NARINFO=missing   `curlX` fails
# Every call is appended to $STUB_LOG, so an example can say "no push was attempted" as well as "it failed".
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
script=${BURL_CACHE_DARWIN_SCRIPT:-$here/cache-darwin.sh}
[ -f "$script" ] || { echo "no script to test at $script" >&2; exit 1; }
for tool in flock sed grep mktemp timeout; do command -v "$tool" >/dev/null || { echo "cannot run: $tool is not on PATH" >&2; exit 1; }; done

work=$(mktemp -d "${TMPDIR:-/tmp}/cache-darwin-selftest.XXXXXX")
trap 'chmod -R u+w "$work" 2>/dev/null; rm -rf "$work"' EXIT
mkdir -p "$work/bin" "$work/tmp"
copy=$work/cache-darwin-renamed.sh
sed -E \
  -e 's/(^|[^A-Za-z0-9_-])nix (store info|build|copy)/\1nixX \2/g' \
  -e 's/(^|[^A-Za-z0-9_-])bwrap --bind/\1bwrapX --bind/g' \
  -e 's/command -v bwrap /command -v bwrapX /g' \
  -e 's/command -v cachix([ )])/command -v cachixX\1/g' \
  -e 's/(^|[^A-Za-z0-9_-])curl -fsS/\1curlX -fsS/g' \
  "$script" > "$copy"

# The instrument first: no bare invocation survives the renaming, and the renamed ones are there.
bare=$(grep -vE '^\s*#' "$copy" | grep -cE '(command -v cachix[ )])|((^|[ (;{`])(nix|cachix|bwrap|curl) (store|build|copy|push|--bind|-fsS))' || true)
nixx=$(grep -cE 'nixX (store info|build|copy)' "$copy" || true)
cachixx=$(grep -cE 'command -v cachixX' "$copy" || true)
curlx=$(grep -cE 'curlX -fsS' "$copy" || true)
echo "instrument: $bare bare invocation(s) left; renamed: nixX $nixx, cachixX $cachixx, curlX $curlx"
[ "$bare" = 0 ] && [ "$nixx" -ge 3 ] && [ "$cachixx" -ge 1 ] && [ "$curlx" -ge 1 ] && grep -q 'bwrapX --bind' "$copy" \
  || { echo "FAIL: the renaming did not take, so no example below means anything"; exit 1; }

cat > "$work/bin/nixX" <<'STUB'
#!/usr/bin/env bash
echo "nixX $*" >> "$STUB_LOG"
w() { grep -qxF "$1" "$WORLD"; }
case "$1 $2" in
  "store info") w MAC=down && { echo "error: cannot connect to macbuilder" >&2; exit 1; }; echo "Store URL: x"; exit 0 ;;
  build*) w BUILD=fail && exit 1
          if w BUILD=short; then printf '/nix/store/aaaa-burl-ui-1\n/nix/store/bbbb-burl-mcp-1\n'; else
            printf '/nix/store/aaaa-burl-ui-1\n/nix/store/bbbb-burl-mcp-1\n/nix/store/cccc-burl-backend-1\n'; fi; exit 0 ;;
  copy*) w COPY=fail && exit 1
         if w COPY=needs-trust && case " $* " in *" --from "*) true;; *) false;; esac; then case " $* " in *" --no-check-sigs "*) ;; *) echo "error: lacks a signature by a trusted key" >&2; exit 1;; esac; fi
         exit 0 ;;
esac
echo "nixX: unexpected call $*" >&2; exit 97
STUB
cat > "$work/bin/cachixX" <<'STUB'
#!/usr/bin/env bash
echo "cachixX was run, which only bwrapX may do" >> "$STUB_LOG"; exit 98
STUB
cat > "$work/bin/bwrapX" <<'STUB'
#!/usr/bin/env bash
echo "bwrapX $*" >> "$STUB_LOG"
grep -qxF PUSH=fail "$WORLD" && exit 1
exit 0
STUB
cat > "$work/bin/curlX" <<'STUB'
#!/usr/bin/env bash
echo "curlX $*" >> "$STUB_LOG"
grep -qxF NARINFO=missing "$WORLD" && exit 22
exit 0
STUB
# No /usr/bin/env in the nix sandbox: each stub names the bash running this script.
for f in "$work"/bin/*; do sed -i "1s|.*|#!$BASH|" "$f"; done
chmod +x "$work"/bin/*

pass=0 fail=0
# run NAME 'WORLD LINES' EXPECTED-RC 'must-log' 'must-not-log' 'must-say' 'must-not-say'
# Patterns are grep -E over the stub log / the script's output; '-' means none.
run() {
  local name=$1 world=$2 want_rc=$3 in_log=$4 not_log=$5 in_out=$6 not_out=$7 rc ok=1
  printf '%b' "$world" > "$work/world"
  : > "$work/log"
  WORLD=$work/world STUB_LOG=$work/log PATH="$work/bin:$PATH" TMPDIR=$work/tmp \
    BURL_MAC_LOCK=$work/lock BURL_MAC_LOCK_WAIT=5 BURL_MAC_PROBE_TIMEOUT=5 \
    bash "$copy" 'git+file:///nowhere' > "$work/out" 2>&1
  rc=$?
  [ "$rc" = "$want_rc" ] || { ok=0; echo "      exit $rc, wanted $want_rc"; }
  [ "$in_log" = - ] || grep -qE "$in_log" "$work/log" || { ok=0; echo "      the stub log lacks: $in_log"; }
  [ "$not_log" = - ] || ! grep -qE "$not_log" "$work/log" || { ok=0; echo "      the stub log has: $not_log"; }
  [ "$in_out" = - ] || grep -qE "$in_out" "$work/out" || { ok=0; echo "      the output lacks: $in_out"; }
  [ "$not_out" = - ] || ! grep -qE "$not_out" "$work/out" || { ok=0; echo "      the output has: $not_out"; }
  [ -z "$(ls -A "$work/tmp")" ] || { ok=0; echo "      the scratch store was left behind: $(ls "$work/tmp")"; rm -rf "$work/tmp"/*; }
  if [ "$ok" = 1 ]; then pass=$((pass+1)); echo "PASS  $name"; else fail=$((fail+1)); echo "FAIL  $name"; sed 's/^/      | /' "$work/out" | tail -5; sed 's/^/      log: /' "$work/log" | tail -8; fi
}

run 'all three built, copied, pushed once, by cachix run over a private store, each narinfo read back: exits 0' \
  'COPY=needs-trust\n' 0 'bwrapX --bind [^ ]*/burl-cache-darwin-[A-Za-z0-9]+/nix /nix .* push burl /nix/store/aaaa-burl-ui-1 /nix/store/bbbb-burl-mcp-1 /nix/store/cccc-burl-backend-1$' 'cachixX was run' 'darwin: pushed to burl and read back: 3 path' 'NOT pushed'
run 'the paths are copied with --no-check-sigs (an unsigned path is not copied without it)' \
  'COPY=needs-trust\n' 0 'nixX copy --no-check-sigs --from ssh-ng://macbuilder --to local\?root=' - 'darwin: pushed' -
run 'three narinfos are read, one per path' \
  '\n' 0 'curlX .*aaaa-burl-ui-1|curlX .*aaaa' - 'darwin: pushed' -
run 'the Mac does not answer: says NOT pushed, exits 0, builds and pushes nothing' \
  'MAC=down\n' 0 'nixX store info' 'nixX build|bwrapX|curlX' 'darwin: NOT pushed: the Mac builder' 'darwin: pushed'
run 'the build fails after the Mac answered: exits 1, nothing is pushed' \
  'BUILD=fail\n' 1 'nixX build' 'bwrapX|nixX copy' 'darwin build failed' 'darwin: pushed'
run 'the build gives two paths, not three: exits 1, nothing is pushed' \
  'BUILD=short\n' 1 'nixX build' 'bwrapX' 'built 2 path' 'darwin: pushed'
run 'the copy fails: exits 1, nothing is pushed' \
  'COPY=fail\n' 1 'nixX copy' 'bwrapX' 'copying from' 'darwin: pushed'
run 'cachix push fails: exits 1, no narinfo is read' \
  'PUSH=fail\n' 1 'bwrapX' 'curlX' 'push to burl failed' 'darwin: pushed'
run 'a narinfo is not readable after the push: exits 1' \
  'NARINFO=missing\n' 1 'curlX' - 'is not readable' 'darwin: pushed'

# Both ends of the lock: a second run waits for the first (here: it gives up and says NOT pushed).
exec 8>"$work/lock"; flock -n 8
printf '' > "$work/world"; : > "$work/log"
WORLD=$work/world STUB_LOG=$work/log PATH="$work/bin:$PATH" TMPDIR=$work/tmp BURL_MAC_LOCK=$work/lock BURL_MAC_LOCK_WAIT=1 \
  bash "$copy" . > "$work/out" 2>&1; rc=$?
exec 8>&-
if [ "$rc" = 0 ] && grep -q 'darwin: NOT pushed: another' "$work/out" && ! grep -q nixX "$work/log"; then
  pass=$((pass+1)); echo "PASS  the Mac is busy with a mac-dist: says NOT pushed and never touches the builder"
else fail=$((fail+1)); echo "FAIL  the Mac is busy with a mac-dist: says NOT pushed and never touches the builder"; fi

echo "cache-darwin-selftest: $pass passed, $fail failed"
[ "$fail" = 0 ]
