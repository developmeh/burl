#!/usr/bin/env bash
# An exact, fuzz-aware count of the pixels by which two images differ
# (#513).
#
#   diff-pixels.sh <expected> <actual> <fuzz>
#
# Prints the count on stdout and exits 0. Prints nothing, says why on
# stderr and exits 1 when the comparison could not happen at all -- an
# unreadable file, or a mask this invocation did not write -- which the
# caller must distinguish from "zero pixels differ", because those two
# are the same empty answer to anyone who only reads a number.
#
# ## The mask is private to this process, and that is all of #547
#
# The count is read *off the mask*, so it is a property of whatever is
# in that file at the moment it is read rather than of the pair just
# compared. Until #547 the mask path was a fourth argument and
# `harness.sh` passed one path -- `$OUT_DIR/.diff-mask.png` -- for all
# 421 scenarios, justified on the grounds that the loop is sequential
# and reads the file immediately after writing it. Sequential is true
# and was never the question. **The question is whether this invocation
# wrote the file it is about to count, and a shared path cannot answer
# it.**
#
# Measured, not inferred. Handed a mask it cannot write, `magick
# compare` prints its metric anyway and exits 2:
#
#     $ magick compare -metric AE -fuzz 1% -highlight-color white \
#         -lowlight-color black base.png base.png read-only-mask.png
#     0 (0)compare: unable to open image 'read-only-mask.png': Permission
#     denied @ error/blob.c/OpenBlob/3635.
#
# That string starts with a digit, so the "did it print a number" gate
# below passes; `[ -s "$mask" ]` then finds the *previous* scenario's
# file and the previous pair's count is reported under this pair's name.
# Two identical images, 500 pixels reported. It is #547's smoking gun
# reproduced on demand: a count of 1164 printed beside a difference
# bounding box of `0x0`, which is the box of a pair that does not
# differ at all. `diff-pixels-selftest.sh` runs that fixture against the
# old shape and requires it to be wrong.
#
# A per-scenario name -- the fix as filed -- closes one scenario reading
# another's and does not close the class:
#
#   - `nix run .#verify-render -- <dir>` reuses its output directory
#     across runs, so scenario X reads scenario X's mask from the
#     *previous* run, which a name cannot tell apart from its own.
#   - No name makes the stale file removable. `rm -f` before the compare
#     fails exactly when the write does, for the same reason.
#
# So the path stops being a parameter. The mask goes in a `mktemp -d`
# this process creates and removes, which no other scenario, run,
# worktree or concurrent check can reach -- and `[ -s ]` on it is then a
# proof of authorship rather than a proof that some file exists. A
# caller passing a fourth argument is refused rather than ignored, so a
# call site that still remembers the old signature fails loudly instead
# of silently comparing into a path nothing reads.
#
# ## Why this is not `-metric AE`
#
# The harness asked `magick compare -metric AE` for this number for the
# life of the suite, and `AE` is documented as an absolute error *count*.
# On burl's `srgba` frames it is not one. Above the fuzz gate it returns
#
#     N x mean(|delta| over R,G,B,A) / 255
#
# -- confirmed against measurement to six significant figures across
# four amplitudes and ten extents -- which is a real number scaled by how
# far apart the two colours are. The caller then truncated it toward
# zero, so a difference small in extent, or small in amplitude, arrived
# as `0` and never tripped `-gt "$MAX_DIFF_PIXELS"`.
#
# Measured on a committed golden, against counts established
# independently by thresholded difference:
#
#   | change                  | true | AE       | harness saw |
#   |-------------------------|------|----------|-------------|
#   | 1 px red                |    1 | 0.490196 | 0  PASSED   |
#   | 2 px red                |    2 | 0.980392 | 0  PASSED   |
#   | 500 px, 10 units        |  500 | 4.90196  | 4           |
#
# The first two rows are a verdict hole in a suite whose whole contract
# is `MAX_DIFF_PIXELS=0`. The third is the diagnostic one: the harness
# printed "4 pixel(s) differ" about five hundred of them, and the
# comment beside that line asks the reader to judge *extent* from it.
#
# The undercount factor is not a constant -- it scales with colour
# distance -- so the instrument was least trustworthy exactly where a
# regression is hardest to see by eye.
#
# ## And why it is still fuzz-aware
#
# `-highlight-color white -lowlight-color black` makes `compare` write
# the same per-pixel map it already writes, in two colours instead of an
# overlay. That map honours `-fuzz`, so counting white pixels off it
# counts *the pixels compare itself considered different* -- which is
# the number the harness always meant to print.
#
# This matters more than it sounds. A plain thresholded difference would
# also be exact and would silently adopt `FUZZ=0`, counting the
# sub-threshold drift the suite deliberately absorbs today; measured, it
# reports 500 for a change `FUZZ=1%` is there to ignore. Moving `FUZZ` is
# a decision that requires re-checking every golden for the drift it
# currently hides, and it is not this script's to take.
#
#   | change                         | this script | correct |
#   |--------------------------------|-------------|---------|
#   | 1 px red                       |           1 | yes     |
#   | 2 px red                       |           2 | yes     |
#   | 500 px, 2 units (inside fuzz)  |           0 | yes     |
#   | 500 px, 10 units (above fuzz)  |         500 | yes     |
#
# `diff-pixels-selftest.sh` asserts those four rows, in both directions,
# against fixtures it builds itself.
#
# ## `--bbox`: the same mask, asked where rather than how many
#
# The harness prints a bounding box beside the count when a golden
# fails, and it used to take that box from a separate expression --
# `-compose difference -composite -threshold 0 -format '%@'`. Two things
# are wrong with that, both measured:
#
#   - **`%@` trims a uniform surround, and the changed pixels can BE
#     the surround.** When they reach and fill the frame's edges, what
#     is left to bound is the unchanged interior, and that is what gets
#     printed. Measured three ways: an all-white mask (every pixel
#     differed) bounds nothing and gives `0x0+200+100`; a real 800x450
#     golden with 359933 of 360000 pixels changed gives `179x248+431+8`,
#     which is the box of the 67 that did NOT change; and a one-pixel
#     frame border, 2496 pixels changed, gives `796x447+2+2` -- the
#     whole interior, when only the edge moved. A change confined to the
#     middle still trims correctly, which is why this went unnoticed:
#     the exact rule ImageMagick uses to pick what to trim was not
#     pinned down here, only the cases above.
#   - **`-compose difference` cannot see alpha.** Two frames differing
#     only in alpha count 20000 of 20000 and print `0x0` as well. No
#     committed golden is translucent today, so this one is a trap for
#     whoever adds the first one rather than a live defect.
#
# `0x0` was then read, in #547's own report, as proof that no pixel
# differed. It is not: it is what the box says when nothing differs AND
# what it says when everything does. The `179x248+431+8` case is worse
# still, because it is not obviously degenerate -- it points a reader at
# a region, and the region it points at is the one that was fine.
#
# So the box comes off this script's mask, which is fuzz-aware and
# alpha-aware because `compare` wrote it, with one pixel of black border
# added so the trim has something to bite on in the total case. The
# offsets come back one too large and are corrected before printing. An
# empty box prints `(empty)` rather than `0x0`, because the string that
# meant two opposite things is the whole of this section.
#
#   | pair                          | --bbox         |
#   |-------------------------------|----------------|
#   | identical                     | (empty)        |
#   | one pixel at 10,10            | 1x1+10+10      |
#   | 50x10 rectangle at 20,20      | 50x10+20+20    |
#   | every pixel, 200x100          | 200x100+0+0    |
#
# `diff-pixels-selftest.sh` asserts those four rows and runs the old `%@`
# expression beside the total one, which must disagree.
set -uo pipefail

