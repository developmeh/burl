#!/usr/bin/env bash
# realdisplay: case
# BELLCARET, burl-support's residual on B1 (plan 285, note 1494): a line
# follow into an ARCHIVED note now lands with the reading caret on the
# line, and the caret has the keys. Enter there asks for the editor; the
# end of `#update` refuses it the same frame (app.cr), and one mode is
# dispatched per frame (`host_mode_update`), so the editor never sees the
# Enter. No headless spec reaches that frame; this does.
#
# The world is transclusion-follow-archived's seed: 'Getting started'
# quotes a line of the archived 'Retired handoff', and the script follows
# the card's header (`embed-follow:0`). Then a real Enter, Z and Escape.
# The stored line must not change, and no note may be created -- Enter
# reaching the tree instead would create a sibling. The presence control
# for the same keys writing is bellcaret-gesture.sh, on a writable note.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh
render=$(cd ../render && pwd)
cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture TZ=UTC
BURL_UI_SEED_SQL="$(cat "$render/seed/transclusion-follow-archived.sql")"; export BURL_UI_SEED_SQL
export BURL_UI_SCRIPT="expand-all,down,embed-follow:0"
export RD_WINDOW=1280x800
line() { rd_sql "SELECT text FROM blocks WHERE stable_id = '000000000000000000000000000188a1'"; }
count() { rd_sql "SELECT count(*) FROM notes"; }
rd_start
rd_assert_hold_margin
rd_control_idle
before_line=$(line); before_count=$(count)
rd_check_eq "the seed fired: the archived line is stored" "an archived line with [[Welcome]]" "$before_line"
rd_shot a0
rd_key Return; rd_shot a1
rd_key Z
rd_key Escape
sleep 5
rd_check_eq "the archived line is unchanged after Enter, Z, Escape" "$before_line" "$(line)"
rd_check_eq "and no note was created (Enter did not reach the tree)" "$before_count" "$(count)"
echo "  (Enter frame vs before, whole window: $(rd_diff a0 a1))"
rd_control_input
rm -rf "$cfg"
exit "$RD_RC"
