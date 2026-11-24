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

# --- mut_reap_or_refuse: the guard that had never been exercised ------
#
# **This is the first case in either selftest that needs a live PROCESS
# rather than a file state**, and it is here because the guard it covers
# had neither fired on a real occurrence nor been tested in any form.
#
# The fixture is the real shape rather than a stand-in: `crystal spec`
# execs its worker from `$CRYSTAL_CACHE_DIR/crystal-run-<basename>.tmp`
# -- measured, not read off a comment -- so the fixture is a live
# process whose `exe` is exactly that path.
#
# **The assertion is that the process is GONE afterwards.** The function
# is silent on success, so there is no string to compare; what proves
# the sweep matched is that something got killed, and nothing else in
# the test kills it.
# **`bash` and not `sleep`, and the reason is a bug this case had.**
# nixpkgs' coreutils is a multi-call binary that dispatches on argv[0],
# so a copy named `crystal-run-spec.tmp` exits immediately with
# `unknown program`. The fixture never started, `kill -0` found nothing,
# and the case read that as *the guard reaped it* -- **a process that
# never ran and a process that was killed produce the same
# observation.** Caught by running the case against the unfixed guard
# and getting a pass.
CACHE="$X/cache"; mkdir -p "$CACHE"
cp "$(command -v bash)" "$CACHE/crystal-run-spec.tmp"
# Sets VICTIM rather than echoing it, and **redirects the child's
# stdout**, both for measured reasons:
#
#   * `v="$(spawn ... &)"` HANGS. Command substitution waits for the
#     pipe to close, and a background child inherits it -- so the
#     substitution blocks until that child exits, which is never for a
#     process started to be killed. Cost a five-minute timeout.
#   * the loop `sleep`s rather than spinning. A `while :; do :; done`
#     fixture is a truer model of the spinning Crystal worker and pegs
#     a core for the length of the suite; the guard reads `/proc`, not
#     CPU, so the cheap loop exercises exactly the same path.
spawn_victim() {                   # spawn_victim <binary> -> sets VICTIM
  "$1" -c 'while :; do sleep 1; done' >/dev/null 2>&1 &
  VICTIM=$!
  local i=0
  while [ $i -lt 50 ]; do
    kill -0 "$VICTIM" 2>/dev/null && return 0
    sleep 0.1; i=$((i+1))
  done
  VICTIM=""; return 1
}
# **Asserted alive before the guard runs.** Without this the whole case
# rests on an absence, and an absence is what a failed fixture also
# produces.
spawn_victim "$CACHE/crystal-run-spec.tmp" || fails=$((fails+1))
victim="$VICTIM"
check "fixture worker is running before the sweep" alive \
  "$(kill -0 "$victim" 2>/dev/null && echo alive || echo never-started)"
CRYSTAL_CACHE_DIR="$CACHE" mut_reap_or_refuse "$T" >/dev/null 2>&1
sleep 0.3
kill -0 "$victim" 2>/dev/null && alive=alive || alive=reaped
check "live worker under the cache dir"      reaped      "$alive"
kill -9 "$victim" 2>/dev/null; wait "$victim" 2>/dev/null

# And the no-standing half: an unrelated process, outside both the
# worktree and this run's cache, must be left alone.  A sweep that
# killed it would be the `pgrep -f` failure this guard's own comment
# refuses -- matching the neighbours on a shared box.
spawn_victim "$(command -v bash)" || fails=$((fails+1))
bystander="$VICTIM"
sleep 0.2
CRYSTAL_CACHE_DIR="$CACHE" mut_reap_or_refuse "$T" >/dev/null 2>&1
sleep 0.3
kill -0 "$bystander" 2>/dev/null && alive=alive || alive=reaped
check "unrelated process elsewhere"          alive       "$alive"
kill -9 "$bystander" 2>/dev/null; wait "$bystander" 2>/dev/null

# --- mut_run_with_deadline -------------------------------------------
#
# A command that finishes returns its own status; one that does not gets
# killed and returns 124, with the readings written BEFORE the kill.
rc="$(mut_run_with_deadline 5 "$X/r-fast.tsv" "$T" -- "$(command -v true)")"
check "deadline: command that finishes"      0           "$rc"
rc="$(CRYSTAL_CACHE_DIR="$CACHE" mut_run_with_deadline 2 "$X/r-slow.tsv" "$T" -- "$CACHE/crystal-run-spec.tmp" -c 'while :; do sleep 1; done')"
check "deadline: command that does not"      124         "$rc"

# **The readings exist and name a pid, which is what separates the two
# causes of a did-not-finish.** A file that is merely present proves
# nothing -- 0005 needs cpu-per-second and a wchan to tell the mutation
# from the machine -- so the case asserts a data row, not the header.
rows=$(grep -v '^#' "$X/r-slow.tsv" 2>/dev/null | grep -c . )
check "deadline: readings carry a sampled pid" yes \
  "$([ "${rows:-0}" -ge 1 ] && echo yes || echo no)"
