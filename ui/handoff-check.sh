#!/usr/bin/env bash
# #520's delivery seam, driven on a real display: does a `burl://` link
# reach a burl that is ALREADY RUNNING, rather than opening a second
# window on the same file?
#
#     nix build .#burl-ui --out-link result-ui
#     env -u LD_LIBRARY_PATH BURL="$PWD/result-ui/bin/burl-ui" \
#       nix shell nixpkgs#xdotool nixpkgs#xorg.xwininfo \
#       -c bash ui/handoff-check.sh
#
# ## It is HAND-RUN, and that is a statement rather than a gap
#
# Nothing in `nix flake check` runs this, and wiring it in is a separate
# decision with two named blockers rather than an oversight:
#
#   * **`xdotool` is in no derivation.** It appears in this tree exactly
#     once, in a comment in `ui/flake-module.nix`, describing a by-hand
#     pass. `CLAUDE.md` makes that a rule: `BURL_UI_SCRIPT` dispatches
#     into `App#build_actions` and never touches raylib's real input
#     pipeline, so anything input-facing is driven by hand on a real
#     display -- "that pass is what has found the showstoppers".
#   * **It needs two burls at once**, sharing one `XDG_CACHE_HOME`.
#     Every existing display-using script here (`spec/render/harness.sh`,
#     `crash-artifact-check.sh`) runs exactly one.
#
# So this is the `play.cr` shape: the world is hand-runnable, and what
# must not rot is written down beside it.
#
# ## What it does NOT demonstrate
#
# **`Raylib.restore_window` -- the un-minimise -- is not exercised, and
# a reader should not take a green here as covering it.** There is no
# window manager under Xvfb (`HANDOFF.md`), so a window cannot be
# minimised and there is no state to restore from. The call stays in
# `ui.cr` because a real desktop has a WM and a minimised burl is exactly
# the case a person clicking a link is in. It is untested rather than
# unwanted.
#
# The pixel baseline below is likewise **informational**: no assertion
# here is a pixel comparison, so it is a control with no subject. It is
# printed rather than dropped because the next person to add a pixel
# assertion needs the number, and because `63209d89` inherited a zero
# from *nemo* -- a program that does not repaint on its own -- and burl
# is not obviously one of those.
#
# ## Never `:0`
#
# Paul's own burl runs there and an `xdotool search` has matched it and
# driven four clicks into it. Private Xvfb, isolated HOME/XDG, and every
# window bound to a pid this script captured, with a **refusal rather
# than a fallback** when none matches. A matcher that falls back to "the
# only window I found" is the failure this rule exists for.
set -uo pipefail

BURL="${BURL:?set BURL to the burl-ui binary, e.g. \$PWD/result-ui/bin/burl-ui}"
WORK="$(mktemp -d)"
FAIL=0

say()  { printf '\n=== %s\n' "$*"; }
ok()   { printf '  ok    %s\n' "$*"; }
bad()  { printf '  FAIL  %s\n' "$*"; FAIL=1; }
note() { printf '  --    %s\n' "$*"; }

cleanup() {
  [ -n "${B1:-}" ] && kill "$B1" 2>/dev/null
  [ -n "${XM:-}" ] && kill "$XM" 2>/dev/null
  [ -n "${XVFB_PID:-}" ] && kill "$XVFB_PID" 2>/dev/null
  rm -rf "$WORK"
}
trap cleanup EXIT

for tool in Xvfb xdotool xwininfo xdpyinfo import compare perl; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "missing: $tool -- see the invocation in this file's header" >&2
    exit 2
  }
done

# ---------------------------------------------------------------- display
# One this script's own Xvfb owns, or none (xvfb.sh).
. "$(dirname "$0")/spec/realdisplay/xvfb.sh"
rd_die() { echo "$*" >&2; exit 2; }
rd_note() { note "$*"; }
RD_WORK="$WORK"
rd_start_xvfb 1280x1024x24
XVFB_PID="$RD_XVFB_PID"
export DISPLAY="$RD_DISP"

