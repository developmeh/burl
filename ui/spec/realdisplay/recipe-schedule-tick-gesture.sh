#!/usr/bin/env bash
# From format 46 on the accept this rig inserts with sqlite3 counts for nothing:
# an accept counts only under this computer's signature. Accept the recipe in
# the window before the gesture until the rig is changed.
# realdisplay: case
# The due-check's minute tick, on the wall clock, with no input at all
# (plan 430 slice 6, ADR-0061). Run it with `just realdisplay`.
#
# ## Why this needs a real display
#
# The tick is in the frame loop (`App#run_due_recipes!`, once a frame, at
# most once a minute) and reads the machine's clock. A render scenario pins
# `BURL_UI_CLOCK`, so it can show what a run leaves behind but never that
# a minute passing makes one happen. This runs the built binary on a
# private Xvfb with the clock NOT pinned.
#
# ## What is asserted, and how it is read
#
# Read off the DATABASE (`recipe_runs`), never off pixels, and with no key
# or click sent at any point after the window is up:
#
#   - The presence: an accepted recipe whose `Schedule:` is cron "* * * * *"
#     (every minute) has a record for the minute it opened in, and a second
#     one for a later minute, within two minutes. Two rows mean the tick
#     ran again after a minute, not only at open.
#   - The absence control: the same notebook with the recipe NOT accepted
#     on this machine has no record after the same wait. That separates
#     "the tick ran what was due" from "something wrote a row".
#   - Every row is for a different occurrence (the primary key's point:
#     a minute that passes twice would still be one occurrence).
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
# The clock is deliberately NOT pinned (no BURL_UI_CLOCK, BURL_UI_TODAY).
export BURL_DEVICE_ID=burl-demo-fixture
unset BURL_UI_CLOCK BURL_UI_TODAY

command -v sha256sum >/dev/null || rd_die "sha256sum not on PATH"

RECIPE_ID=0000000000000000000000000000a5a0
TARGET_ID=0000000000000000000000000000a5a1
BODY=$'Recipe: Tick\n  Schedule: cron "* * * * *"\n  Archive [[Tick target]]'
# `Acceptance#hash_of`: SHA-256 over the text with each link written as the
# stable id of the note it names.
HASH=$(printf '%s' "${BODY/\[\[Tick target\]\]/[[#$TARGET_ID]]}" | sha256sum | cut -d' ' -f1)

# 1. A notebook burl made itself (the demo), with the recipe added.
rd_start
sqlite3 "$RD_DB" ".backup '$cfg/base.burl'"
rd_cleanup
for variant in accepted unaccepted; do
  cp "$cfg/base.burl" "$cfg/$variant.burl"
  sqlite3 "$cfg/$variant.burl" <<SQL
INSERT INTO notes (parent_id, sort_key, title, stable_id, format, body) VALUES (NULL, 'A0', 'Tick', '$RECIPE_ID', 'recipe', '$BODY');
INSERT INTO notes (parent_id, sort_key, title, stable_id) VALUES (NULL, 'A1', 'Tick target', '$TARGET_ID');
SQL
done
sqlite3 "$cfg/accepted.burl" "INSERT INTO recipe_acceptance (note_stable_id, device, recipe_hash) VALUES ('$RECIPE_ID', '$BURL_DEVICE_ID', x'$HASH')"

# Wait up to $2 seconds for the row count to reach $1; print what was seen.
wait_rows() {
  local want=$1 deadline=$(( SECONDS + $2 )) got=0
  while [ "$SECONDS" -lt "$deadline" ]; do
    got=$(rd_sql "SELECT count(*) FROM recipe_runs" 2>/dev/null || echo 0)
    [ "${got:-0}" -ge "$want" ] && { echo "$got"; return 0; }
    sleep 2
  done
  echo "${got:-0}"
  return 1
}

# 2. The presence: no input, a minute or two of wall clock.
RD_SEED=$cfg/accepted.burl rd_start
rd_note "no key or click is sent from here on; waiting for the tick (up to 150 s)"
got=$(wait_rows 2 150)
distinct=$(rd_sql "SELECT count(DISTINCT scheduled_for) FROM recipe_runs")
rd_sql "SELECT scheduled_for, device, outcome, ran_at FROM recipe_runs ORDER BY scheduled_for" | sed 's/^/    /'
rd_check_eq "an accepted every-minute recipe has two records" yes "$([ "${got:-0}" -ge 2 ] && echo yes || echo no)"
rd_check_eq "each record is a different occurrence" "$got" "$distinct"
alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the ticks" yes "$alive"
rd_cleanup

# 3. The absence control: the same notebook, recipe not accepted here.
RD_SEED=$cfg/unaccepted.burl rd_start
rd_note "control: the recipe is not accepted on this machine; waiting 130 s with no input"
sleep 130
none=$(rd_sql "SELECT count(*) FROM recipe_runs")
rd_check_eq "an unaccepted recipe is never run by the tick" 0 "$none"
alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive" yes "$alive"

rm -rf "$cfg"
exit "$RD_RC"