check "deadline: readings name cpu_per_s"    yes \
  "$(grep -q 'cpu_per_s' "$X/r-slow.tsv" && echo yes || echo no)"
# And nothing it started is left behind -- the orphaned-worker failure
# 0005 measured at 29 minutes.
sleep 0.5
check "deadline: nothing of ours survives"   none \
  "$(CRYSTAL_CACHE_DIR="$CACHE" mut_own_pids "$T" | grep -c . | sed 's/^0$/none/')"

# **The deadline's kill never reaches the caller.** Until the child has
# run setsid() it is in the CALLER's process group, so a group read too
# early names the caller's, and the kill took the caller: selftest-runner
# died "Terminated" in a full check on 2026-10-16. A shim delays setsid
# to make the early read certain. Each probe runs in a session of its
# own, so a kill that goes wrong takes the probe and prints nothing,
# never this script. The second probe's child is still outside its group
# when the deadline fires: it is signalled alone, and stderr says so.
# That probe's shim opens a fifo nothing ever writes, so its child stays
# outside its group until it is killed, however late the deadline is
# acted on. With a 5 s sleep there instead, a loaded box acted on the
# deadline after the sleep had ended, and the child read as in its group
# (alone-0 in 3 of 3 runs on one core beside 15 busy loops, 2026-10-30).
# So a lib.sh whose kill never reaches the child hangs this probe, and
# the flake's `timeout 600` is what ends it.
race() {                           # race <setsid delay s, or "held"> <deadline s>
  command setsid -w bash -c '
    . "$1"; d="$2"
    T="$(mktemp -d)"; X="$(mktemp -d)"
    mkfifo "$X/hold"
    setsid() {
      if [ "$d" = held ]; then read -r _ < "$X/hold"; else command sleep "$d"; fi
      command setsid "$@"
    }
    rc="$(mut_run_with_deadline "$3" "$X/r.tsv" "$T" -- "$(command -v bash)" -c "exec sleep 6" 2>"$X/err")"
    printf "survived:%s:alone-%s" "$rc" "$(grep -c "signalling it alone" "$X/err")"
    rm -rf "$T" "$X"' _ "$here/lib.sh" "$1" "$2" 2>/dev/null
}
check "deadline: the kill never reaches the caller" survived:124:alone-0 "$(race 0.5 1)"
check "deadline: a child not yet in its group"      survived:124:alone-1 "$(race held 1)"

# **The deadline is wall clock.** Every `sleep 1` in the loop is made to
# cost 3 s, which is the shape of lenovo-server in a swap storm at load
# 57: counted in iterations, a 3 s deadline fires after 9 s plus the
# 2 s grace; on the clock, after 3 plus 2. Mutant 703 ran 1819 s
# against 1800 and was never killed by the deadline, which this is.
wall() {
  sleep() { if [ "$1" = 1 ]; then command sleep 3; else command sleep "$@"; fi; }
  local t=$SECONDS
  mut_run_with_deadline 3 "$X/r-wall.tsv" "$T" -- "$(command -v bash)" -c 'exec sleep 30' >/dev/null
  echo $((SECONDS - t))
}
el="$(wall)"
check "deadline: wall clock, not iterations" yes "$([ "${el:-99}" -lt 9 ] && echo yes || echo "no-${el}s")"

# **Memory is sampled while it runs**, into memory.tsv beside the
# readings, naming the pids -- a process that finishes leaves the file,
# which is the point: an OOM-killed one leaves nothing else. `; :` keeps
# bash from exec'ing the sleep, the trap the reaper's fixture met.
mkdir -p "$X/m"
MUT_MEM_EVERY=1 mut_run_with_deadline 10 "$X/m/readings.tsv" "$T" -- "$(command -v bash)" -c 'sleep 3; :' >/dev/null
peak="$(grep -v '^#' "$X/m/memory.tsv" 2>/dev/null | cut -f1)"; mpids="$(grep -v '^#' "$X/m/memory.tsv" 2>/dev/null | cut -f5)"
check "memory: sampled while it ran"         yes \
  "$([ "${peak:-0}" -gt 0 ] && [ -n "$mpids" ] && echo yes || echo "no:peak=${peak:-none}")"

