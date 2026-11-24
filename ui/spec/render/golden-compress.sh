#!/usr/bin/env bash
# The one command line a golden PNG is stored with (plan 1716, GOLDZIP-1).
#
#   golden-compress.sh compress FILE...   recompress each file in place
#   golden-compress.sh check DIR...       list every PNG under DIR that
#                                         the command would still shrink;
#                                         exit 1 if there is one
#
# raylib's screenshot export writes PNGs with weak compression, and a
# golden is rewritten whole every time it is re-recorded, so the weak
# bytes are what history keeps. `oxipng -o 4 --strip safe` stores the
# same pixels in about half the bytes. It is lossless: `--strip safe`
# drops only chunks that do not change how the image decodes, and the
# harness compares decoded pixels (diff-pixels.sh), never file bytes.
#
# Every recorder calls this one script, so every machine writes the same
# bytes: the output is deterministic and does not depend on the thread
# count (measured, oxipng 10.1.1: -t 1 and the default give the same
# file). `box-goldens.sh` copies a frame back only when its bytes differ
# from the golden already in the tree, so a recording that skipped this
# would report every golden changed.
#
# `check` skips any path with a `fixtures` directory in it. Fixtures are
# inputs: `realdisplay/card-image-open.sh` compares them with `cmp -s`,
# and notebooks attach them as test data, so their bytes never change.
set -uo pipefail

# The command line. Change it here, and the guard and every recorder
# move together.
OXIPNG_ARGS=(-q -o 4 --strip safe)

mode="${1:-}"
[ "$#" -ge 1 ] && shift

command -v oxipng >/dev/null || {
  echo "golden-compress: oxipng is not on PATH; the flake's renderDeps pin it" >&2
  exit 2
}

case "$mode" in
  compress)
    [ "$#" -ge 1 ] || { echo "golden-compress: compress needs a file" >&2; exit 2; }
    for f in "$@"; do
      [ -f "$f" ] || { echo "golden-compress: no such file: $f" >&2; exit 2; }
      oxipng "${OXIPNG_ARGS[@]}" "$f" || { echo "golden-compress: oxipng failed on $f" >&2; exit 2; }
    done
    ;;
  check-one)
    # One file; run by `check` under xargs. Prints the path and the bytes
    # it would save when oxipng can still make it smaller. oxipng writes
    # an output file even when nothing is saved, so the sizes decide.
    f="$1"
    tmp="$(mktemp)"; rm -f "$tmp"
    # One thread per file: the jobs already run side by side, and the bytes
    # do not depend on the thread count.
    if ! oxipng "${OXIPNG_ARGS[@]}" -t 1 --out "$tmp" "$f"; then
      echo "ERROR $f: oxipng could not read it"
      exit 3
    fi
    before="$(stat -c %s "$f")"; after="$(stat -c %s "$tmp")"
    rm -f "$tmp"
    # A line per file on stderr when asked, so a long run in a sandbox
    # that kills silent builds is seen to be alive.
    [ -n "${GOLDEN_COMPRESS_VERBOSE:-}" ] && echo "ok $f" >&2
    [ "$after" -lt "$before" ] && echo "SHRINKS $f $before -> $after"
    exit 0
    ;;
  check)
    [ "$#" -ge 1 ] || { echo "golden-compress: check needs a directory" >&2; exit 2; }
    self="$(readlink -f "$0")"
    list="$(mktemp)"
    # Ask for the PNGs by what they are, not by what the directory is
    # called: a new golden directory is covered the day it is added.
    find "$@" -type f -name '*.png' -not -path '*/fixtures/*' | LC_ALL=C sort > "$list"
    total="$(grep -c . "$list")"
    [ "$total" -gt 0 ] || { echo "golden-compress: check found no PNG under $* -- a check over nothing passes everything" >&2; rm -f "$list"; exit 2; }
    out="$(mktemp)"
    jobs="${GOLDEN_COMPRESS_JOBS:-${NIX_BUILD_CORES:-$(nproc)}}"
    [ "$jobs" -ge 1 ] 2>/dev/null || jobs=1
    xargs -a "$list" -P "$jobs" -n 1 bash "$self" check-one > "$out"
    rc=$?
    bad="$(grep -c -E '^(SHRINKS|ERROR) ' "$out")"
    if [ "$rc" -ne 0 ] && [ "$bad" -eq 0 ]; then
      echo "golden-compress: the check itself failed (xargs exit $rc), not a golden"; rm -f "$list" "$out"; exit 2
    fi
    echo "golden-compress: checked $total PNG(s); $bad not stored as oxipng would store them"
    if [ "$bad" -gt 0 ]; then
      sort "$out" | head -20
      [ "$bad" -gt 20 ] && echo "  ... and $((bad - 20)) more"
      echo "  Fix: bash ui/spec/render/golden-compress.sh compress <the files above>"
      rm -f "$list" "$out"
      exit 1
    fi
    rm -f "$list" "$out"
    ;;
  *)
    echo "usage: golden-compress.sh compress FILE... | check DIR..." >&2
    exit 2
    ;;
esac
