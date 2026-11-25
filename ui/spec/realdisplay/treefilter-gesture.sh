#!/usr/bin/env bash
# realdisplay: case
# The tree's filter box, driven by real keys (plan 285 DESK-TREENAV,
# REVIEW 1681 and 1751). Run it with `just realdisplay`.
#
# `filter:` in a render scenario calls `#tree_filter_type_char` directly,
# so no scenario touches the path a real keyboard takes: raylib's char
# queue drained by `#update_tree_filter_keys`, and Backspace and Enter
# read as keys before the tree's own rows (where Backspace deletes the
# note and Enter makes a new one). This is the pass for that path.
#
# ## What it asserts
#
# Three notes, the first one (Alpha) selected after the setup script, so a
# Down has somewhere to go and "bra" moves the selection to Bravo. Then (the
# count is read at boot, not assumed):
#
#   typing "bra"       the pane narrows (> 1000 px move) and nothing is
#                      written: still 3 notes. A typed letter must never
#                      reach a rename, a create or a delete.
#   Backspace          the box takes it: only the box moves (about 100 px,
#                      one character), with no archive question on a row.
#                      In the tree Backspace arms that question (it is
#                      "delete"), so a row prompt is the failure this
#                      exists to catch. The count of notes cannot see it:
#                      the question must be answered before a note goes.
#   Escape             the pane is byte-for-byte the boot frame (0 px):
#                      same rows, same selection.
#   typing, then Enter closes the box onto the first match and shows the
#                      whole tree: no new note (Enter in the tree makes a
#                      sibling, so one more is the failure), and the frame
#                      differs from boot because the selection moved.
#
# Two controls close the run, with the box shut: a plain Return makes a
# note (the count moves) and a plain Backspace arms the archive question
# (more than 1000 px), so the two absence checks above were looking with
# an instrument that sees what they say it does not see.
#
# The absence controls are the idle frame (nothing typed) and a Down with
# a known effect, which proves keys reach the app at all.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

cfg=$(mktemp -d)
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture

rd_type() {
  DISPLAY="$RD_DISP" "$RD_XDOTOOL" type --window "$RD_WIN" --delay 250 "$1"
  sleep 0.5
}

export BURL_UI_SCRIPT="create-sibling,type:Alpha,rename-commit,create-sibling,type:Bravo note,rename-commit,create-sibling,type:Zulu,rename-commit,up,up"
rd_start

notes() { rd_sql "select count(*) from notes;"; }

rd_control_idle
rd_control_input
rd_shot boot
want=$(notes)
rd_note "notes at boot: $want"

rd_type "bra"
rd_shot typed
moved=$(rd_diff boot typed | awk '{print $1}')
rd_note "boot -> typed 'bra': $moved px"
rd_check "typing narrows the tree" yes "${moved%%.*}"
rd_check_eq "typing wrote nothing" "$want" "$(notes)"

rd_key BackSpace
rd_shot backspaced
bs=$(rd_diff typed backspaced | awk '{print $1}')
rd_note "typed -> backspaced: $bs px"
rd_check "Backspace changed the box" yes "${bs%%.*}"
rd_check_eq "Backspace armed no archive question (< 1000 px)" "yes" "$([ "${bs%%.*}" -lt 1000 ] && echo yes || echo no)"
rd_check_eq "Backspace deleted no note" "$want" "$(notes)"

rd_key Escape
rd_shot escaped
back=$(rd_diff boot escaped | awk '{print $1}')
rd_note "boot -> escaped: $back px"
rd_check_eq "Escape puts the boot frame back exactly" "0" "${back%%.*}"

rd_type "bra"
rd_key Return
rd_shot entered
rd_check_eq "Enter made no new note" "$want" "$(notes)"
ent=$(rd_diff boot entered | awk '{print $1}')
rd_note "boot -> entered: $ent px"
rd_check "Enter shows the whole tree on the first match" yes "${ent%%.*}"

# Controls, box shut: the tree's own Return and Backspace do what the
# absence checks say the box kept from happening.
rd_key Return
after_return=$(notes)
rd_check_eq "CONTROL: a plain Return makes a note" "$((want + 1))" "$after_return"
rd_key Escape
rd_shot ctl_before
rd_key BackSpace
rd_shot ctl_after
ctl=$(rd_diff ctl_before ctl_after | awk '{print $1}')
rd_note "CONTROL: a plain Backspace moved $ctl px"
rd_check_eq "CONTROL: a plain Backspace arms the archive question (> 1000 px)" "yes" "$([ "${ctl%%.*}" -gt 1000 ] && echo yes || echo no)"

exit "$RD_RC"