# **A mutant that allocates without bound is killed at the cap, the
# readings name the cap, and nothing else dies** -- the shape of
# lenovo-server's 702, 703 and 714, where the kernel took 25-30 other
# processes first. The fixture grows ~1 MiB per 10 ms (diff3's grew
# ~50 MiB/s), and runs under `ulimit -v 1 GiB` so a cap that failed to
# fire fails THIS case -- the fixture dies of the ulimit, exit not 124
# -- and never reaches the box. The bystander is outside the group.
spawn_victim "$(command -v bash)" || fails=$((fails+1))
bystander="$VICTIM"
mkdir -p "$X/cap"
rc="$(MUT_MEM_EVERY=1 MUT_MEM_MAX_MB=150 mut_run_with_deadline 60 "$X/cap/readings.tsv" "$T" -- \
  "$(command -v bash)" -c 'ulimit -v 1048576; s="$(head -c 1048576 /dev/zero | tr "\0" x)"; a=(); while :; do a+=("$s"); sleep 0.01; done')"
check "cap: an unbounded allocator is killed" 124 "$rc"
check "cap: the readings name the cap"       yes \
  "$(head -1 "$X/cap/readings.tsv" 2>/dev/null | grep -q '^# memory cap 150 MiB exceeded' && echo yes || echo "no:$(head -1 "$X/cap/readings.tsv" 2>/dev/null)")"
kill -0 "$bystander" 2>/dev/null && alive=alive || alive=dead
check "cap: nothing outside the group dies"  alive "$alive"
kill -9 "$bystander" 2>/dev/null; wait "$bystander" 2>/dev/null
# The no-standing half: the same fixture's appetite under the cap is a
# command that finishes, and the cap must not touch it.
rc="$(MUT_MEM_EVERY=1 MUT_MEM_MAX_MB=150 mut_run_with_deadline 60 "$X/cap/readings.tsv" "$T" -- \
  "$(command -v bash)" -c 's="$(head -c 1048576 /dev/zero | tr "\0" x)"; a=(); for i in $(seq 40); do a+=("$s"); sleep 0.05; done; exit 3')"
check "cap: under the cap, its own status"   3 "$rc"

