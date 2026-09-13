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
  got=$(bash "$diff_pixels" "$work/base.png" "$actual_img" 1%)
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
     >/dev/null 2>&1; then
  echo "FAIL unreadable input -> exited 0, must exit nonzero"
  failures=$((failures + 1))
else
  echo "ok   unreadable input -> nonzero exit, no count printed"
fi

# ## The case #547 exists for: whose pixels is this count about?
#
# The count is read off a mask, so it is a property of whatever is in
# that file when it is read. Before #547 the mask path came in as a
# fourth argument and `harness.sh` passed one path for all 421
# scenarios, defended on the grounds that the loop is sequential and
# reads the file straight after writing it. Sequential is true and was
# never the question.
#
# The trigger is reproduced here rather than waited for. Handed a mask
# it cannot open, `magick compare` prints its metric anyway and exits 2 --
#
#     0 (0)compare: unable to open image 'mask.png': Permission denied
#
# -- so the "did it print a number" gate passes, `[ -s ]` finds the
# file that was already there, and the *previous* pair's count is
# reported under this pair's name. A read-only file makes that happen on
# demand; in the run that produced #547 the write failed on its own,
# which is why it took 421 scenarios and not a fixture to find.
#
# Both directions are asserted, because they cost the reader differently
# and only one of them is loud. **A false FAIL sends somebody hunting a
# regression that is not there; a false PASS ships.**
echo "--- #547: a count must come from a mask THIS comparison wrote ---"

# The pre-#547 script, reduced to the three lines that decided a
# verdict. Run beside the current one for the same reason the `-metric
# AE` case above runs the old expression: the difference between them is
# then demonstrated rather than argued.
old_shape() {
  local expected=$1 actual=$2 fuzz=$3 mask=$4 ae
  ae=$(magick compare -metric AE -fuzz "$fuzz" \
    -highlight-color white -lowlight-color black \
    "$expected" "$actual" "$mask" 2>&1)
  case "$ae" in
    [0-9]*) ;;
    *) return 1 ;;
  esac
  [ -s "$mask" ] || return 1
  magick "$mask" -colorspace Gray -threshold 50% \
    -format '%[fx:int(mean*w*h+0.5)]' info: 2>/dev/null
}

# A mask left behind by a comparison that found 500 pixels, made
# unwritable so the next comparison cannot replace it.
stale=$work/stale
mkdir -p "$stale"
magick -size 200x100 xc:black -fill white -draw 'rectangle 20,20 69,29' \
  "$stale/busy.png"
chmod 0444 "$stale/busy.png"
# And one left behind by a comparison that found nothing.
magick -size 200x100 xc:black "$stale/quiet.png"
chmod 0444 "$stale/quiet.png"

got=$(old_shape "$work/base.png" "$work/base.png" 1% "$stale/busy.png")
if [ "$got" = "500" ]; then
  echo "ok   pre-#547 shape -> '$got' for an image compared with itself (the false FAIL)"
else
  echo "FAIL the #547 trigger no longer reproduces: pre-#547 shape gave" \
       "'$got', expected 500. Either compare stopped printing a metric" \
       "when it cannot write the mask, or it stopped exiting before the" \
       "write -- in which case this file's #547 case is moot and" \
       "somebody should be told rather than left with a dead fixture."
  failures=$((failures + 1))
fi

got=$(old_shape "$work/base.png" "$work/above_fuzz.png" 1% "$stale/quiet.png")
if [ "$got" = "0" ]; then
  echo "ok   pre-#547 shape -> '$got' for 500 pixels that really moved (the false PASS)"
else
  echo "FAIL the #547 trigger no longer reproduces in the silent direction:" \
       "pre-#547 shape gave '$got', expected 0"
  failures=$((failures + 1))
fi

# The current script against the identical fixtures. There is no
# argument to hand it a stale mask through, which is the fix: it writes
# into a `mktemp -d` of its own, so `[ -s ]` on that file proves this
# comparison wrote it rather than proving some file exists.
got=$(bash "$diff_pixels" "$work/base.png" "$work/base.png" 1%)
if [ "$got" = "0" ]; then
  echo "ok   current -> '$got' for an image compared with itself"
else
  echo "FAIL current -> '$got' for an image compared with itself, expected 0"
  failures=$((failures + 1))
fi

got=$(bash "$diff_pixels" "$work/base.png" "$work/above_fuzz.png" 1%)
if [ "$got" = "500" ]; then
  echo "ok   current -> '$got' for 500 pixels that really moved"
else
  echo "FAIL current -> '$got' for 500 pixels that really moved, expected 500"
  failures=$((failures + 1))
fi

# Structural, and the reason the two rows above stay true: a call site
# that still remembers the old signature must fail rather than quietly
# comparing into a path this script does not read. Without this, the
# fourth argument comes back the first time somebody copies an old call.
if bash "$diff_pixels" "$work/base.png" "$work/base.png" 1% \
     "$stale/busy.png" >/dev/null 2>&1; then
  echo "FAIL a fourth argument was accepted -- the mask path is private (#547)"
  failures=$((failures + 1))
