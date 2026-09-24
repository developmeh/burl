#!/usr/bin/env bash
#
# The end-to-end half of ticket #312: burl really does leave a crash
# artifact behind, written by the real binary, landing as a real file.
#
# `ui/spec/crash_report_spec.cr` asserts what the report *says* -- it can,
# because `crash_report.cr` requires nothing but `./version` and formats a
# string. What no unit spec can reach is the wiring: that `ui.cr`'s
# `at_exit` handler actually fires on an unhandled exception, that the
# context really is read off a live `App`, that the file really appears on
# disk, and that stderr really names it. That is this script.
#
# Run by hand:
#
#     nix build .#burl-ui && bash ui/crash-artifact-check.sh result/bin/burl-ui
#
# and by `nix flake check`, through `checks.burl-crash-artifact`.
#
# **It needs no display**, which is the whole reason the injection point
# it drives is `startup`: `BURL_UI_CRASH_TEST=startup` raises after the
# database is open and `App` exists but before `Raylib.init_window`, so
# this is a plain `runCommand` rather than another thing that has to
# stand up an Xvfb. (See #233 for what this repo has paid for GLX probes
# it did not need.) The cost of that choice is that the buffer here is
# empty -- there is no window, so there is no note open to have typed
# into. The buffer's own rendering is the unit spec's job;
# `BURL_UI_CRASH_TEST=frame:<n>` is the same hook for driving a crash
# with a note actually open, by hand, with `BURL_UI_SCRIPT`.
#
# Everything below greps a *file*, never a pipe. `producer | grep -q`
# under `pipefail` reports failure because it succeeded whenever the
# producer outruns a pipe buffer, which is the bug that cost this repo
# months on the render harness's GLX probe. Same for the two `awk`s and
# the `mapfile`: no command in this script has its exit status taken off
# the left-hand side of a pipe.
set -euo pipefail

burl_ui=${1:?usage: crash-artifact-check.sh /path/to/burl-ui}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# The trap the ticket names outright: a test must never leave a real
# crash artifact in the person's state directory, because they will find
# it and believe it. `BURL_UI_CRASH_DIR` redirects the crashes root
# exactly the way `BURL_UI_SETTINGS` already redirects the real config,
# and `XDG_STATE_HOME` is pointed somewhere disposable *as well*, so the
# last assertion below can prove the redirect was honoured rather than
# assuming it.
export HOME="$work/home"
export XDG_STATE_HOME="$work/state"
export XDG_CONFIG_HOME="$work/config"
export BURL_UI_SETTINGS="$work/settings.json"
export BURL_UI_CRASH_DIR="$work/crashes"
export BURL_UI_CRASH_TEST=startup
mkdir -p "$HOME" "$XDG_STATE_HOME" "$XDG_CONFIG_HOME"

fail() {
  echo "crash-artifact-check: $*" >&2
  echo "--- stderr ---" >&2
  sed -e 's/^/  /' "$work/stderr" >&2 || true
  exit 1
}

status=0
"$burl_ui" "$work/notes.burl" >"$work/stdout" 2>"$work/stderr" || status=$?

# An unhandled exception, still. This feature reports a crash; it does
# not swallow one, and a burl that exited 0 here would be a burl that had
# quietly decided the fault was survivable.
[ "$status" -eq 1 ] ||
  fail "expected exit 1 from an unhandled exception, got $status"

# The line that made #311 diagnosable at all is still there. The artifact
# is written from an `at_exit` handler, which Crystal runs *before* the
# runtime prints its own dump -- so this is additive, not a replacement,
# and the journal/terminal story is unchanged.
grep -q 'Unhandled exception' "$work/stderr" ||
  fail "the runtime's own exception dump is missing from stderr"
grep -q 'InjectedFault' "$work/stderr" ||
  fail "stderr does not name the injected exception"

grep -q 'wrote a crash report to' "$work/stderr" ||
  fail "stderr does not say a crash report was written"

# Artifact first, announcement second -- the ordering the ticket asks for,
# asserted rather than argued. `awk` over the file rather than
# `grep -n | head`, per the note at the top.
wrote_line=$(awk '/wrote a crash report to/ { print NR; exit }' "$work/stderr")
dump_line=$(awk '/Unhandled exception/ { print NR; exit }' "$work/stderr")
[ -n "$wrote_line" ] && [ -n "$dump_line" ] ||
  fail "could not locate both stderr lines to compare their order"
