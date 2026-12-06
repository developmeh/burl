#!/usr/bin/env bash
# Whether a router log shows the two lost textures that BURL_ROUTER_TEST_TEXTURE=2 asks for
# (plan 283, TEXTUREFLAKE).
#
#   texture-trail.sh <log>
#
# Prints every reopen line, then exits 0 when starts 1 and 2 are among the reopenings, and 1 otherwise.
#
# The control used to require exactly two reopen lines. Under load, GL really lost a texture on
# start 3 as well, which is the failure the retry exists for. The router reopened a third time and
# matched its golden, and the control still failed. A real loss can only add reopenings after the
# knob's two, so the check asks for those two and allows more. A log with neither, or with start 1
# alone, still fails: that is a router that ignored the knob.
set -uo pipefail
log="${1:?usage: texture-trail.sh <log>}"
trail="$(grep -F "reopening the window" "$log" 2>/dev/null)"
starts="$(printf '%s\n' "$trail" | sed -n 's/.*(start \([0-9][0-9]*\) of [0-9][0-9]*).*/\1/p')"
echo "reopen trail ($(printf '%s\n' "$trail" | grep -c .) line(s); wanted starts 1 and 2 at least):"
if [ -n "$trail" ]; then printf '%s\n' "$trail" | sed 's/^/  /'; else echo "  (none)"; fi
printf '%s\n' "$starts" | grep -qx 1 && printf '%s\n' "$starts" | grep -qx 2