# The socket lives under `XDG_CACHE_HOME`, so isolating that is the whole
# of the isolation -- this run cannot find, raise or clobber a real
# burl's socket. Short, because an `AF_UNIX` path caps at 107 bytes.
export HOME="$WORK/home"
export XDG_CACHE_HOME="$WORK/c"
export XDG_CONFIG_HOME="$WORK/home/.config"
export XDG_DATA_HOME="$WORK/home/.local/share"
mkdir -p "$HOME" "$XDG_CACHE_HOME" "$XDG_CONFIG_HOME" "$XDG_DATA_HOME"

DB="$WORK/n.burl"

windows_of()       { xdotool search --pid "$1" 2>/dev/null | tr '\n' ' '; }
count_windows_of() { local w; w="$(windows_of "$1")"; echo $w | wc -w; }

# ------------------------------------------------- first burl, cold start
say "a burl starts on $DB"
"$BURL" "$DB" >"$WORK/burl1.log" 2>&1 &
B1=$!
sleep 6
kill -0 "$B1" 2>/dev/null || {
  bad "it exited during startup; log follows"; sed 's/^/        /' "$WORK/burl1.log"; exit 1
}
W1="$(windows_of "$B1")"
[ -n "$W1" ] || {
  bad "no window bound to pid $B1 -- refusing rather than guessing which window is burl's"
  exit 1
}
WID="$(echo $W1 | awk '{print $1}')"
ok "window $WID bound to pid $B1"

# ------------------------------------- informational: what moves with no input
say "baseline: two-second hold, no input"
import -window root "$WORK/hold-a.png" 2>/dev/null
sleep 2
import -window root "$WORK/hold-b.png" 2>/dev/null
note "drift with NO input: $(compare -metric AE "$WORK/hold-a.png" "$WORK/hold-b.png" null: 2>&1 | tr -d '\n') px"
note "informational -- nothing below is a pixel comparison. See the header."

# ----------------------------------------------------- 1. THE DEFECT
say "1. burl://open/ for the file this burl already has open"
BEFORE_N="$(count_windows_of "$B1")"
"$BURL" "burl://open$DB" >"$WORK/burl2.log" 2>&1
RC2=$?
sleep 3
AFTER_N="$(count_windows_of "$B1")"

[ "$RC2" -eq 0 ] && ok "the second invocation exited 0" \
                 || bad "the second invocation exited $RC2 (expected 0)"
[ "$AFTER_N" = "$BEFORE_N" ] && ok "window count unchanged ($BEFORE_N)" \
                             || bad "window count moved $BEFORE_N -> $AFTER_N"
[ -s "$WORK/burl2.log" ] && { note "it said:"; sed 's/^/        /' "$WORK/burl2.log"; }

# ---------------------- 1b. POSITIVE CONTROL -- wired in, not optional
#
# Without this, "one window" is satisfied by a burl that failed to start
# at all, which is `63209d89`'s own nemo false-negative in a new place.
say "1b. CONTROL: the same gesture with BURL_UI_NO_HANDOFF=1 must open a SECOND window"
BURL_UI_NO_HANDOFF=1 "$BURL" "burl://open$DB" >"$WORK/burl3.log" 2>&1 &
B3=$!
sleep 6
if kill -0 "$B3" 2>/dev/null; then
  W3="$(windows_of "$B3")"
  if [ -n "$W3" ]; then
    ok "the control opened a second window ($W3)"
    ok "  so 'one window' above is a result, not a burl that never drew"
  else
    bad "the control is alive with no window -- cannot tell 'handoff worked'"
    bad "  from 'burl never draws here', so section 1 proves nothing"
  fi
  kill "$B3" 2>/dev/null; sleep 1
else
  bad "the control exited; it should have opened a window"
  sed 's/^/        /' "$WORK/burl3.log"
