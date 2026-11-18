#!/usr/bin/env bash
# The mutation population: which source files a run mutates (#532).
#
#   mutation/population.sh <worktree> <out-dir>
#
# Writes into <out-dir>:
#   deps-backend.txt, deps-ui.txt   what each shard's spec entry links, as Crystal reports it
#   pop-backend.txt                 backend/src files the backend specs link
#   pop-ui-all.txt                  ui/src files the ui specs link
#   pop-ui-app.txt                  the app*.cr part of that, which is OUT of scope
#   pop-ui.txt                      the rest, which is in scope
# and prints one line of counts. The population is pop-backend.txt plus
# pop-ui.txt, every path relative to the repository root.
#
# ## Why the linker decides, not a glob
#
# Paul ruled the population is the lines the spec binary links
# (2026-09-13), and app*.cr out until slice 7 (2026-10-04). A glob over
# `src/` takes in every file nobody's specs load, and those mutants can
# only survive. Measured at 3d2b17bb: the glob gives 286 files, where
# the e2962e7c run's linked set was 194.
#
# The entry is the runner's own (`mut_write_entry`), so the population
# is exactly what a mutant's build compiles. The file sets were made
# this way by hand on lenovo-server for the e2962e7c baseline (note
# 729), and this script is that procedure written down so the next run
# can be reproduced from the repository.
#
# Each shard's tool runs in that shard's dev shell, the one run.sh's
# builds use. Sorted with LC_ALL=C, so two boxes give the same bytes.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/lib.sh"
W="$(cd "${1:?worktree}" && pwd)" || exit 2
OUT="${2:?out dir}"
mkdir -p "$OUT" && OUT="$(cd "$OUT" && pwd)" || exit 2
export LC_ALL=C

# Crystal writes its cache wherever CRYSTAL_CACHE_DIR says; a private one
# keeps this from sharing a cache with a running mutation run.
export CRYSTAL_CACHE_DIR="$OUT/crystal-cache"
mkdir -p "$CRYSTAL_CACHE_DIR"

for s in backend ui; do
  case $s in backend) flake="$W" ;; ui) flake="$W#ui" ;; esac
  mut_write_entry "$W/$s" || exit $?
  sed -n 's|^require "\./\(.*\)"$|spec/\1|p' "$W/$s/spec/__mut_entry.cr" | sort > "$OUT/entry-$s.txt"
  ( cd "$W/$s" && nix develop "$flake" -c crystal tool dependencies -f flat spec/__mut_entry.cr ) \
    > "$OUT/deps-$s.txt" 2> "$OUT/deps-$s.err"
  rc=$?
  rm -f "$W/$s/spec/__mut_entry.cr"
  if [ "$rc" -ne 0 ]; then
    echo "population: REFUSING -- crystal tool dependencies failed for $s (exit $rc)." >&2
    echo "  A partial graph is printed before the failure, and a short population" >&2
    echo "  reads as a smaller tree, so nothing is written from it." >&2
    tail -5 "$OUT/deps-$s.err" | sed 's/^/    /' >&2
    exit 3
  fi
  # `-f flat` lists what the entry requires, not the entry itself, so
  # every spec the entry names must be in the graph. One missing means
  # the graph is not of this entry, whatever exit status came with it.
  missing="$(sort -u "$OUT/deps-$s.txt" | comm -23 "$OUT/entry-$s.txt" -)"
  if [ -n "$missing" ]; then
    echo "population: REFUSING -- the $s graph lacks $(printf '%s\n' "$missing" | wc -l) spec(s) its entry requires:" >&2
    printf '%s\n' "$missing" | head -5 | sed 's/^/    /' >&2
    exit 3
  fi
done

grep '^src/' "$OUT/deps-backend.txt" | sed 's|^|backend/|' | sort -u > "$OUT/pop-backend.txt"
grep '^src/' "$OUT/deps-ui.txt" | sed 's|^|ui/|' | sort -u > "$OUT/pop-ui-all.txt"
grep -E '/app[^/]*\.cr$' "$OUT/pop-ui-all.txt" > "$OUT/pop-ui-app.txt"
grep -vE '/app[^/]*\.cr$' "$OUT/pop-ui-all.txt" > "$OUT/pop-ui.txt"

for f in pop-backend pop-ui; do
  [ -s "$OUT/$f.txt" ] || { echo "population: REFUSING -- $f.txt is empty." >&2; exit 3; }
done
echo "population at $(git -C "$W" rev-parse --short HEAD): backend $(wc -l < "$OUT/pop-backend.txt"), ui $(wc -l < "$OUT/pop-ui.txt") in scope, ui app*.cr $(wc -l < "$OUT/pop-ui-app.txt") excluded"
