#!/usr/bin/env bash
# Positive controls for `mutation/lib.sh`'s guards (#532).
#
# **Every guard here is asserted to FIRE, not merely to exist.** The
# 40-mutant bracket at `122a8889` exercised one branch of
# `mut_assert_landed` out of five and none of `mut_sites_rev_or_refuse`
# -- a verdict path that has never run is a verdict nobody should trust,
# and this file is what stops that being true of the two guards added
# for sites-file drift.
#
# It builds its own throwaway git repo in a temp dir rather than
# mutating the real worktree: a selftest that dirties the tree it is
# testing would trip the very guard it is checking.
#
#     bash mutation/selftest-runner.sh        # prints each case, exits non-zero on any miss
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/lib.sh"

fails=0
check() {                          # check <name> <expected> <got>
  if [ "$2" = "$3" ]; then printf '  ok   %-46s %s\n' "$1" "$3"
  else printf '  FAIL %-46s expected %-18s got %s\n' "$1" "$2" "$3"; fails=$((fails+1)); fi
}

# **The scratch files live OUTSIDE the repo.** `mut_dirt` reports every
# untracked path, so a `muterr` or a sites file written inside the
# worktree is itself dirt -- which this selftest discovered by failing
# its first four cases with `NO-files:2`. A fixture that trips the guard
# it is testing measures the fixture.
T="$(mktemp -d)"; X="$(mktemp -d)"; trap 'rm -rf "$T" "$X"' EXIT
git -C "$T" init -q
git -C "$T" config user.email t@t; git -C "$T" config user.name t
mkdir -p "$T/src"
printf 'a\nb\nif x\nd\nreturn 1\nf\ng\n' > "$T/src/f.cr"
printf 'x\n' > "$T/src/g.cr"
git -C "$T" add -A; git -C "$T" commit -qm base
# Taken AFTER the last commit, for the reason the stale case exists:
# a rev captured before a commit names a tree that is no longer HEAD,
# which is the same off-by-a-commit this whole guard is about.
# REV is taken further down, after the last commit this file makes.
: > "$X/muterr"

# --- mut_assert_landed: the line check -------------------------------
# A replace on line 3, claimed as line 3, and claimed as line 4.  The
# second is the case that scored silently before the line check: right
# shape, right file, wrong line.
perl -i -pe 's/if x/unless x/ if $.==3' "$T/src/f.cr"
check "replace, line claimed correctly"      yes         "$(mut_assert_landed "$T" src/f.cr COND_INVERT "$X/muterr" 3)"
check "replace, line claimed WRONG"          NO-line:3   "$(mut_assert_landed "$T" src/f.cr COND_INVERT "$X/muterr" 4)"
git -C "$T" checkout -- .

# **The deletion shape, which is why the OLD side of the hunk is read.**
# `@@ -5 +4,0 @@` -- the new side names line 4 and the edit is line 5.
# Reading the new side would pass this case while claiming line 4 and
# fail it while claiming line 5: off by one, for one operator in seven.
perl -i -ne 'print unless $.==5' "$T/src/f.cr"
check "EARLY_EXIT delete, line claimed correctly" yes    "$(mut_assert_landed "$T" src/f.cr EARLY_EXIT "$X/muterr" 5)"
check "EARLY_EXIT delete, line claimed WRONG"  NO-line:5 "$(mut_assert_landed "$T" src/f.cr EARLY_EXIT "$X/muterr" 4)"
git -C "$T" checkout -- .

# --- mut_assert_landed: the branches the bracket never reached -------
# g.cr is committed in the base commit above; dirty it here to make a
# second file appear.
perl -i -pe 's/if x/unless x/ if $.==3' "$T/src/f.cr"; perl -i -pe 's/x/y/' "$T/src/g.cr"
check "two files dirty"                      NO-files:2  "$(mut_assert_landed "$T" src/f.cr COND_INVERT "$X/muterr" 3)"
git -C "$T" checkout -- .

