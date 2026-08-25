#!/usr/bin/env bash
# The hash logic behind `just diagrams` (write) and `just diagrams-check`
# / `checks.burl-diagrams-manifest` (check) -- one script, two entry
# points, the same shape as the render harness's `verify`/`update` split.
#
# `write` regenerates manifest.tsv from whatever .drawio/.svg pairs are
# on disk right now, unconditionally -- it is the trusting half, the same
# way `just goldens` trusts the frames it just rendered. `check`
# recomputes the same hashes and refuses if either side of any pair
# moved since the manifest was last written, without ever touching
# drawio: sha256sum is all this needs, which is the whole point (#228).
# Both .drawio and .svg are hashed, not just the source -- the .drawio
# hash alone catches "source edited, export forgotten" but not a
# hand-edited SVG committed without touching its source at all, and a
# second hash costs one more file read.
set -uo pipefail
cd "$(dirname "$0")"

mode="${1:-}"
case "$mode" in
  write | check) ;;
  *)
    echo "usage: $0 {write|check}" >&2
    exit 2
    ;;
esac

manifest="manifest.tsv"

pairs=()
for src in *.drawio; do
  [ -e "$src" ] || continue
  pairs+=("${src%.drawio}")
done

if [ "$mode" = write ]; then
  {
    echo "# name<TAB>drawio_sha256<TAB>svg_sha256"
    echo "# Rewritten by \`just diagrams\` on every export -- do not hand-edit."
    echo "# A hash here that no longer matches the file next to it is exactly"
    echo "# the drift #228 exists to catch; edit the .drawio or .svg, not this."
    for name in "${pairs[@]}"; do
      drawio_hash="$(sha256sum "$name.drawio" | cut -d' ' -f1)"
      if [ -f "$name.svg" ]; then
        svg_hash="$(sha256sum "$name.svg" | cut -d' ' -f1)"
      else
        svg_hash="MISSING"
      fi
      printf '%s\t%s\t%s\n' "$name" "$drawio_hash" "$svg_hash"
    done
  } >"$manifest"
  echo "wrote $manifest (${#pairs[@]} pair(s))"
  exit 0
fi

# --- check ---

if [ ! -f "$manifest" ]; then
  echo "FAIL: $manifest does not exist -- run \`just diagrams\` to seed it" >&2
  exit 1
fi

rc=0
declare -A seen

while IFS=$'\t' read -r name drawio_hash svg_hash; do
  case "$name" in
    '#'* | '') continue ;;
  esac
  seen["$name"]=1

  if [ ! -f "$name.drawio" ]; then
    echo "STALE $name: manifest lists it but $name.drawio is gone" >&2
    rc=1
    continue
  fi
  actual_drawio="$(sha256sum "$name.drawio" | cut -d' ' -f1)"
  if [ "$actual_drawio" != "$drawio_hash" ]; then
    echo "STALE $name: .drawio changed since the manifest was written -- run \`just diagrams\`" >&2
    rc=1
  fi

  if [ ! -f "$name.svg" ]; then
    echo "STALE $name: manifest records an .svg hash but $name.svg is gone" >&2
    rc=1
    continue
  fi
  actual_svg="$(sha256sum "$name.svg" | cut -d' ' -f1)"
  if [ "$actual_svg" != "$svg_hash" ]; then
    echo "STALE $name: .svg does not match what it was exported from -- run \`just diagrams\` (or, if it was hand-edited directly, revert it and edit the .drawio instead)" >&2
    rc=1
  fi
done <"$manifest"

for name in "${pairs[@]}"; do
  if [ -z "${seen[$name]:-}" ]; then
    echo "STALE $name: new pair, not yet recorded in $manifest -- run \`just diagrams\`" >&2
    rc=1
  fi
done

if [ "$rc" -eq 0 ]; then
  echo "ok: ${#pairs[@]} pair(s), $manifest agrees with docs/diagrams"
fi
exit "$rc"
