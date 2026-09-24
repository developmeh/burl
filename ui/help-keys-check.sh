#!/usr/bin/env bash
# Verifies that `ui/src/ui.cr`'s `--help` text still names chords that
# `ui/src/burl_ui/app.cr` actually answers (#242).
#
# The failure this closes: `--help` kept saying "<accel>-K find" after
# #150 moved the binding to <accel>-F (K was discussed and
# deliberately not kept as an alias -- see the comment beside
# `Raylib::KeyboardKey::F.pressed?`). Nothing read the two sides
# together, so the drift sat in the first thing a new user reads.
#
# Same shape as `docs/adr/status-check.sh` (#234) and
# `docs/diagrams/manifest.sh` (#228), one directory over each time: a
# hand-kept view of something else, with nothing that fails when it
# drifts, in the place a reader trusts *instead of* checking. Turning
# `app.cr`'s dispatch into a data table `--help` could be generated from
# would fix the drift at the root, but that dispatch is an `elsif` chain
# of `Raylib::KeyboardKey::X.pressed?` guards, each carrying its own
# comment (`app.cr`, `#update_tree`) -- not a table, and reshaping it
# into one to make four words in `--help` honest is a much bigger change
# than this bug. So this is the fallback: read both sides as text and
# fail naming any chord that disagrees, same as the two scripts above.
#
# Deliberately narrow. It does not know what "find" or "settings" mean,
# only whether the letter (or bare key) `--help` names has a live
# `Raylib::KeyboardKey::*.pressed?` guard in the right place in
# `app.cr` -- the same "read, don't trust" step a person would do by
# hand, run on every `nix flake check` instead of only when a ticket
# happens to be open against the neighbouring line.
set -uo pipefail

ui_cr="src/ui.cr"
app_cr="src/burl_ui/app.cr"
rc=0

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

keys_line="$(grep '^[[:space:]]*Keys:' "$ui_cr")"
if [ -z "$keys_line" ]; then
  echo "help-keys-check: no 'Keys:' line found in $ui_cr" >&2
  exit 1
fi
keys_line_file="$work/keys_line"
printf '%s\n' "$keys_line" >"$keys_line_file"

# The global keyboard chain: `#update_tree`'s `if @accel_down.call
# ... else`, not the rename field's own (unrelated) `if @accel_down.call
# ... else` a few hundred lines earlier, which only ever answers
# Ctrl/Cmd+V. `app.cr` has exactly two `if @accel_down.call` blocks
# (checked with `grep -c` when this was written); this awk keeps
# overwriting `block` on every match, so whatever survives to END is the
# *last* one -- the global chain, which is what `--help` describes.
accel_block="$(awk '
  /if @accel_down\.call/ { capturing = 1; buf = ""; next }
  capturing && /^[[:space:]]*else[[:space:]]*$/ { capturing = 0; block = buf; next }
  capturing { buf = buf "\n" $0 }
  END { print block }
' "$app_cr")"

if [ -z "$accel_block" ]; then
  echo "help-keys-check: could not find the accel-chord dispatch block in $app_cr" >&2
  exit 1
fi

# Read off a file, never off a pipe (#247): `grep -q` exits the instant
# it matches, and under `pipefail` (set above) the writer's still-open
# end then dies of SIGPIPE, whose exit status becomes the *pipeline's*
# reported status -- so a successful match can report as failure. This
# is the exact shape that cost months on the Xvfb GLX probe (#233,
# fixed the same way in ui/flake-module.nix). It has never fired here:
# $accel_block is 642 bytes today, well inside a pipe buffer, so
# `printf` always finishes before `grep` is even scheduled. But that's
# a property of the payload, not of the code -- $accel_block is an
# awk-extracted region of app.cr's chord chain and grows whenever that
# chain does, and nothing here checked the assumption. Writing it to a
# file removes the dependency on staying small.
accel_block_file="$work/accel_block"
printf '%s' "$accel_block" >"$accel_block_file"

# Every "<ACCEL>-X" chord --help names, one per line: X is whatever
# single character follows the interpolated ACCEL and the dash, letter
# or comma alike.
chords="$(printf '%s\n' "$keys_line" | grep -oE '#\{Burl::UI::ACCEL\}-.' | sed 's/.*-//')"

while IFS= read -r ch; do
  [ -z "$ch" ] && continue
  case "$ch" in
    ,) key_name="Comma" ;;
    *) key_name="$ch" ;;
  esac
  if ! grep -q "Raylib::KeyboardKey::${key_name}\.pressed?" "$accel_block_file"; then
    echo "help-keys-check: --help advertises <accel>-${ch}, but app.cr's" \
      "global keyboard chain has no Raylib::KeyboardKey::${key_name}.pressed? guard" >&2
    rc=1
  fi
done <<<"$chords"

# The bare (non-accel) keys --help names. Same file-not-pipe reasoning
# as above; $keys_line is one short line so this one was never at real
# risk, but the point of #247 was that "small enough" is not a rule
# anyone should have to keep re-verifying by eye.
if grep -q 'F10' "$keys_line_file"; then
  if ! grep -q 'Raylib::KeyboardKey::F10\.pressed?' "$app_cr"; then
    echo "help-keys-check: --help advertises F10, but app.cr has no" \
      "Raylib::KeyboardKey::F10.pressed? guard" >&2
    rc=1
  fi
fi

# Escape, added when #476's reading-view caret reached the Keys line.
#
# **The reason this arm exists at all**: the clause Paul asked for names
# a gesture, and a gesture nothing reads is precisely the drift #242
# wrote this script for. Adding an unverifiable sentence to the first
# thing a new user reads, inside the file whose job is to stop exactly
# that, would have been the joke version of this check.
#
# It reads a **different file** from the two arms above, and that is the
# whole reason it is a separate arm rather than another key name in the
# F10 block: the reading-view caret's Escape is answered in
# `app_read_caret.cr`, not in `app.cr`'s global chord chain, so the
# `$accel_block` extraction and `$app_cr` both look straight past it.
read_caret_cr="src/burl_ui/app_read_caret.cr"
if grep -q 'Escape' "$keys_line_file"; then
  if [ ! -f "$read_caret_cr" ]; then
    echo "help-keys-check: --help advertises Escape, but $read_caret_cr" \
      "does not exist -- if the reading-view caret moved, move this check" >&2
    rc=1
  elif ! grep -q 'Raylib::KeyboardKey::Escape\.pressed?' "$read_caret_cr"; then
    echo "help-keys-check: --help advertises Escape returning to the tree," \
      "but $read_caret_cr has no Raylib::KeyboardKey::Escape.pressed? guard" >&2
    rc=1
  fi
fi

[ "$rc" -eq 0 ] && echo "help-keys-check: ok -- every chord --help names has a live binding"
exit "$rc"
