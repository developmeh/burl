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

# A window that dies (plan 1723, the window-death item). Two full checks lost the router window and the log said only that it
# exited nonzero. A stub that logs a driver line and a last complaint on stderr and then kills itself with SIGSEGV (the
# crash seen in mesa's libgallium) must come out with the signal named, the driver line and the complaint quoted, and the
# verdict "died"; and the stub that draws and exits 0 (router-ok above) must print no report at all.
cat > "$t/router-segv" <<STUB
#!$bash_bin
echo "INFO: GL: OpenGL device information:" >&2
echo "INFO:     > Renderer: llvmpipe (LLVM 21.1.0, 256 bits)" >&2
echo "INFO:     > Version:  4.5 (Core Profile) Mesa 26.1.6" >&2
echo "burl-router: drawing frame 2 when the driver faulted" >&2
kill -SEGV \$\$
STUB
chmod +x "$t/router-segv"
bash "$run" "$t/router-segv" "$spec" "$t/out-segv" >"$t/log-segv" 2>&1
wantd() { # <description> <fixed string>
  if ! grep -qF -- "$2" "$t/log-segv"; then echo "FAIL selftest: a window killed by SIGSEGV: the output lacks $1 ($2)"; bad=$((bad + 1)); fi
}
wantd "the verdict and the signal" "verdict: died -- killed by signal 11 (SEGV)"
wantd "the exit status" "burl-router exited nonzero (139)"
wantd "the driver's renderer line" "> Renderer: llvmpipe"
wantd "the driver's version line" "Mesa 26.1.6"
wantd "the window's own last words" "| burl-router: drawing frame 2 when the driver faulted"
if grep -qF "window log, last 40 lines" "$t/log-cmp"; then
  echo "FAIL selftest: a run whose window drew and exited 0 printed a window report"; bad=$((bad + 1))
fi
[ "$bad" = 0 ] || { echo "--- run.sh output:"; sed 's/^/    /' "$t/log-segv" | head -30; exit 1; }
echo "router render selftest: a window killed by SIGSEGV is reported as died, with the signal, the driver lines and its own log; a clean run prints none"

# The two-lost-textures control (plan 283, TEXTUREFLAKE). It required exactly two reopen lines, and
# failed once under load when GL really lost a texture on start 3 as well; the router reopened a
# third time and matched its golden. texture-trail.sh asks for starts 1 and 2 and allows more. These
# canned logs prove it both ways: the knob's two with or without a real loss after them pass, and a
# router that ignored the knob, or reopened for start 1 alone, fails with its trail printed.
reopen() { echo "burl-router: GL could not create a texture (start $1 of 5), reopening the window"; }
lost() { echo "WARNING: TEXTURE: Failed to load texture"; }
{ reopen 1; reopen 2; lost; lost; lost; reopen 3; } > "$t/tex-three.log"
{ reopen 1; reopen 2; } > "$t/tex-two.log"
{ reopen 1; } > "$t/tex-one.log"
{ echo "INFO: GL: OpenGL device information:"; } > "$t/tex-none.log"
{ lost; reopen 3; } > "$t/tex-late.log"
trail="$spec/texture-trail.sh"
for ok in three two; do
  if ! bash "$trail" "$t/tex-$ok.log" > "$t/tex-$ok.out"; then
    echo "FAIL selftest: texture-trail.sh refused a log with the knob's two reopenings ($ok)"; sed 's/^/    /' "$t/tex-$ok.out"; bad=$((bad + 1))
  fi
done
for no in one none late; do
  if bash "$trail" "$t/tex-$no.log" > "$t/tex-$no.out"; then
    echo "FAIL selftest: texture-trail.sh passed a log without starts 1 and 2 ($no)"; bad=$((bad + 1))
  fi
done
grep -qF "(start 1 of 5)" "$t/tex-one.out" || { echo "FAIL selftest: a failed texture trail does not print its reopen lines"; bad=$((bad + 1)); }
grep -qF "(none)" "$t/tex-none.out" || { echo "FAIL selftest: a texture trail with no reopening does not say so"; bad=$((bad + 1)); }
grep -qF "(start 3 of 5)" "$t/tex-three.out" || { echo "FAIL selftest: a texture trail drops a reopening after the knob's two"; bad=$((bad + 1)); }
[ "$bad" = 0 ] || exit 1
echo "router render selftest: the texture control asks for starts 1 and 2 and allows a real loss after them"