bbox_mode=0
if [ "${1:-}" = "--bbox" ]; then
  bbox_mode=1
  shift
fi

if [ "$#" -ne 3 ]; then
  echo "usage: diff-pixels.sh [--bbox] <expected> <actual> <fuzz>" >&2
  echo "  (the mask path was a fourth argument until #547; it is now" \
    "private to this process -- see the header)" >&2
  exit 2
fi

expected=$1
actual=$2
fuzz=$3

# Private, empty, and ours: the two facts the `[ -s ]` proof below rests
# on. `mktemp -d` failing is a refusal rather than a fallback to a shared
# path, because a fallback is how #547 was written in the first place.
work=$(mktemp -d) || {
  echo "diff-pixels: could not create a private directory for the mask" >&2
  exit 1
}
trap 'rm -rf "$work"' EXIT
mask="$work/mask.png"

# `compare` exits nonzero whenever the images differ, so its status
# cannot separate "they differ" from "I could not read them". What does
# separate them is whether it printed a number: a real comparison starts
# its stderr with a digit, and a failure starts with `magick:`.
#
# Note this is the *only* thing the metric is still used for. Its value
# is discarded -- the count comes off the mask below.
ae=$(magick compare -metric AE -fuzz "$fuzz" \
  -highlight-color white -lowlight-color black \
  "$expected" "$actual" "$mask" 2>&1)

case "$ae" in
  [0-9]*) ;;
  *)
    echo "diff-pixels: compare read no pair of images: $ae" >&2
    exit 1
    ;;
esac

# `$work` was empty a moment ago and nothing else can write to it, so
# this is not "a mask is present" -- it is "this comparison wrote one".
# A metric printed while the write failed (#547) lands here and becomes
# a loud refusal, instead of counting whatever was at the path before.
if [ ! -s "$mask" ]; then
  echo "diff-pixels: compare printed '$ae' but wrote no mask;" \
    "the comparison did not happen" >&2
  exit 1
fi

if [ "$bbox_mode" = "1" ]; then
  raw=$(magick "$mask" -colorspace Gray -threshold 50% \
    -bordercolor black -border 1 -format '%@' info: 2>/dev/null)
  case "$raw" in
    0x0*)
      printf '(empty)'
      exit 0
      ;;
    *x*+*+*) ;;
    *)
      echo "diff-pixels: the mask was written but its bounding box could" \
        "not be read (got '$raw')" >&2
      exit 1
      ;;
  esac
  wh=${raw%%+*}
  rest=${raw#*+}
  x=${rest%%+*}
  y=${rest#*+}
  printf '%s+%s+%s' "$wh" "$((x - 1))" "$((y - 1))"
  exit 0
fi

# The mask is two colours by construction, so its mean *is* the white
# fraction; `-threshold 50%` is there so that stays true if a future
# ImageMagick ever antialiases the map. Read through command
# substitution rather than a pipe, so nothing here can report a
# producer's exit status in place of the answer.
count=$(magick "$mask" -colorspace Gray -threshold 50% \
  -format '%[fx:int(mean*w*h+0.5)]' info: 2>/dev/null)

# A `magick` that died halfway leaves an empty string, and an empty
# string reaching the caller is indistinguishable from a count it could
# not produce. Say which, here, where the reason is still in hand.
case "$count" in
  "" | *[!0-9]*)
    echo "diff-pixels: the mask was written but could not be counted" \
      "(got '$count')" >&2
    exit 1
    ;;
esac

printf '%s' "$count"
