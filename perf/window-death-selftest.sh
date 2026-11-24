#!/usr/bin/env bash
# Self-test of perf/ui.sh's window report (plan 1723, the window-death item).
#
#   window-death-selftest.sh <ui.sh>
#
# A full check lost the app's window mid-run and the frames arm said only "the window did not change -- the input missed",
# which a live window that ignored the input says too. Here ui.sh runs `frames` against a stub app that is healthy on its
# first launch (the plain one that records the notebook) and then, on the launch the run measures, either
#   - kills itself with SIGSEGV after logging a driver line and a last complaint: the report must say died, name signal 11,
#     and quote both lines (and the run must still fail, with ui.sh's own exit status 2); or
#   - stays alive and idle with no window: the report must say hung, and not died.
# Each is the other's absence control.
set -uo pipefail
ui="${1:?usage: window-death-selftest.sh <ui.sh>}"
t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
bash_bin="$(command -v bash)"
printf 'not a real notebook\n' > "$t/nb.burl"
mkstub() { # <name> <what the measured launch does>
  cat > "$t/$1" <<STUB
#!$bash_bin
case "\$1" in
  burl://*) $2 ;;
  *) printf '1\t100\tx\n' > "\$BURL_UI_FRAME_LOG"; exec sleep 120 ;;
esac
STUB
  chmod +x "$t/$1"
}
mkstub app-segv 'echo "INFO:     > Renderer: llvmpipe (LLVM 21.1.0)" >&2; echo "INFO:     > Version:  4.5 Mesa 26.1.6" >&2; echo "burl-ui: the driver faulted while drawing" >&2; kill -SEGV $$'
mkstub app-idle 'printf "1\t100\tx\n" > "$BURL_UI_FRAME_LOG"; exec sleep 120'
bad=0
run() { # <stub> <log>
  env BURL_UI="$t/$1" PERF_FRAMES_OUT="$t/out-$1" bash "$ui" frames "$t/nb.burl" 1 SCROLLNOTE >"$2" 2>&1
  echo $? > "$2.rc"
}
want() { # <log> <description> <fixed string>
  grep -qF -- "$3" "$1" || { echo "FAIL selftest: $2 lacks $1: $3"; bad=$((bad + 1)); }
}
run app-segv "$t/segv.log"
want "$t/segv.log" "the death report" "verdict: died -- killed by signal 11 (SEGV)"
want "$t/segv.log" "the driver's renderer line" "> Renderer: llvmpipe"
want "$t/segv.log" "the driver's version line" "Mesa 26.1.6"
want "$t/segv.log" "the app's own last words" "| burl-ui: the driver faulted while drawing"
[ "$(cat "$t/segv.log.rc")" = 2 ] || { echo "FAIL selftest: ui.sh exited $(cat "$t/segv.log.rc") on a death, not its own 2"; bad=$((bad + 1)); }
run app-idle "$t/idle.log"
want "$t/idle.log" "the hung report" "verdict: hung -- alive, and it used no CPU in 3 s"
if grep -qF "verdict: died" "$t/idle.log"; then echo "FAIL selftest: a live idle app was reported dead"; bad=$((bad + 1)); fi
[ "$bad" = 0 ] || { echo "--- the segv run:"; sed 's/^/    /' "$t/segv.log" | tail -30; echo "--- the idle run:"; sed 's/^/    /' "$t/idle.log" | tail -30; exit 1; }
echo "perf window-death selftest: a killed app is reported died with its signal and log; an idle live one is reported hung"
