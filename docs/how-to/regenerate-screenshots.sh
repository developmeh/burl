#!/usr/bin/env bash
# Regenerate the screenshots in docs/how-to/img/.
#
#   nix build .#burl-ui --out-link result-ui
#   nix shell nixpkgs#xvfb-run -c ./docs/how-to/regenerate-screenshots.sh
#
# Same mechanism as ui/spec/render/harness.sh: the real binary, a script
# through App#build_actions, BURL_UI_SCREENSHOT, a fixed 800x450 frame, a
# pinned clock, and its own Xvfb. A doc screenshot that can be
# regenerated cannot quietly drift from a UI nobody is running -- and a
# doc screenshot staged by hand always eventually does.
#
# Needs the playground fixture pair, published and diverged but NOT yet
# drained:
#
#   nix develop .#backend -c crystal run seed_playground.cr
#   nix develop .#backend -c crystal run play.cr -- fork
#
# Each shot gets its own copy of that pair, because the scripts are
# cumulative prefixes of one flow and a shared file would let an earlier
# shot's import leak into a later one's frame.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="$REPO/docs/how-to/img"
WORK="$(mktemp -d)"
BIN="$REPO/result-ui/bin/burl-ui"

[ -x "$BIN" ] || { echo "no $BIN -- run: nix build .#burl-ui --out-link result-ui"; exit 1; }
for f in playground.burl playground-travel.burl; do
  [ -f "$REPO/$f" ] || { echo "no $f -- run: nix develop .#backend -c crystal run play.cr -- fork"; exit 1; }
done
trap 'rm -rf "$WORK"' EXIT

shot() { # name  script  [database]
  local name="$1" script="$2" db="${3:-playground.burl}" dir="$WORK/$name"
  # The database directory holds ONLY the two fixtures. The file browser
  # lists directories as well as databases, so anything else beside them
  # -- an output folder, a scratch dir -- becomes a row in the listing
  # and shifts what `browse-down` selects.
  mkdir -p "$dir"
  cp "$REPO/playground.burl" "$REPO/playground-travel.burl" "$dir/"
  chmod u+w "$dir"/*.burl
  BURL_UI_SCREENSHOT="$OUT/merge-$name.png" \
  BURL_UI_SCRIPT="$script" \
  BURL_UI_SETTINGS="$WORK/$name-settings.json" \
  # The third pinned clock, for the same reason as the two beside it
  # (#263): the footer counts down to the next autosave in *real*
  # seconds off `Raylib.get_frame_time`, so a shot taken after an edit
  # -- `06-theirs-taken` resolves a conflict -- reads a digit that
  # depends on how busy the machine was. These images are committed, so
  # that is a spurious diff every time somebody regenerates them on a
  # different day. See App::FRAME_TIME_OVERRIDE.
  # -d has Xvfb pick the display itself; -a trusts the lock files, and can
  # shoot on a server that has none.
  BURL_UI_CLOCK="14:32" BURL_UI_TODAY="2026-08-23" BURL_UI_NO_LAUNCH=1 \
  BURL_UI_FRAME_TIME="0.0166667" \
  BURL_UI_SCREENSHOT_FRAMES=6 \
    xvfb-run -d "$BIN" "$dir/$db" >"$WORK/$name.log" 2>&1 \
    && echo "ok   merge-$name.png" || { echo "FAIL $name"; tail -5 "$WORK/$name.log"; }
}

shot 01-home            ""
shot 01-travel          ""                          playground-travel.burl
shot 02-file-menu       "file-menu"
shot 03-import-browser  "file-menu,import-copy"
shot 04-copy-selected   "file-menu,import-copy,browse-down"
shot 05-resolver        "file-menu,import-copy,browse-down,browse-open"
shot 06-theirs-taken    "file-menu,import-copy,browse-down,browse-open,conflict-take-theirs"

echo
echo "The two rebase figures are cut from render goldens and are not"
echo "regenerated here -- they illustrate one historical rebase."