# **Over the cap, the kill comes before anything slow** (burl-ff, note
# 382). Contention is made deterministic: `mut_own_pids` -- the /proc
# walk that sat between detection and kill -- is stubbed to cost 5 s,
# which is the shape of the contended box where a mutant detected at
# 521 MiB lived 20 s more to 2,296 MiB. The grower is burl-ff's (perl,
# 50 MiB per 0.1 s) under a 300 MiB cap and its own `ulimit -v 2 GiB`,
# and a 0.1 s watcher reads its TRUE resident size, which the runner's
# 1 s samples cannot. Each chunk is made distinct (`. ++$i`): a constant
# `"x" x N` is shared copy-on-write, and the first version of this
# fixture sat at 55 MiB for 6 s. The case: the true peak stays within 200 MiB of
# what the runner detected.
mkdir -p "$X/f1" "$X/f1d"
grow() {
  mut_own_pids() { command sleep 5; }
  ( MUT_MEM_EVERY=1 MUT_MEM_MAX_MB=300 mut_run_with_deadline 60 "$X/f1/readings.tsv" "$T" -- \
      bash -c 'ulimit -v 2097152; exec perl -e '\''open my $f, ">", $ARGV[0]; print $f $$; close $f; my @a; my $i = 0; while (1) { push @a, ("x" x (50*1024*1024)) . ++$i; select(undef, undef, undef, 0.1) }'\'' "$0"' "$X/f1/pid" > "$X/f1/rc" ) &
  local runner=$! gp="" peak=0 kb i=0
  while [ -z "$gp" ] && [ $i -lt 50 ]; do gp="$(cat "$X/f1/pid" 2>/dev/null)"; sleep 0.1; i=$((i+1)); done
  while [ -n "$gp" ] && [ -e "/proc/$gp" ]; do
    kb="$(awk '/^VmRSS:/ {print $2}' "/proc/$gp/status" 2>/dev/null)"
    [ "${kb:-0}" -gt "$peak" ] && peak=$kb
    sleep 0.1
  done
  wait "$runner"
  echo $((peak / 1024))
}
truepeak="$(grow)"
detected="$(sed -n '1s/^# memory cap 300 MiB exceeded: \([0-9]*\) MiB.*/\1/p' "$X/f1/readings.tsv" 2>/dev/null)"
check "cap: killed before the slow walk"    yes \
  "$([ "$(cat "$X/f1/rc" 2>/dev/null)" = 124 ] && [ -n "$detected" ] && [ "$truepeak" -le $((detected + 200)) ] && echo yes || echo "no:rc=$(cat "$X/f1/rc" 2>/dev/null),detected=${detected:-none},true-peak=${truepeak}MiB")"

# **The deadline's readings do not walk /proc either.** Same stub: a
# 3 s deadline on a sleep returns in about 3 + 2 s of TERM grace on the
# group readings, and in 10 s or more if the walk is still there.
dlwalk() {
  mut_own_pids() { command sleep 5; }
  local t=$SECONDS
  mut_run_with_deadline 3 "$X/f1d/r-dl.tsv" "$T" -- "$(command -v bash)" -c 'sleep 60; :' >/dev/null
  echo $((SECONDS - t))
}
el="$(dlwalk)"
check "deadline: readings without the walk" yes "$([ "${el:-99}" -lt 8 ] && echo yes || echo "no-${el}s")"
check "deadline: the group was sampled"     yes \
  "$(grep -v '^#' "$X/f1d/r-dl.tsv" 2>/dev/null | grep -q . && echo yes || echo no)"

# **oom_score_adj 1000 on the logged run**, inherited by what it starts,
# so a kernel OOM takes the run rather than the box.
mkdir -p "$X/adj"
mut_run_logged 10 "$X/adj/readings.tsv" "$T" "$X/adj/out.log" -- cat /proc/self/oom_score_adj >/dev/null
check "oom_score_adj: the run is first to go" 1000 "$(cat "$X/adj/out.log" 2>/dev/null)"

# **A spec binary that exits 0 and leaves no JUnit is a crash, not a
# refusal.** Measured on the box at 0de5fa73: mutating
# `svg_child.cr:279` (`unless` -> `if`) made `crystal spec` print
# "U" and stop, exit status 0, no output.xml. `mut_run_outcome` refused
# the whole run on it, and the run was 124 mutants in. The run cannot say
# it was killed (nothing failed) or that it survived (nothing ran), which
# is exactly what CRASHED already means.
mkdir -p "$X/out-exit0" "$X/out-exit1" "$X/out-green" "$X/out-dnf" "$X/out-short"
check "outcome: exit 0, no JUnit, affine run"    CRASHED          "$(mut_run_outcome "$X/out-exit0" 0 "" "case exit0" 2>/dev/null)"
check "outcome: exit 1, no JUnit, affine run"    CRASHED          "$(mut_run_outcome "$X/out-exit1" 1 "" "case exit1" 2>/dev/null)"
printf '<testsuite><testcase name="a"/><testcase name="b"/></testsuite>' > "$X/out-green/output.xml"
check "outcome: exit 0 with testcases recorded"  RAN              "$(mut_run_outcome "$X/out-green" 0 "" "case green" 2>/dev/null)"
check "outcome: the deadline's 124"              DID-NOT-FINISH   "$(mut_run_outcome "$X/out-dnf" 124 "" "case dnf" 2>/dev/null)"
# A full-suite run held to the baseline's count: green but SHORT of it is
# still a refusal (nothing here says why fewer examples ran).
printf '<testsuite><testcase name="a"/></testsuite>' > "$X/out-short/output.xml"
check "outcome: full run green but short of baseline" ""         "$(mut_run_outcome "$X/out-short" 0 5 "case short" 2>/dev/null)"

# **The loop that reads the sites must not read them from stdin.**
# `while read ...; done < sites` hands every command in the body the same
# stdin, so one that reads it eats the sites after it: the run stopped at
# 124 of 300 and printed "124 mutants" as if that were all of them. The
# demonstration is the failure itself, on a miniature of the loop; the
# check that run.sh does it the safe way follows.
printf 's1\ns2\ns3\ns4\n' > "$X/sites4"
demo() { # a body that reads stdin, over each way of feeding the loop
  local mode="$1" n=0 line
  if [ "$mode" = stdin ]; then
    while IFS= read -r line; do n=$((n+1)); cat >/dev/null; done < "$X/sites4"
  else
    while IFS= read -r -u 3 line; do n=$((n+1)); cat >/dev/null; done 3< "$X/sites4"
  fi
  echo "$n"
}
eaten="$(demo stdin </dev/null)"
safe="$(demo fd3 </dev/null)"
check "stdin loop: a body that reads stdin eats the sites"   1 "$eaten"
check "stdin loop: fd 3 leaves them all"                     4 "$safe"
check "run.sh reads its sites from fd 3, not stdin" yes \
  "$(grep -q '^while IFS=: read -r -u 3 f ln op tok; do' "$here/run.sh" && grep -q '^done 3< "\$SITES_BODY"' "$here/run.sh" && echo yes || echo no)"

# **The refusal branch is NOT tested and that is stated rather than
# faked.** It fires only when a process survives both TERM and KILL,
# which a selftest cannot arrange -- KILL is not deliverable-and-ignored
# for any process this could start. Writing a case that passes without
# reaching it would be exactly the vacuous assertion this file exists to
# prevent, so the branch is ledgered here instead.

[ "$fails" = 0 ] && echo "selftest: all cases ok" || echo "selftest: $fails case(s) FAILED"
exit $((fails > 0))
