#!/usr/bin/env bash
# `mutation/affine-map.tsv` and the fallback in `affine.sh` that reads it (#532).
#
# The map names a spec for a source whose name finds none. It can only be
# wrong in two ways a reviewer will not see on the line: a path that has
# since moved, and an entry the name rules already answer. Both are
# asserted to FIRE below, against a bad fixture map, not merely to exist.
#
# Needs the real source and spec trees: AFFINE_TREE names a directory
# holding `backend/` and `ui/` (default: the repo this file is in). It
# FAILS rather than skips when they are missing, because a selftest that
# skipped would pass in the one place nobody looks.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
TREE="${AFFINE_TREE:-$(cd "$here/.." && pwd)}"
. "$here/affine.sh"

fails=0
check() {                          # check <name> <expected> <got>
  if [ "$2" = "$3" ]; then printf '  ok   %-52s %s\n' "$1" "$3"
  else printf '  FAIL %-52s expected %-18s got %s\n' "$1" "$2" "$3"; fails=$((fails+1)); fi
}

for d in backend/src backend/spec ui/src ui/spec; do
  [ -d "$TREE/$d" ] || { echo "selftest-affine: $TREE/$d is missing; refusing to pass without the trees" >&2; exit 2; }
done

# map_problems <map file>: one line per defect, nothing when sound.
map_problems() {
  awk -F'\t' '
    /^#/ || NF == 0 { next }
    NF != 2        { printf "malformed line %d\n", NR; next }
    seen[$1]++     { printf "duplicate source %s\n", $1 }
  ' "$1"
  local src spec
  while IFS=$'\t' read -r src spec; do
    case "$src" in '#'*|'') continue ;; esac
    [ -n "$spec" ] || continue          # reported as malformed above
    [ -f "$TREE/$src" ]  || echo "source gone: $src"
    [ -f "$TREE/$spec" ] || echo "spec gone: $spec (for $src)"
    # Same shard: the affine run is `<shard>/spec`.
    [ "${src%%/*}" = "${spec%%/*}" ] || echo "spec in the other shard: $spec (for $src)"
  done < "$1"
}

MAP="$here/affine-map.tsv"
check "the checked-in map has no defect" "" "$(map_problems "$MAP")"
entries="$(grep -vc -e '^#' -e '^$' "$MAP")"
check "the map is not empty (absence control)" yes "$([ "$entries" -gt 0 ] && echo yes || echo no)"

# Positive controls: a bad map is caught.
X="$(mktemp -d)"; trap 'rm -rf "$X"' EXIT
printf 'backend/src/burl/nope_gone.cr\tbackend/spec/citations_fence_spec.cr\n' > "$X/gone-src.tsv"
printf 'backend/src/burl/citations.cr\tbackend/spec/nope_gone_spec.cr\n'      > "$X/gone-spec.tsv"
printf 'backend/src/burl/citations.cr\tui/spec/router_status_spec.cr\n'        > "$X/shard.tsv"
printf 'backend/src/burl/citations.cr\tbackend/spec/citations_fence_spec.cr\nbackend/src/burl/citations.cr\tbackend/spec/citations_fence_spec.cr\n' > "$X/dup.tsv"
printf 'backend/src/burl/citations.cr\n' > "$X/malformed.tsv"
check "control: a vanished source is reported"  "source gone: backend/src/burl/nope_gone.cr" "$(map_problems "$X/gone-src.tsv")"
check "control: a vanished spec is reported"    "spec gone: backend/spec/nope_gone_spec.cr (for backend/src/burl/citations.cr)" "$(map_problems "$X/gone-spec.tsv")"
check "control: a spec in the other shard"      "spec in the other shard: ui/spec/router_status_spec.cr (for backend/src/burl/citations.cr)" "$(map_problems "$X/shard.tsv")"
check "control: a duplicate source"             "duplicate source backend/src/burl/citations.cr" "$(map_problems "$X/dup.tsv")"
check "control: a malformed line"               "malformed line 1" "$(map_problems "$X/malformed.tsv")"

# Each entry answers through mut_affine_for, and no name rule already did
# (an entry the rules shadow is dead and would read as coverage it is not).
EMPTY="$X/empty"; mkdir "$EMPTY"
live=""; dead=""; wrong=""
while IFS=$'\t' read -r src spec; do
  case "$src" in '#'*|'') continue ;; esac
  got="$(mut_affine_for "$TREE" "$src" || true)"
  [ "$got" = "$spec" ] || wrong="$wrong $src"
  saved="$AFFINE_MAP_DIR"; AFFINE_MAP_DIR="$EMPTY"
  by_name="$(mut_affine_for "$TREE" "$src" || true)"; AFFINE_MAP_DIR="$saved"
  [ -z "$by_name" ] || dead="$dead $src"
done < "$MAP"
check "every entry resolves to its spec"        "" "${wrong# }"
check "no entry is shadowed by a name rule"     "" "${dead# }"

# A map entry whose spec is missing must name nothing rather than a dead path.
saved="$AFFINE_MAP_DIR"; AFFINE_MAP_DIR="$X/m"; mkdir "$X/m"; cp "$X/gone-spec.tsv" "$X/m/affine-map.tsv"
check "control: a missing mapped spec names nothing" "" "$(mut_affine_for "$TREE" backend/src/burl/citations.cr || true)"
AFFINE_MAP_DIR="$saved"

# No existing match changes: the name and ancestor rules still answer first.
check "basename rule unchanged"  backend/spec/notes_spec.cr "$(mut_affine_for "$TREE" backend/src/burl/notes.cr)"
check "ancestor rule unchanged"  backend/spec/mcp_spec.cr   "$(mut_affine_for "$TREE" backend/src/burl/mcp/tools.cr)"
check "identity_file_signer unchanged (name rule)" backend/spec/identity_file_signer_spec.cr "$(mut_affine_for "$TREE" backend/src/burl/identity_file_signer.cr)"
check "an unmapped, unnamed source still names none" none "$(mut_affine_for "$TREE" ui/src/burl_ui/router_draw.cr || echo none)"

[ "$fails" -eq 0 ] && echo "selftest-affine: all ok" || { echo "selftest-affine: $fails FAILED" >&2; exit 1; }