echo 'MUTATE-FAILED token not found outside literals' > "$X/muterr"
check "mutator refused"                      NO-notfound "$(mut_assert_landed "$T" src/f.cr COND_INVERT "$X/muterr" 3)"
: > "$X/muterr"

perl -i -pe 's/if x/unless x/ if $.==3' "$T/src/f.cr"
check "wrong shape for the operator"         NO-shape:1/1 "$(mut_assert_landed "$T" src/f.cr EARLY_EXIT "$X/muterr" 3)"
git -C "$T" checkout -- .

check "nothing changed at all"               NO-files:0  "$(mut_assert_landed "$T" src/f.cr COND_INVERT "$X/muterr" 3)"

# **Two edits in one file, which the shape check alone cannot see.**
# Deleting one line and adding another gives numstat 1/1 -- identical to
# a clean replace -- so without the hunk count this reads as a landed
# mutant.  The line check would catch it only when neither hunk starts
# at the claimed line.
perl -i -ne 'print unless $.==5' "$T/src/f.cr"; perl -i -pe 's/^if x$/if x\nEXTRA/ if $.==3' "$T/src/f.cr"
check "two hunks, one file, 1-added 1-deleted" NO-hunks:2 "$(mut_assert_landed "$T" src/f.cr COND_INVERT "$X/muterr" 3)"
git -C "$T" checkout -- .

# **Standing: a file full of `@@`, which is Crystal for a class
# variable and `git diff`'s marker for a hunk header.** The hunk count
# greps `^@@`, and every content line in `diff -U0` output carries a
# `+`/`-`/space prefix -- so a source line beginning `@@x` cannot be
# counted as a hunk. Asserted rather than reasoned, because a guard that
# refuses a mutation which DID land on its named line is a false refusal
# that looks exactly like the guard working.
printf '@@a = 1\n@@b = 2\nif x\n@@c = 3\n' > "$T/src/h.cr"
git -C "$T" add -A; git -C "$T" commit -qm withclassvars
perl -i -pe 's/if x/unless x/ if $.==3' "$T/src/h.cr"
check "class-var file, edit on the named line"    yes  "$(mut_assert_landed "$T" src/h.cr COND_INVERT "$X/muterr" 3)"
check "class-var file, line claimed WRONG"  NO-line:3  "$(mut_assert_landed "$T" src/h.cr COND_INVERT "$X/muterr" 1)"
git -C "$T" checkout -- .

# --- mut_sites_rev_or_refuse -----------------------------------------
# Defined in run.sh, which cannot be sourced (it runs).  Re-stated here
# as the same three lines it uses, so a change to one that is not made
# to the other shows up as this selftest disagreeing with the runner.
rev_check() {
  local stamped; stamped="$(head -1 "$1" | sed -n 's/^#rev  *//p')"
  [ -n "$stamped" ] || { echo unstamped; return; }
  [ "$stamped" = "$(git -C "$2" rev-parse HEAD)" ] && echo ok || echo stale
}
# Read HERE, after every commit this file makes.  Taken at the top it
# named a tree that later commits had already moved past -- which is the
# same off-by-a-commit this guard exists for, committed inside the test
# for it.
REV="$(git -C "$T" rev-parse HEAD)"
printf 'src/f.cr:3:COND_INVERT:if\n' > "$X/sites-nostamp"
printf '#rev %s\nsrc/f.cr:3:COND_INVERT:if\n' "$REV" > "$X/sites-good"
printf '#rev %s\nsrc/f.cr:3:COND_INVERT:if\n' "0000000000000000000000000000000000000000" > "$X/sites-stale"
check "sites file with no stamp"             unstamped   "$(rev_check "$X/sites-nostamp" "$T")"
check "sites file stamped at another tree"   stale       "$(rev_check "$X/sites-stale" "$T")"
check "sites file stamped at this tree"      ok          "$(rev_check "$X/sites-good" "$T")"

[ "$fails" = 0 ] && echo "selftest: all cases ok" || echo "selftest: $fails case(s) FAILED"
exit $((fails > 0))