[ "$wrote_line" -lt "$dump_line" ] ||
  fail "the report was announced after the exception dump, not before it"

mapfile -t reports < <(find "$BURL_UI_CRASH_DIR" -type f -name report.md | sort)
[ "${#reports[@]}" -eq 1 ] ||
  fail "expected exactly one report.md under $BURL_UI_CRASH_DIR, found ${#reports[@]}"
report=${reports[0]}

# The path on stderr is the only way a person learns the file exists --
# nothing is drawn and nothing is opened -- so it has to be the path that
# actually got written.
grep -qF "$report" "$work/stderr" ||
  fail "stderr names a different path than the report that was written"

# Markdown, not HTML: legible with no renderer, and reachable without
# cmark or the note model, both of which are subsystems that could have
# been the thing that died.
grep -q '^# burl crash report' "$report" ||
  fail "$report does not start as a Markdown crash report"

# The buffer section comes first even when it is empty, because its
# position is the ticket's priority order and not a property of the
# contents.
grep -q "## The open note's text" "$report" ||
  fail "$report has no section for the open note's text"
grep -q '## What failed' "$report" ||
  fail "$report does not say what failed"

grep -q 'InjectedFault' "$report" ||
  fail "$report does not name the exception it was given"
grep -qF "$work/notes.burl" "$report" ||
  fail "$report does not name the database that was open"

# #563's section, and this is the only place it is asserted through the
# real binary. The unit spec drives `CrashReport.render` with a
# `Connection` it built itself, so it cannot tell a working
# `App#crash_context` from one that hands over nil -- and nil renders a
# section too, saying "Not recorded.". The greps below are the
# difference: the heading, two rows only a real read produces, and the
# refusal of the not-recorded text.
#
# It is the whole reason the section exists. burl crashed once with
# `database disk image is malformed` and the report it wrote carried
# nothing at all about the connection; thirteen reproduction arms exist
# because of it.
grep -q '### The database connection' "$report" ||
  fail "$report has no section for the connection's own state"
grep -q '^| saves issued | [0-9]' "$report" ||
  fail "$report does not carry a counter read off the live handle"
grep -q '^| inode at open | [0-9]' "$report" ||
  fail "$report does not carry the inode this handle opened"
if grep -q 'Not recorded\.' "$report"; then
  fail "$report says the connection was not recorded, on a run that had one open"
fi

# Privacy, stated in the artifact itself rather than assumed. burl has no
# telemetry and this file must not become the first of it, so the notice
# has to be in the thing somebody is about to email.
grep -q 'never transmitted' "$report" ||
  fail "$report does not state that it was never transmitted"

# **Both halves of the notice, because only the true half was gated and
# that is how it went stale (#563).** The old text said "burl has no
# telemetry", which stopped being true the day burl grew an exporter,
# and this check was green over it because nothing asserted the false
# half.
#
# REFUSING THE OLD CLAIM IS NOT ENOUGH ON ITS OWN. A refusal-only grep
# passes when the sentence is reworded AND when the whole notice is
# deleted -- so the replacement is required as well. The required
# fragment is deliberately a STABLE PHRASE rather than the whole
# wording: Paul may reword this, and a whole-sentence match would turn
# every edit into a check failure, which teaches people to loosen the
# check rather than to think about the sentence.
if grep -qi 'no telemetry' "$report"; then
  fail "$report still claims burl has no telemetry, which stopped being true in #563"
fi
grep -q "never any of this file's contents" "$report" ||
  fail "$report does not say what tracing sends and does not send"

# Nothing was opened. `Platform::URL_SCHEMES` refuses `file:` so that a
# URL in a *note* cannot make burl launch things, and burl declines to
# grow a second launcher for its own files rather than make that
# restriction look negotiable. Printing the path is the whole
# announcement.
if grep -q 'xdg-open\|BURL_UI_NO_LAUNCH' "$work/stderr"; then
  fail "something tried to launch a handler for the report"
fi

# And the redirect was honoured: not one byte under the state directory a
# real run would have used.
if [ -e "$XDG_STATE_HOME/burl" ]; then
  fail "wrote into $XDG_STATE_HOME/burl despite BURL_UI_CRASH_DIR being set"
fi

echo "crash-artifact-check: ok -- $(basename "$(dirname "$report")")/report.md, $(wc -c <"$report") bytes"
