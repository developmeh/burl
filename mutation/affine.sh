#!/usr/bin/env bash
# The name-affine spec file for a source file, or nothing (#532).
#
# `backend/src/burl/notes.cr` -> `backend/spec/notes_spec.cr`, matched on
# BASENAME anywhere under that shard's spec tree, then falling back to
# each ancestor DIRECTORY name outermost-last:
# `backend/src/burl/serve/client.cr` finds no `client_spec.cr` and lands
# on `backend/spec/serve_spec.cr`.
#
# Crystal has no line coverage, so "the specs that reach this line" was
# always a guess; this is the cheap substitute, and its value is entirely
# in ORDERING -- the full suite still runs for every mutant the affine
# file fails to kill, so the denominator is untouched and only killed
# mutants get cheaper.
#
# ## The fallback is not a nicety, it is 57 hours
#
# Measured 2026-09-14 over the whole population. **A mutant with no
# affine file pays the full suite every time**, whatever the
# affine-survivor rate turns out to be, so the size of that population is
# a term in the FLOOR rather than in the slope:
#
#     rule                    files unmatched   mutants   floor
#     basename only                       39       870   73.3 h
#     + ancestor directory                19       105   16.8 h
#
# **A checked-in map comes last** (`affine-map.tsv`): for a file whose name and
# directories name no spec, one line gives its spec, so a wrong assignment is a
# reviewable line rather than a rule. `selftest-affine.sh` fails when either path
# of a line is gone.
#
# Most of the 870 were an artefact of one refactor: #518 split
# `mcp/tools.cr` into eight section files whose specs all still live in
# `mcp_spec.cr`, so a basename rule stopped finding them the day that
# landed. `serve/` and `discovery/` are the same shape and were never
# per-file.
#
# **The lesson is about the 45x rather than about the rule.**
# Affine-first's saving is conditional on a mapping that exists, and
# nobody had measured how often it does -- so the ordering that "can only
# be wrong about speed" was silently wrong about speed for a fifth of the
# population.
# Where this file lives, so the map is read from the same tree as the rules.
AFFINE_MAP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

mut_affine_for() {
  local w="$1" src="$2" shard base d hit
  case "$src" in
    backend/*) shard=backend ;;
    ui/*)      shard=ui ;;
    *)         return 1 ;;
  esac
  base="$(basename "$src" .cr)"
  hit="$(cd "$w" && find "$shard/spec" -name "${base}_spec.cr" -type f 2>/dev/null | head -1)"
  [ -n "$hit" ] && { printf '%s\n' "$hit"; return 0; }
  d="$(dirname "$src")"
  while [ "$d" != "." ] && [ "$d" != "/" ] && [ "$d" != "$shard" ]; do
    base="$(basename "$d")"
    hit="$(cd "$w" && find "$shard/spec" -name "${base}_spec.cr" -type f 2>/dev/null | head -1)"
    [ -n "$hit" ] && { printf '%s\n' "$hit"; return 0; }
    d="$(dirname "$d")"
  done
  # Last resort: the checked-in map, so a wrong spec is a reviewable line.
  hit="$(awk -F'\t' -v s="$src" '$1 !~ /^#/ && $1 == s { print $2; exit }' "$AFFINE_MAP_DIR/affine-map.tsv" 2>/dev/null)"
  [ -n "$hit" ] && [ -f "$w/$hit" ] && { printf '%s\n' "$hit"; return 0; }
  return 1
}
