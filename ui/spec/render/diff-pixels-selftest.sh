#!/usr/bin/env bash
# Runs `diff-pixels.sh` against fixtures whose counts are known, in both
# directions (#513).
#
#   bash ui/spec/render/diff-pixels-selftest.sh <path-to-diff-pixels.sh>
#
# ## Why the counter needs its own check
#
# `region-check-selftest.sh` argues this at length for the region
# checks and the argument is the same one: **a check that has only ever
# been run against cases it passes is not known to be able to fail.**
# The render harness compared every golden for the life of the suite
# and reported a number nobody ever verified against a known count. It
# was wrong the whole time.
#
# So every case here is paired. The green ones prove the counter can say
# "no difference"; the red ones prove it can say "one pixel". A run that
# only ever saw one kind would prove neither.
#
# ## The case this file exists for
#
# `one_pixel` is a single red pixel on a committed golden. Under
# `-metric AE` the harness saw `0.490196`, truncated it to `0`, and
# compared it against `MAX_DIFF_PIXELS=0` -- so **that fixture passed a
# suite whose contract is that no pixel may change.** It is asserted
# here at 1, and the old expression is run beside it and required to
# disagree, so the difference between the two is demonstrated rather
# than argued.
#
# ## And the case that stops this being "the gate got stricter"
#
# `sub_fuzz` changes five hundred pixels by two units inside a uniform
# region -- a real difference that `FUZZ=1%` deliberately absorbs. It
# must count **0**. Without it, a counter that simply thresholded the
# difference would look correct on every other row here while having
# quietly set `FUZZ` to zero, which would need every golden re-checked
# for drift it currently hides. That is a decision, not a side effect.
set -uo pipefail

diff_pixels=${1:?usage: diff-pixels-selftest.sh <path-to-diff-pixels.sh>}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

failures=0

# A synthetic base rather than a committed golden: this check must not
# depend on the corpus, or re-recording a golden would change what it
# asserts. Uniform, so every fixture below differs from it by exactly
# the amount it says and nothing else.
magick -size 200x100 xc:'srgb(245,245,245)' "$work/base.png"

# One pixel, flipped to a colour nowhere near the background.
magick "$work/base.png" -fill red -draw 'point 10,10' "$work/one.png"
# Two of them, because 1 and 2 both truncated to zero and a counter that
# rounded rather than truncated would separate them.
magick "$work/base.png" -fill red -draw 'point 10,10' -fill red \
  -draw 'point 11,10' "$work/two.png"
# 500 pixels, two units darker on one channel: inside `FUZZ=1%`.
magick "$work/base.png" -fill 'srgb(243,245,245)' \
  -draw 'rectangle 20,20 69,29' "$work/sub_fuzz.png"
# The same 500 pixels, ten units darker: outside it.
magick "$work/base.png" -fill 'srgb(235,245,245)' \
  -draw 'rectangle 20,20 69,29' "$work/above_fuzz.png"

expect() {
  local label=$1 want=$2 actual_img=$3
  local got
  got=$(bash "$diff_pixels" "$work/base.png" "$actual_img" 1% "$work/mask.png")
  if [ "$got" = "$want" ]; then
    echo "ok   $label -> $got"
  else
    echo "FAIL $label -> expected $want, got '$got'"
    failures=$((failures + 1))
  fi
}

echo "--- the counter answers with the true count ---"
expect identical   0   "$work/base.png"
expect one_pixel   1   "$work/one.png"
expect two_pixels  2   "$work/two.png"
expect above_fuzz  500 "$work/above_fuzz.png"

echo "--- ...and still absorbs what FUZZ absorbs ---"
expect sub_fuzz    0   "$work/sub_fuzz.png"

# The demonstration, rather than the claim. This is the expression the
# harness used before #513, run here on the same fixture: it must report
# a value that truncates to zero, which is what let a changed pixel
# through. If a future ImageMagick makes `AE` a real count this assertion
# fails -- correctly, because the reason for this whole file would have
# gone away and somebody should be told rather than left with a
# now-pointless indirection.
echo "--- and the old expression really did miss it ---"
old=$(magick compare -metric AE -fuzz 1% "$work/base.png" "$work/one.png" \
  null: 2>&1)
old_truncated=${old%%[!0-9]*}
if [ "$old_truncated" = "0" ]; then
  echo "ok   one_pixel under -metric AE -> '$old' truncates to 0 (the hole)"
else
  echo "FAIL one_pixel under -metric AE -> '$old' truncated to '$old_truncated'," \
       "expected 0; AE may have become a real count, making #513 moot"
  failures=$((failures + 1))
fi

# An unreadable input is not zero differences, and a caller that cannot
# tell those apart reports a clean frame for a missing one.
echo "--- and a comparison that could not happen is not a zero ---"
if bash "$diff_pixels" "$work/base.png" "$work/does-not-exist.png" 1% \
     "$work/mask.png" >/dev/null 2>&1; then
  echo "FAIL unreadable input -> exited 0, must exit nonzero"
  failures=$((failures + 1))
else
  echo "ok   unreadable input -> nonzero exit, no count printed"
fi

if [ "$failures" -ne 0 ]; then
  echo "diff-pixels selftest: $failures failure(s)"
  exit 1
fi
echo "diff-pixels selftest: ok"