fi

# --------------------------------------------------- 2. THE RAISE
say "2. the raise, by stacking order"
# A second burl on a DIFFERENT database, not a foreign X client: no extra
# dependency, the realistic arrangement (two notebooks open, clicking a
# link for the one underneath), and it exercises the third outcome of a
# click for free -- a link for another file opens its own window and does
# NOT hand off.
DB2="$WORK/other.burl"
"$BURL" "$DB2" >"$WORK/cover.log" 2>&1 &
XM=$!
sleep 6
XMW="$(windows_of "$XM")"
if [ -z "$XMW" ]; then
  note "no cover window (the second burl did not map) -- raise NOT tested"
  sed 's/^/        /' "$WORK/cover.log"
else
  ok "cover window $XMW is a second burl on a different file"
  ok "  (it did not hand off, which is the third click outcome)"
  stack() { xwininfo -root -children | awk '/^ +0x/ {print $1}' | tr '\n' ' '; }
  BEFORE_STACK="$(stack)"
  note "stack before: $BEFORE_STACK"

  # ## The instrument establishes its own convention, inside the run
  #
  # **Which end of `xwininfo -root -children` is topmost IS the
  # assertion**, and the first version of this script assumed LAST. It is
  # FIRST, and that run reported a FAIL on a working seam -- an inverted
  # reading of a correct measurement, which is indistinguishable from
  # the feature not working, and would have caused good code to be undone.
  #
  # So it is derived rather than written down: the cover was mapped AFTER
  # burl's window, so X must have it above; whichever end the cover is at
  # IS the top. A fixed `head -1` here would teach the opposite lesson to
  # the one that cost an hour.
  CWIN="$(echo $XMW | awk '{print $1}')"
  TOP_END=""
  [ "$((  $(echo $BEFORE_STACK | awk '{print $1}')  ))" = "$((CWIN))" ] 2>/dev/null && TOP_END="first"
  [ "$((  $(echo $BEFORE_STACK | awk '{print $NF}') ))" = "$((CWIN))" ] 2>/dev/null && TOP_END="last"

  if [ -z "$TOP_END" ]; then
    bad "the cover is at neither end of the stack -- refusing rather than"
    bad "  guessing which end is topmost"
  else
    ok "convention established in-run: the $TOP_END entry is topmost"
    topmost() {
      [ "$TOP_END" = "first" ] && echo "$1" | awk '{print $1}' || echo "$1" | awk '{print $NF}'
    }
    BEFORE_TOP="$(topmost "$BEFORE_STACK")"
    note "topmost before: $BEFORE_TOP"
    if [ "$((BEFORE_TOP))" = "$((WID))" ] 2>/dev/null; then
      bad "burl is ALREADY topmost -- 'top' afterwards would be a constant"
    else
      ok "burl is not topmost before the link, so 'top' after is a change"
      "$BURL" "burl://open$DB" >"$WORK/burl4.log" 2>&1
      sleep 3
      AFTER_STACK="$(stack)"
      AFTER_TOP="$(topmost "$AFTER_STACK")"
      note "stack after:  $AFTER_STACK"
      note "topmost after:  $AFTER_TOP"
      [ "$((AFTER_TOP))" = "$((WID))" ] 2>/dev/null \
        && ok "burl's window is topmost after the link -- the raise worked" \
        || bad "burl's window did not come to the top (top $AFTER_TOP, burl $WID)"
    fi
  fi
fi

# ----------------------------------------------- 3. what is NOT demonstrated
say "3. NOT demonstrated: restore_window"
note "No window manager under Xvfb, so nothing can be minimised and there"
note "is no state to restore from. The call stays in ui.cr; this pass does"
note "not exercise it. See the header."

say "RESULT"
[ "$FAIL" -eq 0 ] && echo "  handoff-check: exit 0" \
                  || echo "  handoff-check FAILED (exit 1)."
exit "$FAIL"