else
  echo "ok   a fourth argument is refused, so no caller can supply a mask"
fi

# The guard has a second failure mode and it is invisible to every
# assertion above: refusing where it has no standing. Three well-formed
# calls, whose correct answer is a count and not a refusal -- if the
# argument check or the `[ -s ]` proof ever starts firing on these, the
# rows above still pass.
for row in "base.png 0" "one.png 1" "above_fuzz.png 500"; do
  set -- $row
  if got=$(bash "$diff_pixels" "$work/base.png" "$work/$1" 1%) \
     && [ "$got" = "$2" ]; then
    echo "ok   no-standing: $1 still answered '$got', not refused"
  else
    echo "FAIL no-standing: $1 -> '$got' (exit $?), expected a plain $2"
    failures=$((failures + 1))
  fi
done

# ## `--bbox`: where, asked of the same mask as how many
#
# The harness prints a bounding box beside the count on a failure. It
# used to take it from `-compose difference -composite -threshold 0
# -format '%@'`, which prints `0x0` for a frame whose every pixel
# changed -- `%@` trims a uniform surround, and a difference covering
# every pixel leaves nothing to bound. `0x0` therefore meant both
# "nothing differs" and "everything differs", and #547's report reads it
# as the first.
#
# `whole_frame` is the row that separates them, and it is the reason
# this section exists rather than the pretty three above it.
echo "--- --bbox says where, off the mask the count came from ---"

# Every pixel of the base, ten units darker on one channel: above FUZZ,
# and uniform, so the old expression has no border to trim against.
magick -size 200x100 xc:'srgb(235,245,245)' "$work/whole_frame.png"

expect_bbox() {
  local label=$1 want=$2 actual_img=$3
  local got
  got=$(bash "$diff_pixels" --bbox "$work/base.png" "$actual_img" 1%)
  if [ "$got" = "$want" ]; then
    echo "ok   $label -> $got"
  else
    echo "FAIL $label -> expected $want, got '$got'"
    failures=$((failures + 1))
  fi
}

expect_bbox identical    "(empty)"      "$work/base.png"
expect_bbox one_pixel    "1x1+10+10"    "$work/one.png"
expect_bbox above_fuzz   "50x10+20+20"  "$work/above_fuzz.png"
expect_bbox whole_frame  "200x100+0+0"  "$work/whole_frame.png"

# An empty box is a real answer and `0x0` is not a way to say it: the
# string is what the broken expression said about the opposite case.
got=$(bash "$diff_pixels" --bbox "$work/base.png" "$work/base.png" 1%)
case "$got" in
  *0x0*)
    echo "FAIL an empty box printed '$got', which is the string that" \
         "used to mean a whole-frame change (#547)"
    failures=$((failures + 1))
    ;;
  *) echo "ok   an empty box does not print 0x0 ('$got')" ;;
esac

# The demonstration, rather than the claim -- the same shape this file
# uses for `-metric AE` above. The expression the harness printed until
# #547, on the fixture that breaks it: it must disagree with the row
# above, or the reason for `--bbox` has gone away and somebody should be
# told rather than left with a dead indirection.
echo "--- and the old expression really did call a whole frame 0x0 ---"
old_box=$(magick "$work/base.png" "$work/whole_frame.png" -compose difference \
  -composite -threshold 0 -format '%@' info: 2>/dev/null)
case "$old_box" in
  0x0*)
    echo "ok   pre-#547 bbox -> '$old_box' for 20000 pixels that all changed"
    ;;
  *)
    echo "FAIL pre-#547 bbox -> '$old_box', expected a 0x0 box;" \
         "ImageMagick may have changed what %@ trims against, in which" \
         "case --bbox's border correction needs re-deriving"
    failures=$((failures + 1))
    ;;
esac

# And the blind spot that rules out the consistency check #547 asks for:
# a count above zero beside a `0x0` box is not a signature of this bug,
# because a legitimate alpha-only change produces it too. Asserted here
# so that anyone tempted to add the refusal meets the counterexample.
echo "--- and a count above zero beside a 0x0 box is not proof of anything ---"
magick "$work/base.png" -alpha on -channel A -evaluate set 50% "$work/alpha.png"
alpha_count=$(bash "$diff_pixels" "$work/base.png" "$work/alpha.png" 1%)
alpha_old_box=$(magick "$work/base.png" "$work/alpha.png" -compose difference \
  -composite -threshold 0 -format '%@' info: 2>/dev/null)
if [ "$alpha_count" -gt 0 ] 2>/dev/null && [ "${alpha_old_box#0x0}" != "$alpha_old_box" ]; then
  echo "ok   an alpha-only change counts $alpha_count and the old expression" \
       "still says '$alpha_old_box' -- so refusing on that pair would refuse" \
       "a real finding"
else
  echo "FAIL the alpha counterexample stopped reproducing: count" \
       "'$alpha_count', old box '$alpha_old_box'"
  failures=$((failures + 1))
fi

if [ "$failures" -ne 0 ]; then
  echo "diff-pixels selftest: $failures failure(s)"
  exit 1
fi
echo "diff-pixels selftest: ok"
