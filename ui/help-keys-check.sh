#!/usr/bin/env bash
# Verifies that `ui/src/ui.cr`'s `--help` text still names chords that
# burl answers (#242), by reading the keymap's rows in
# `backend/src/burl/keymap.cr`. Run from `ui/`; the nix check copies the
# file beside the script and names it in `BURL_KEYMAP_CR`.
#
# The failure this closes: `--help` kept saying "<accel>-K find" after
# #150 moved the binding to <accel>-F. Nothing read the two sides
# together, so the drift sat in the first thing a new user reads.
#
# Same shape as `docs/adr/status-check.sh` (#234) and
# `docs/diagrams/manifest.sh` (#228): a hand-kept view of something
# else, read as text beside it, failing by name on any chord that
# disagrees. The keymap is a table now (plan 1501 slice 2a), so `--help`
# could be generated from it; until it is, this check holds the two
# together.
#
# Deliberately narrow. It does not know what "find" or "settings" mean,
# only whether the letter (or bare key) `--help` names has a row in the
# right chain: an Accel chord in `tree_accel`, F10 in `tree_plain`, and
# the reading caret's Escape in `read_commit`.
set -uo pipefail

ui_cr="src/ui.cr"
keymap_cr="${BURL_KEYMAP_CR:-../backend/src/burl/keymap.cr}"
rc=0

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

if [ ! -f "$keymap_cr" ]; then
  echo "help-keys-check: $keymap_cr does not exist -- if the keymap moved, move this check" >&2
  exit 1
fi

keys_line="$(grep '^[[:space:]]*Keys:' "$ui_cr")"
if [ -z "$keys_line" ]; then
  echo "help-keys-check: no 'Keys:' line found in $ui_cr" >&2
  exit 1
fi
keys_line_file="$work/keys_line"
printf '%s\n' "$keys_line" >"$keys_line_file"

# One chain's rows: from `def self.<name>` to the next `def self.`.
# Written to a file and grepped there, never piped into `grep -q` (#247):
# under `pipefail` a `grep -q` that matches early kills the writer with
# SIGPIPE, and a successful match then reports as a failure.
chain() {
  awk -v want="def self.$1(" '
    index($0, want) { capturing = 1; next }
    capturing && /def self\./ { exit }
    capturing { print }
  ' "$keymap_cr" >"$work/$1"
  if [ ! -s "$work/$1" ]; then
    echo "help-keys-check: could not find the $1 rows in $keymap_cr" >&2
    exit 1
  fi
}
chain tree_accel
chain tree_plain
chain read_commit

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
  if ! grep -q "Key::${key_name}," "$work/tree_accel"; then
    echo "help-keys-check: --help advertises <accel>-${ch}, but the keymap's" \
      "tree_accel chain has no Key::${key_name} row" >&2
    rc=1
  fi
done <<<"$chords"

if grep -q 'F10' "$keys_line_file" && ! grep -q 'Key::F10,' "$work/tree_plain"; then
  echo "help-keys-check: --help advertises F10, but the keymap's tree_plain" \
    "chain has no Key::F10 row" >&2
  rc=1
fi

# Escape returns from the reading caret to the tree. The clause names a
# gesture, and a gesture nothing reads is the drift this check is for.
if grep -q 'Escape' "$keys_line_file" && ! grep -q 'Key::Escape,' "$work/read_commit"; then
  echo "help-keys-check: --help advertises Escape returning to the tree," \
    "but the keymap's read_commit chain has no Key::Escape row" >&2
  rc=1
fi

[ "$rc" -eq 0 ] && echo "help-keys-check: ok -- every chord --help names has a live binding"
exit "$rc"
