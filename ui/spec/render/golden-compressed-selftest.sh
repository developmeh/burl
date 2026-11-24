#!/usr/bin/env bash
# The golden-compressed check, shown red and green (plan 1716, GOLDZIP-1).
#
#   golden-compressed-selftest.sh <golden-compress.sh>
#
# A check that only ever passes is not known to be able to fail. Each
# case builds its own PNGs with magick, so re-recording the corpus
# cannot change what this asserts, and each says which way it must go:
#
#   raw         a PNG magick wrote, which oxipng can still shrink: RED
#   compressed  the same file after `compress`: GREEN, with the same pixels
#   fixture     a raw PNG under fixtures/: GREEN, because fixtures are inputs
#   empty       a directory with no PNG: REFUSED, not passed
#
# `compress` is checked for losslessness on every case that uses it: the
# decoded RGBA bytes before and after must be identical.
set -uo pipefail
script="${1:?usage: golden-compressed-selftest.sh <golden-compress.sh>}"
command -v magick >/dev/null || { echo "golden-compressed-selftest: magick is not on PATH" >&2; exit 2; }
command -v oxipng >/dev/null || { echo "golden-compressed-selftest: oxipng is not on PATH" >&2; exit 2; }
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
failures=0
fail() { echo "FAIL case $1: $2"; failures=$((failures + 1)); }
pixels() { magick "$1" -alpha on -depth 8 rgba:- | sha256sum | cut -d' ' -f1; }

# A frame with flat areas, a gradient and an opaque alpha: what a golden
# looks like, and what raylib's writer stores wastefully.
mkraw() { magick -size 160x90 gradient:'#203040-#a0b0c0' -fill '#c04030' -draw 'rectangle 10,10 80,50' -alpha on "$1"; }

mkdir -p "$work/raw/golden"
mkraw "$work/raw/golden/frame.png"
out="$(bash "$script" check "$work/raw" 2>&1)"; rc=$?
if [ "$rc" -eq 1 ] && grep -q '^SHRINKS .*frame.png' <<<"$out"; then
  echo "ok   case raw: red, naming the file"
else
  fail raw "wanted exit 1 naming frame.png; got exit $rc: $out"
fi

mkdir -p "$work/zipped/golden"
cp "$work/raw/golden/frame.png" "$work/zipped/golden/frame.png"
before="$(pixels "$work/zipped/golden/frame.png")"
bash "$script" compress "$work/zipped/golden/frame.png" || fail compressed "compress failed"
after="$(pixels "$work/zipped/golden/frame.png")"
[ "$before" = "$after" ] || fail compressed "the pixels changed ($before -> $after)"
[ "$(stat -c %s "$work/zipped/golden/frame.png")" -lt "$(stat -c %s "$work/raw/golden/frame.png")" ] \
  || fail compressed "compress did not shrink the file the guard called shrinkable"
out="$(bash "$script" check "$work/zipped" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ]; then echo "ok   case compressed: green, and the pixels are unchanged"; else fail compressed "wanted exit 0; got $rc: $out"; fi

mkdir -p "$work/fix/fixtures" "$work/fix/golden"
mkraw "$work/fix/fixtures/input.png"
cp "$work/zipped/golden/frame.png" "$work/fix/golden/frame.png"
out="$(bash "$script" check "$work/fix" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ]; then echo "ok   case fixture: a raw fixture is not the guard's business"; else fail fixture "wanted exit 0; got $rc: $out"; fi

mkdir -p "$work/empty/golden"
out="$(bash "$script" check "$work/empty" 2>&1)"; rc=$?
if [ "$rc" -eq 2 ] && grep -q 'found no PNG' <<<"$out"; then echo "ok   case empty: refused, not passed"; else fail empty "wanted exit 2 and 'found no PNG'; got $rc: $out"; fi

[ "$failures" -eq 0 ] && echo "golden-compressed-selftest: every case went the way it must" && exit 0
exit 1
