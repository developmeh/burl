#!/usr/bin/env bash
# Self-test of run.sh's failure output (plan 1629, router-render-black-2).
#
#   selftest.sh <spec-dir> <run.sh> <diff-pixels.sh>
#
# A capture once came back all black under load and the check could not say whether the program had
# re-captured and stayed black or never re-captured, because the hidden-window control printed only a
# pixel count. This runs run.sh against a stub `burl-router` that always writes a black frame of the
# size it is asked for and says on stderr what the real one says when it stays black, and asserts that
# every failure the harness prints carries what a person needs: the program's own log and the frame's
# channel means -- for the hidden-window control as well as for the scenarios.
set -uo pipefail
spec="${1:?usage: selftest.sh <spec-dir> <run.sh> <diff-pixels.sh>}"
run="${2:?}"
export DIFF_PIXELS="${3:?}"
t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
# run.sh starts the router under `env -i`, so the stub names its interpreter and magick by path.
bash_bin="$(command -v bash)"; magick_bin="$(command -v magick)"
cat > "$t/router" <<STUB
#!$bash_bin
w="\${BURL_ROUTER_WINDOW%x*}"; h="\${BURL_ROUTER_WINDOW#*x}"
n=0; while [ "\$n" -lt 4 ]; do n=\$((n + 1)); echo "burl-router: black capture \$n of 5, drawing again" >&2; done
echo "burl-router: still black after 5 captures" >&2
$magick_bin -size "\${w}x\${h}" xc:black -alpha off "\$BURL_ROUTER_SCREENSHOT"
STUB
chmod +x "$t/router"
out="$t/out"
if bash "$run" "$t/router" "$spec" "$out" >"$t/log" 2>&1; then
  echo "FAIL selftest: run.sh passed with a router that draws black every time"; cat "$t/log"; exit 1
fi
bad=0
want() { # <description> <fixed string>
  if ! grep -qF -- "$2" "$t/log"; then echo "FAIL selftest: the failure output lacks $1 ($2)"; bad=$((bad + 1)); fi
}
want "the hidden control's failure" "FAIL control:"
want "the hidden run's program log" "hidden run log:"
want "that log's own words" "still black after 5 captures"
want "the hidden frame's channel means" "hidden frame: "
want "its mean colour" "mean(rgb)=0,0,0"
[ "$bad" = 0 ] || { echo "--- run.sh output:"; sed 's/^/    /' "$t/log" | tail -40; exit 1; }
echo "router render selftest: run.sh says what a black capture looked like, hidden control included"

# Recording stores each frame through golden-compress.sh, and a COMPARE run does not touch it
# (plan 1716, GOLDZIP-1). The compare check runs in a sandbox that holds this directory and not
# ../render, so a compare run that reached for the script failed all 29 scenarios with "No such
# file" on its first full check. A stub router that draws one colour, and a stub compress script
# that logs what it was asked to store.
cat > "$t/router-ok" <<STUB
#!$bash_bin
w="\${BURL_ROUTER_WINDOW%x*}"; h="\${BURL_ROUTER_WINDOW#*x}"
$magick_bin -size "\${w}x\${h}" xc:'#336699' -alpha off "\$BURL_ROUTER_SCREENSHOT"
STUB
chmod +x "$t/router-ok"
printf 'echo "$*" >> "%s/compress.calls"\n' "$t" > "$t/compress-stub.sh"
scenarios="$(grep -v '^#' "$spec/scenarios.tsv" | grep -c .)"
rm -f "$t/compress.calls"
if ! GOLDEN_COMPRESS="$t/compress-stub.sh" bash "$run" "$t/router-ok" "$spec" "$t/out-rec" record >"$t/log-rec" 2>&1; then
  echo "FAIL selftest: a recording did not finish"; tail -20 "$t/log-rec" | sed 's/^/    /'; bad=$((bad + 1))
fi
calls="$(grep -c "^compress $t/out-rec/recorded/.*\.png$" "$t/compress.calls" 2>/dev/null)"
if [ "${calls:-0}" -ne "$scenarios" ]; then
  echo "FAIL selftest: a recording stored ${calls:-0} frame(s) through GOLDEN_COMPRESS, wanted $scenarios"; bad=$((bad + 1))
fi
rm -f "$t/compress.calls"
env -u GOLDEN_COMPRESS bash "$run" "$t/router-ok" "$spec" "$t/out-cmp" >"$t/log-cmp" 2>&1
if [ -e "$t/compress.calls" ] || grep -q 'recompress\|golden-compress' "$t/log-cmp"; then
  echo "FAIL selftest: a compare run reached for golden-compress.sh"; grep 'recompress\|golden-compress' "$t/log-cmp" | head -3 | sed 's/^/    /'; bad=$((bad + 1))
fi
[ "$bad" = 0 ] || exit 1
echo "router render selftest: recording stores each frame through GOLDEN_COMPRESS; a compare run never touches it"
