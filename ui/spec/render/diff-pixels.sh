#!/usr/bin/env bash
# An exact, fuzz-aware count of the pixels by which two images differ
# (#513).
#
#   diff-pixels.sh <expected> <actual> <fuzz> <mask-path>
#
# Prints the count on stdout and exits 0. Prints nothing and exits 1
# when the comparison could not happen at all -- an unreadable file --
# which the caller must distinguish from "zero pixels differ", because
# those two are the same empty answer to anyone who only reads a number.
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
set -uo pipefail

if [ "$#" -ne 4 ]; then
  echo "usage: diff-pixels.sh <expected> <actual> <fuzz> <mask-path>" >&2
  exit 2
fi

expected=$1
actual=$2
fuzz=$3
mask=$4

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
  *) exit 1 ;;
esac

[ -s "$mask" ] || exit 1

# The mask is two colours by construction, so its mean *is* the white
# fraction; `-threshold 50%` is there so that stays true if a future
# ImageMagick ever antialiases the map. Read through command
# substitution rather than a pipe, so nothing here can report a
# producer's exit status in place of the answer.
magick "$mask" -colorspace Gray -threshold 50% \
  -format '%[fx:int(mean*w*h+0.5)]' info: 2>/dev/null
