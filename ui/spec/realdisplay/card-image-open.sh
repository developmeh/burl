#!/usr/bin/env bash
# realdisplay: case
# Plan 188, images in cards: a real click on a card's picture opens the
# SOURCE note's attachment (Paul, 2026-10-06; #87). Run it with
# `just realdisplay`.
#
# `BURL_UI_SCRIPT` reaches `embed-image:0` by name, and the render scenario
# `card-image-markdown` proves each picture carries one. Neither can show
# that a real press on the picture reaches it, nor what is opened: a
# headless frame cannot see the OS handler (`attachment-opened` says so).
# This case can. `xdg-open` is resolved through PATH (`Platform`'s
# launcher), so a stub earlier on PATH records the path it was handed,
# and the bytes at that path are compared with the fixture.
#
# The world is `card-image-markdown`'s exactly: its seed through
# `BURL_UI_SEED_SQL`, and its script, with the fixture paths written out.
# Coordinates come from that scenario's manifest at 1280x800: the Short
# picture's bbox is 459,120,400,100 and the Tall one's 446,274,88,176;
# "Short:" is text at about (430, 128).
#
# ## What it asserts
#
# 1. A click on the card's words opens nothing (absence control).
# 2. A click on the Short picture opens a file whose bytes are
#    `wide-card.png`'s, named wide-card.png.
# 3. A click on the Tall picture opens `test-card.png`'s bytes.
# 4. The host has no attachments at all, so 2 and 3 came from the SOURCE.
#
# Each open extracts the attachment to a `burl-attachment-*` directory in
# TMPDIR, which is what opening does anywhere in burl and is not removed
# here; the case prints those paths.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
. ./lib.sh

render=$(cd ../render && pwd)
cfg=$(mktemp -d)
stub=$(mktemp -d)
opened="$stub/opened.txt"
: >"$opened"
printf '#!/bin/sh\nprintf "%%s\\n" "$@" >> %s\n' "$opened" >"$stub/xdg-open"
chmod +x "$stub/xdg-open"
export PATH="$stub:$PATH"
export XDG_CONFIG_HOME=$cfg BURL_UI_SETTINGS=$cfg/settings.json BURL_UI_SHADER_TRUST=$cfg/trust.json
export BURL_UI_CLOCK=14:32 BURL_UI_TODAY=2026-08-23 BURL_DEVICE_ID=burl-demo-fixture
export BURL_UI_SEED_SQL="$(cat "$render/seed/card-image-markdown.sql")"
export BURL_UI_SCRIPT="expand-all,down,down,down,attach:$render/fixtures/wide-card.png,attach:$render/fixtures/test-card.png,down,down"
RD_WINDOW=1280x800

opened_count() { wc -l <"$opened" | tr -d ' '; }

rd_start
rd_assert_hold_margin
rd_control_idle
sleep 1

host_attachments=$(rd_sql "SELECT count(*) FROM sqlar WHERE note_id = (SELECT id FROM notes WHERE title = 'Second root note')")
rd_check_eq "the host note has no attachments of its own" 0 "$host_attachments"
rd_check_eq "the stub recorded nothing before any click" 0 "$(opened_count)"

rd_click 430 128
rd_check_eq "a click on the card's words opens nothing" 0 "$(opened_count)"

rd_click 659 170
rd_check_eq "a click on the Short picture opens one file" 1 "$(opened_count)"
first=$(sed -n 1p "$opened")
rd_check_eq "it is named wide-card.png" wide-card.png "$(basename "$first")"
same=no; cmp -s "$first" "$render/fixtures/wide-card.png" && same=yes
rd_check_eq "its bytes are the SOURCE attachment's" yes "$same"

rd_click 490 362
rd_check_eq "a click on the Tall picture opens a second file" 2 "$(opened_count)"
second=$(sed -n 2p "$opened")
same=no; cmp -s "$second" "$render/fixtures/test-card.png" && same=yes
rd_check_eq "its bytes are test-card.png's" yes "$same"

alive=no; [ -e "/proc/$RD_APP_PID" ] && alive=yes
rd_check_eq "the app is alive after the gestures" yes "$alive"

echo
echo "opened (extracted by burl, left in place):"
sed 's/^/  /' "$opened"
echo "idle control was $RD_IDLE_DELTA px."
rm -rf "$cfg" "$stub"
exit "$RD_RC"
