#!/usr/bin/env bash
# Shared guards for the mutation runner (#532).
#
# Every function here either returns a value or REFUSES.  None of them
# warns: a mutation run's whole output is a survivors file, and a warning
# in a log above a survivors file is a warning nobody reads.
#
# ## Which way each one fails
#
# `mut_require_private_cache` fails CLOSED -- it refuses to start rather
# than run on a shared cache.  `mut_assert_clean` and `mut_assert_landed`
# fail CLOSED for the same reason: a tree in an unknown state produces a
# survivors file that is wrong in the FLATTERING direction (see
# `docs/design/0005` §7), and there is no downstream signal for it.

# The run binary is $CRYSTAL_CACHE_DIR/crystal-run-<basename>.tmp -- ONE
# per cache dir, shared by every project using it.  Read out of the
# compiler rather than out of #541's report:
#
#     crystal/compiler/crystal/util.cr:29
#       CacheDir.instance.join("crystal-run-#{basename}.tmp")
#
# So two trees sharing a cache dir link to the same path, and #541
# measured what that does: three pairs of eight went wrong, and one of
# the three was SILENT -- project B compiled its own tree, ran A's
# binary, and reported `1 examples, 0 failures`, exit 0.
#
# In a mutation run that failure is catastrophic in the quiet direction:
# a mutant scored against a binary that does not contain it reads as
# KILLED, which flatters, which is the same direction as an unrestored
# tree.  Two independent paths to an optimistic survivors file, and this
# is the one that can be closed by refusing rather than by asserting.
mut_require_private_cache() {
  local c="${CRYSTAL_CACHE_DIR:-}"
  if [ -z "$c" ]; then
    echo "mutation: REFUSING -- CRYSTAL_CACHE_DIR is unset, so this run would" \
         "share the compiler's default cache with every other crystal on the" \
         "box.  See mutation/lib.sh for why that is silent rather than loud." >&2
    return 2
  fi
  if [ "$c" = "${XDG_CACHE_HOME:-$HOME/.cache}/crystal" ]; then
    echo "mutation: REFUSING -- CRYSTAL_CACHE_DIR is the compiler's default" \
         "($c).  A mutation run needs a cache no other process uses." >&2
    return 2
  fi
  local lane
  for lane in "${XDG_CACHE_HOME:-$HOME/.cache}"/burl-crystal/*; do
    [ -e "$lane" ] || continue
    if [ "$c" = "$lane" ]; then
      echo "mutation: REFUSING -- CRYSTAL_CACHE_DIR is a justfile-derived lane" \
           "cache ($c).  A lane running \`just spec\` would share this run's" \
           "crystal-run-spec.tmp." >&2
      return 2
    fi
  done
  mkdir -p "$c" || return 2
  return 0
}

# `git status --porcelain` over the whole worktree, minus paths the
# runner itself owns.  Printed, never counted: a caller that needs the
# count can `| wc -l`, and a caller that needs to SAY what was dirty
# needs the lines.
mut_dirt() {
  local w="$1"
  git -C "$w" status --porcelain | grep -vE '(^\?\? mutation/|__mut_entry\.cr$)'
}

# Refuse unless the tree is exactly what git says it should be.
#
# Called before the baseline as well as inside the loop, and the
# "before" is not belt-and-braces.  A mutation left on disk by a crashed
# earlier run makes the baseline absorb that mutant's kills, after which
# the mutation is invisible rather than wrong, and every later mutant is
# a double mutant.
mut_assert_clean() {
  local w="$1" when="$2" dirt
  dirt="$(mut_dirt "$w")"
  if [ -n "$dirt" ]; then
    echo "mutation: REFUSING -- tree dirty $when:" >&2
    printf '%s\n' "$dirt" >&2
    return 3
  fi
  return 0
}

# The edit landed, it landed on the line the site named, and nothing
# else moved.
#
# This is the only step in the loop that compares two independent
# readings of the same line -- the site the counter found against the
# edit the mutator placed.  It is what caught the heredoc over-count
# (`docs/design/0005` §8): the counter scored `WHERE s.id <> :id` as two
# comparison sites, the mutator's adjacency guard refused to place an
# edit there, and this assertion recorded NOT-APPLIED rather than a
# mutant.  A counting-only path could never have said so.
#
# So it is an assertion rather than a log line, and that is the reason
# not to remove it later as defensive tidiness.
#
# ## The line check is not belt-and-braces, and here is the run it comes from
#
# **A sites file is a list of line numbers, and a line number is a fact
# about a tree.**  The runner takes the sites file and the worktree as
# independent arguments, so a commit landing between generating the one
# and running against the other silently moves every site below its
# edits.
#
# It happened.  In the 40-mutant bracket at `122a8889`, row 16 named
# `backend/src/burl/smart_view.cr:748:COND_INVERT:if`.  That site was
# real at `dcc19ce7`; #519 then added a net 19 lines above it and the
# line moved to 767.  At run time line 748 was a **comment**, the
# mutator found no `if`, nothing changed, and this function reported
# `NO-files:0`.
#
# **That is the lucky shape of the failure, and the shape checks below
# cannot see the other one.**  Had line 748 carried an `if` -- in a
# 900-line file dense with them -- the mutator would have edited it, one
# file would be dirty, no MUTATE-FAILED would be recorded, the diff
# would be exactly 1 added and 1 deleted, and this function would have
# answered `yes` for a mutant applied to **the wrong line** and then
# scored under the right one.
#
# The old shape checks answer *did something of the right shape change*.
# The question is *did the line I named change*, and only the diff's own
# hunk header answers it.
#
# **The OLD side of the hunk, never the new one**, measured on this tree
# rather than reasoned:
#
#     replace  @@ -155 +155 @@        old 155   new 155
#     delete   @@ -338 +337,0 @@      old 338   new 337
#
# An `EARLY_EXIT` deletes its line, so the new side names the line
# *before* it and is off by one for exactly one operator in seven --
# which is the silent kind of wrong.  The old side names the edited line
# in both shapes.
mut_assert_landed() {
  local w="$1" file="$2" op="$3" muterr="$4" line="$5" dirt stat added deleted hunks at
  # **`MUTATE-FAILED` is read FIRST, and the order is the finding.**
  # When the mutator refuses, two things are true at once: it recorded
  # why, and the file is unchanged.  With the dirt count checked first,
  # the answer was `NO-files:0` -- *nothing changed* -- and the reason
  # sitting in `.muterr` was discarded.  That is what the 40-mutant
  # bracket recorded for its one NOT-APPLIED row, and the diagnosis had
  # to be recovered by hand afterwards.
  #
  # A refusal is known independently of the tree, so it is the more
  # specific answer and it goes first.  `selftest-runner.sh` asserts it: the
  # case is a `MUTATE-FAILED` over a clean tree, which is exactly the
  # shape that produced the uninformative string.
  grep -q 'MUTATE-FAILED' "$muterr" 2>/dev/null && { echo "NO-notfound"; return 1; }
  dirt="$(mut_dirt "$w")"
  [ "$(printf '%s\n' "$dirt" | grep -c .)" = "1" ] || { echo "NO-files:$(printf '%s\n' "$dirt" | grep -c .)"; return 1; }
  stat="$(git -C "$w" diff --numstat -- "$file")"
  added="$(printf '%s' "$stat" | awk '{print $1+0}')"
  deleted="$(printf '%s' "$stat" | awk '{print $2+0}')"
  if [ "$op" = "EARLY_EXIT" ]; then
    [ "$added" = "0" ] && [ "$deleted" = "1" ] || { echo "NO-shape:$added/$deleted"; return 1; }
  else
    [ "$added" = "1" ] && [ "$deleted" = "1" ] || { echo "NO-shape:$added/$deleted"; return 1; }
  fi
  # One hunk, and it starts where the site said.  Two hunks would mean
  # two edits in one file, which the shape check above cannot see when
  # one adds and the other deletes.
  hunks="$(git -C "$w" diff -U0 -- "$file" | grep -c '^@@')"
  [ "$hunks" = "1" ] || { echo "NO-hunks:$hunks"; return 1; }
  at="$(git -C "$w" diff -U0 -- "$file" | awk '/^@@/{ sub(/^@@ -/, ""); sub(/[ ,].*/, ""); print; exit }')"
  [ "$at" = "$line" ] || { echo "NO-line:$at"; return 1; }
  echo yes
  return 0
}

# Nothing is still alive against this tree.
#
# A precondition of restore, not tidy-up after the run.  Crystal delivers
# signals through its event loop and a tight loop never yields, so
# `timeout` returns 124 with the worker alive, reparented to pid 1, still
# at 100% CPU.  Restoring the tree under a live reader is the one state
# on §7's list that is not safe to continue from, so this refuses rather
# than reports.
#
# Matched by executable path, never by pattern: `pgrep -f` matches the
# shell running it, and on a shared box it matches the neighbours too.
#
# ## The population is the CACHE, and sweeping only the worktree found nothing
#
# **This guard could not fire.** It swept for processes whose `exe` is
# under the worktree, and no binary this runner executes ever is.
# Measured on a real `crystal spec` with a deliberately spinning
# example:
#
#     exe=/nix/store/…-crystal-1.19.1-bin/bin/.crystal-wrapped
#     exe=$CRYSTAL_CACHE_DIR/crystal-run-spec.tmp        <- the worker
#
# The worker lives in the cache; the compiler wrapper lives in the
# store. Everything the loop runs is `nix develop … crystal …`, so the
# worktree holds source and never an executable.
#
# **The fact that refutes it was sixteen lines up this same file the
# whole time** -- `mut_require_private_cache`'s own comment says the run
# binary is `$CRYSTAL_CACHE_DIR/crystal-run-<basename>.tmp`. Neither
# comment ever became false; they were contradictory when written and
# the code followed the wrong one.
#
# **And a sweep that cannot match always reports zero survivors**, which
# is the same answer as *nothing to find* -- silent, flattering, and
# standing immediately in front of `mut_restore`, which `docs/design/0005`
# §7 calls the one state not safe to continue from.
#
# The cache is a precise population rather than a widening:
# `mut_require_private_cache` has already refused unless it is this
# run's alone, so anything executing out of it belongs to this run by
# construction. The worktree is kept as well -- it costs nothing and a
# future step may put a binary there.
mut_reap_or_refuse() {
  local w="$1" pid alive=""
  for pid in $(mut_own_pids "$w"); do alive="$alive $pid"; done
  if [ -n "$alive" ]; then
    kill -TERM $alive 2>/dev/null
    sleep 2
    for pid in $alive; do kill -KILL "$pid" 2>/dev/null; done
    sleep 1
    local still=""
    for pid in $alive; do [ -e "/proc/$pid" ] && still="$still $pid"; done
    if [ -n "$still" ]; then
      echo "mutation: REFUSING -- processes still alive against $w after" \
           "TERM and KILL:$still.  Restoring now would race a live reader." >&2
      return 4
    fi
  fi
  return 0
}

# The pids this run owns: anything executing out of the worktree or out
# of this run's private cache.  Shared by the reaper and the deadline's
# sampler so they can never disagree about whose processes these are.
mut_own_pids() {
  local w="$1" pid exe cache="${CRYSTAL_CACHE_DIR:-}"
  for pid in $(ls /proc 2>/dev/null | grep -E '^[0-9]+$'); do
    exe="$(readlink "/proc/$pid/exe" 2>/dev/null)" || continue
    case "$exe" in "$w"/*) echo "$pid"; continue ;; esac
    [ -n "$cache" ] && case "$exe" in "$cache"/*) echo "$pid" ;; esac
  done
}

# Run a command under a deadline, and **record why it did not finish
# before killing it** (`docs/design/0005`, "a mutant that does not
# finish is a third cost, with two causes").
#
#     mut_run_with_deadline <secs> <readings-file> <worktree> -- cmd...
#
# Echoes the command's exit status, or **124** when the deadline expired.
#
# ## The readings are taken BEFORE the kill, and that is the whole point
#
# `did-not-finish` has two causes and **the exit status cannot separate
# them**: the mutation put the program in a state no example terminates
# from, or the box was contended and the run was merely slow. 0005
# measured one of each -- a cycle guard inverted at `notes.cr:1345`
# spinning at **91.5% CPU**, and a second run stretched by another
# lane's spec suite on the same ext4 journal at **13.2% iowait**.
#
# A killed process leaves no `/proc` entry to ask afterwards, and on a
# five-day unattended run nobody is watching to tell the two apart in
# the moment. So `utime`/`stime` against wall clock, the scheduler
# state, and `wchan` are sampled for every pid this run owns, at the
# deadline, into a file the row can point at. **High cpu-per-second is
# the mutation; low with a kernel `wchan` is the machine.**
#
# ## And the kill is to the process GROUP
#
# 0005 again, measured: `kill -9` on the wrapper **orphans the spec
# binary**, which kept running for 29 minutes underneath a later
# measurement and cost it. `setsid` puts the command in its own group so
# one signal reaches the whole tree; `mut_reap_or_refuse` afterwards is
# the assertion that it did, because Crystal delivers signals through
# its event loop and a tight loop never yields.
mut_run_with_deadline() {
  local secs="$1" readings="$2" w="$3"; shift 4     # the 4th is the literal --
  setsid "$@" & local pid=$! pgid rc waited=0
  pgid="$(ps -o pgid= -p "$pid" 2>/dev/null | tr -d ' ')"
  while [ "$waited" -lt "$secs" ]; do
    kill -0 "$pid" 2>/dev/null || { wait "$pid"; echo $?; return 0; }
    sleep 1; waited=$((waited+1))
  done
  {
    printf '# deadline %ss expired; sampled before the kill\n' "$secs"
    printf '# pid\tstate\tutime_s\tstime_s\telapsed_s\tcpu_per_s\twchan\n'
    local p st ut kt start now hz elapsed cpu sampled=0
    hz=$(getconf CLK_TCK 2>/dev/null || echo 100)
    now=$(awk '{print int($1)}' /proc/uptime)
    for p in $(mut_own_pids "$w"); do
      read -r st ut kt start < <(awk '{print $3, $14, $15, $22}' "/proc/$p/stat" 2>/dev/null) || continue
      elapsed=$(( now - start / hz ))
      cpu=$(awk -v u="$ut" -v k="$kt" -v h="$hz" -v e="$elapsed" \
        'BEGIN{ printf "%.2f", (e>0) ? (u+k)/h/e : 0 }')
      printf '%s\t%s\t%.2f\t%.2f\t%s\t%s\t%s\n' "$p" "$st" \
        "$(awk -v v="$ut" -v h="$hz" 'BEGIN{print v/h}')" \
        "$(awk -v v="$kt" -v h="$hz" 'BEGIN{print v/h}')" \
        "$elapsed" "$cpu" "$(cat "/proc/$p/wchan" 2>/dev/null || echo '?')"
      sampled=$((sampled+1))
    done
    # **An empty sample is stated, never left as an empty file.** A
    # readings file with no rows and one with no sampler are the same
    # artefact, and this whole function exists because two causes that
    # produce the same observation cannot be told apart afterwards.
    [ "$sampled" = 0 ] && printf '# NO PIDS SAMPLED -- the deadline expired with nothing owned by this run alive.\n# Either the work had already exited, or CRYSTAL_CACHE_DIR was not set when the sampler ran.\n'
  } > "$readings" 2>/dev/null
  [ -n "$pgid" ] && kill -TERM "-$pgid" 2>/dev/null
  sleep 2
  [ -n "$pgid" ] && kill -KILL "-$pgid" 2>/dev/null
  wait "$pid" 2>/dev/null
  echo 124
  return 0
}

# The per-mutant build's entry: **exactly the files `crystal spec`
# compiles, and nothing else.**
#
#     mut_write_entry <shard-dir>     # writes <shard-dir>/spec/__mut_entry.cr
#
# `crystal spec` with no target compiles `Dir["spec/**/*_spec.cr"]`
# (`crystal/compiler/crystal/command/spec.cr:53` at 1.21.0), and the
# runner's runs are all `crystal spec`. The build that decides STILLBORN
# is the only thing that compiles this entry (run.sh's loop), so the
# entry must be that same file set, or a mutant's verdict depends on a
# file no run loads.
#
# It was `require "./**"`, which also pulls in every NON-spec file under
# `spec/`, and two of those broke it on master (measured at 331716e1):
# `ui/spec/realdisplay/seed_large.cr` required the backend by a relative
# path (`already initialized constant Burl::VERSION`), and
# `ui/spec/render/rules.cr`'s top-level `record Row` turned
# `FilterPicker::EMPTY`'s element type into a union once a spec
# instantiated `App` (#571). **Neither stopped the run.** The baselines
# never compile this entry, so a broken one scored every ui mutant
# STILLBORN, exit 0 -- and the chain subtracts STILLBORN from `judged`
# as "the compiler caught it", so the whole ui half left the
# denominator in the flattering direction.
#
# Sorted, with LC_ALL=C, so the entry is the same bytes on every box.
# Hidden paths are excluded as Crystal's glob excludes them, and a
# symlinked spec is followed (`-xtype f`) as the glob follows it (burl-ff);
# `selftest-gate.sh` compares this list with Crystal's own `Dir[...]` on
# a tree built to disagree, rather than trusting either reading.
mut_write_entry() {
  local shard="$1" out="$1/spec/__mut_entry.cr" n
  ( cd "$shard" && find spec -name '*_spec.cr' -xtype f -not -path '*/.*' ) \
    | LC_ALL=C sort | sed 's|^spec/\(.*\)$|require "./\1"|' > "$out.tmp"
  # Through a temporary file that is not a `.cr`, so the walk above can
  # never meet the entry it is writing.
  mv "$out.tmp" "$out"
  n="$(grep -c '^require ' "$out")"
  if [ "${n:-0}" -eq 0 ]; then
    echo "mutation: REFUSING -- $shard/spec holds no *_spec.cr, so the build" \
         "entry requires nothing and every mutant would compile." >&2
    return 8
  fi
  return 0
}

# How many testcases a run actually recorded.
#
# **This is the difference between a green run and a run that did not
# happen**, and nothing else in the loop can tell them apart: `identities`
# returns empty for both, and empty means "nothing failed". A baseline
# taken from a run that never executed makes every later mutant compare
# against an empty set, so every mutant reads as KILLED -- flattering,
# silent, and the survivors file comes back short.
#
# Found by this runner's own smoke test, which reported
# `baseline backend: exit 0, 0 non-passing` over an empty log.
cases() { cat "$1"/*.xml 2>/dev/null | grep -o '<testcase' | grep -c . ; }

# What a mutant's spec run amounts to, before anything compares failures.
#
#     mut_run_outcome <junit-dir> <rc> <expected-cases> <what>
#
# Echoes `RAN`, `CRASHED` or `DID-NOT-FINISH`, or REFUSES (return 5) on a
# run nothing here can explain. `<expected-cases>` is the baseline's
# testcase count for a full-suite run, and empty for an affine run,
# which has no baseline of its own.
#
# ## CRASHED is a verdict, not a refusal (#532)
#
# A spec binary that dies -- a stack overflow from a mutated recursion
# guard (`LibC._exit(1)`, no unwind, no JUnit), a segfault, the box's
# OOM killer -- used to fall through to `mut_assert_ran`, which refused
# and ended the whole unattended run at that mutant with no row. That is
# the stall `DID-NOT-FINISH` was added to close, reached by exit status
# instead of by clock. So it is scored, as its own term: **not KILLED**
# (a crash counted as a kill is the count-oracle failure `junit.awk`
# warns about) and **not SURVIVED**. `chain.awk` subtracts it from
# `judged` beside `DID-NOT-FINISH`.
#
# ## The full run is held to the BASELINE's count, not a floor
#
# Crystal writes a partial JUnit when an exception escapes
# `execute_examples` (`spec/dsl.cr:196-203`), so a run that recorded 100
# of 1,711 testcases passed the old floor of 100 and was scored over the
# examples that happened to run. A full-suite run now records exactly
# the baseline's count, or it crashed (non-zero exit, fewer), or it is
# refused (anything else: more testcases than the baseline, or fewer
# with exit 0, which no mutant explains).
#
# ## The affine run has no count to be held to, deliberately
#
# An affine run that recorded SOME testcases and then died (an
# `after_all` that raises, a crash between examples) reads RAN and is
# compared over the examples that ran. Recording a per-affine-target
# baseline count was priced and not taken (lane-mutation-532b), because
# **neither outcome it can produce flatters**:
#
#   - a failing example among those that ran is a real new failure, so
#     KILLED-BY-AFFINE is right on fewer examples as on all of them;
#   - no failure gives AFFINE-SURVIVOR, which never enters the
#     survivors file as a kill and is sent to the FULL suite -- and that
#     run IS held to the baseline's count, so a second death there is
#     CRASHED. Out of budget, it stays `affine only`, which `chain.awk`
#     prints as "THE FULL SUITE NEVER RAN" rather than as survived.
#
# So the cost of the gap is one full-suite run for that mutant, while
# the count would cost one unmutated spec run per affine target (about
# 11 s backend, 4.4 s ui) on every run and every supervisor chunk.
#
# ## Exit 0 with no JUnit is still refused
#
# That is the harness failing, not the mutant -- the `--junit_output`
# directory trap in run.sh produces exactly it -- and scoring it CRASHED
# would turn an instrument fault into a column of verdicts.
mut_run_outcome() {
  local jdir="$1" rc="$2" want="$3" what="$4" n
  if [ "$rc" = "124" ]; then echo DID-NOT-FINISH; return 0; fi
  n="$(cases "$jdir")"; n="${n:-0}"
  if [ -n "$want" ]; then
    if [ "$n" -eq "$want" ]; then echo RAN; return 0; fi
    if [ "$rc" != "0" ] && [ "$n" -lt "$want" ]; then
      mut_crash_readings "$jdir" "$rc" "$n" "$want"; echo CRASHED; return 0
    fi
  else
    if [ "$n" -ge 1 ]; then echo RAN; return 0; fi
    if [ "$rc" != "0" ]; then
      mut_crash_readings "$jdir" "$rc" "$n" "-"; echo CRASHED; return 0
    fi
  fi
  echo "mutation: REFUSING -- $what exited $rc and recorded $n testcase(s)" \
       "${want:+against a baseline count of $want}. Neither a finished run nor a" \
       "crash explains it; an empty or missing JUnit file reads as 'nothing" \
       "failed', which is the same answer a green run gives." >&2
  [ -s "$jdir/stdout.log" ] && tail -5 "$jdir/stdout.log" >&2
  return 5
}

# A crash's readings, beside the run, for the row to point at. The
# process is already gone, so there is no `/proc` to sample as
# `mut_run_with_deadline` does: what is left is the exit status, the
# signal it encodes, how far the run got, and the log's last lines.
#
# **The signal is read from the log when the status does not carry it.**
# A shell reports a death by signal N as 128+N, but Crystal's own SIGSEGV
# handler prints `Invalid memory access (signal 11)` and exits **11** --
# measured end to end on this runner, where a SIGSEGV to a spec worker
# came back as `exit 11`.
mut_crash_readings() {
  local jdir="$1" rc="$2" n="$3" want="$4" sig="-" logged
  if [ "$rc" -gt 128 ] 2>/dev/null; then
    sig="$(kill -l $((rc - 128)) 2>/dev/null || echo "?")"
  elif logged="$(grep -o -m1 '(signal [0-9]*)' "$jdir/stdout.log" 2>/dev/null | tr -dc '0-9')" && [ -n "$logged" ]; then
    sig="$(kill -l "$logged" 2>/dev/null || echo "?")"
  fi
  local said
  said="$(grep -o -m1 -E "$MUT_CRASH_SIGNATURES" "$jdir/stdout.log" 2>/dev/null)" || said=none
  {
    printf '# crashed: exit %s, signal %s\n' "$rc" "$sig"
    printf '# testcases recorded %s, baseline %s\n' "$n" "$want"
    printf '# signature: %s\n' "${said:-none}"
    printf '# last 20 lines of stdout.log:\n'
    tail -20 "$jdir/stdout.log" 2>/dev/null
  } > "$jdir/crash.txt"
}

# What a spec binary that died says on its way out. Crystal's runtime
# prints the first three itself (`crystal/system/unix/signal.cr`,
# `exception/call_stack`); the spec runner prints `Aborted!` when an
# exception escapes `execute_examples`; `Killed` is the shell's word for
# a SIGKILL it reports. None of them is printed by `nix develop` failing
# to start, which is the point.
MUT_CRASH_SIGNATURES='Invalid memory access|Stack overflow|Unhandled exception|Aborted!|Segmentation fault|Killed'

# Whether a crash.txt explains itself: a signal, a signature, or any
# testcase recorded before it died. One that has none of the three is
# indistinguishable from the ENVIRONMENT failing -- `nix develop` unable
# to start, a store lock, a full disk -- which is not the mutant at all.
mut_crash_explained() {
  local c="$1"
  grep -q '^# crashed: exit [0-9]*, signal -$' "$c" || return 0
  grep -q '^# signature: none$' "$c" || return 0
  grep -q '^# testcases recorded 0,' "$c" || return 0
  return 1
}

# Refuse after a streak of CRASHED rows that explain nothing (burl-ff F1).
#
#     mut_crash_streak_or_refuse <verdict> <crash.txt|"">
#
# One such row is a crash with a quiet death. **Three in a row is the
# environment**, and every mutant after it would score CRASHED for the
# same reason -- a run that loses its remaining population to one store
# lock with exit 0. Three, not one: a single quiet crash is plausible
# for a real mutant and refusing on it would kill an unattended run for
# nothing; an environment fault is per-run, not per-mutant, so it
# reaches three within three mutants. Any other row whose spec ran
# resets the count.
MUT_CRASH_STREAK_MAX="${MUT_CRASH_STREAK_MAX:-3}"
MUT_CRASH_STREAK=0
#
# **A row that ran no spec leaves the count where it is** (burl-ff's
# re-probe of 95bde954). NOT-APPLIED, STILLBORN, NO-AFFINE and
# AFFINE-UNUSABLE say nothing about whether a spec run works, so letting
# them reset the count let an environment that broke spec runs hide
# behind every unscored mutant between two quiet crashes -- and a sites
# file interleaves those freely.
mut_crash_streak_or_refuse() {
  local verdict="$1" c="$2"
  case "$verdict" in NOT-APPLIED|STILLBORN|NO-AFFINE|AFFINE-UNUSABLE) return 0 ;; esac
  if [ "$verdict" = CRASHED ] && ! mut_crash_explained "$c"; then
    MUT_CRASH_STREAK=$((MUT_CRASH_STREAK + 1))
  else
    MUT_CRASH_STREAK=0
  fi
  if [ "$MUT_CRASH_STREAK" -ge "$MUT_CRASH_STREAK_MAX" ]; then
    echo "mutation: REFUSING -- $MUT_CRASH_STREAK CRASHED rows in a row died with no" \
         "signal, no crash signature and no testcase (last: $c). That is the" \
         "environment failing, not the mutants, and every row after it would" \
         "score the same." >&2
    return 10
  fi
  return 0
}

# The per-mutant build and its verdict.
#
#     mut_build <shard-dir> <flake> <log>     # echoes BUILT or STILLBORN, or REFUSES (9)
#
# **STILLBORN is the compiler's own refusal, read off its own line**
# (`^Error:`, the line `affine_precheck` greps), never any non-zero exit.
# burl-ff F1: a store lock, a GC'd dev-shell closure, an eval error or a
# full disk fail `nix develop` before crystal runs, and each scored
# every remaining mutant STILLBORN -- which `chain.awk` prints as "the
# COMPILER caught it" and subtracts from the denominator. Nix's own
# errors are lowercase `error:`; crystal's are `Error:` at line start.
mut_build() {
  local dir="$1" flake="$2" log="$3" rc
  ( cd "$dir" && nix develop "$flake" -c crystal build --no-codegen spec/__mut_entry.cr ) > "$log" 2>&1
  rc=$?
  if [ "$rc" -eq 0 ]; then echo BUILT; return 0; fi
  if grep -q '^Error:' "$log" 2>/dev/null; then echo STILLBORN; return 0; fi
  echo "mutation: REFUSING -- the build exited $rc with no compiler 'Error:' line" \
       "($log). That is not a mutant the compiler refused; scoring it STILLBORN" \
       "would drop it from the denominator as one." >&2
  tail -5 "$log" >&2 2>/dev/null
  return 9
}

# A STILLBORN streak's positive control (lane-mutation-532b).
#
#     mut_stillborn_streak_or_refuse <verdict> <shard-dir> <flake> <log>
#
# `mut_build` proves a STILLBORN is the COMPILER's refusal. It cannot
# prove the refusal is about the MUTANT: a tree that does not build
# unmutated -- master broken, a vendored shard out of step -- refuses
# every mutant with a real `Error:` line, and each scores STILLBORN, out
# of the denominator, exit 0. So after five STILLBORN rows in a row the
# unmutated tree (already restored by then) is built once: if it builds,
# the streak was the mutants and the count starts again; if it does not,
# the run refuses.
#
# Five, and a control rather than a refusal, because a STILLBORN streak
# is ORDINARY: about one mutant in five is stillborn, and a sites file
# sorted by file and line clusters the type-changing operators of one
# def together. A refusal on a streak would end runs for nothing; a
# control costs one `--no-codegen` build (about 3.5 s) and is right
# either way. NOT-APPLIED built nothing and leaves the count alone; any
# mutant that built resets it.
MUT_STILLBORN_STREAK_MAX="${MUT_STILLBORN_STREAK_MAX:-5}"
MUT_STILLBORN_STREAK=0
mut_stillborn_streak_or_refuse() {
  local verdict="$1"; shift
  case "$verdict" in
    NOT-APPLIED) return 0 ;;
    STILLBORN) MUT_STILLBORN_STREAK=$((MUT_STILLBORN_STREAK + 1)) ;;
    *) MUT_STILLBORN_STREAK=0 ;;
  esac
  if [ "$MUT_STILLBORN_STREAK" -ge "$MUT_STILLBORN_STREAK_MAX" ]; then
    mut_stillborn_control "$@" || return $?
    MUT_STILLBORN_STREAK=0
  fi
  return 0
}

#     mut_stillborn_control <shard-dir> <flake> <log>
mut_stillborn_control() {
  local got
  if got="$(mut_build "$@")" && [ "$got" = BUILT ]; then return 0; fi
  echo "mutation: REFUSING -- $MUT_STILLBORN_STREAK STILLBORN rows in a row, and the" \
       "UNMUTATED tree does not build either ($3). The compiler is refusing the" \
       "tree, not the mutants." >&2
  return 11
}

# `mut_run_with_deadline` with the COMMAND's output in a log and its
# status on stdout.
#
#     mut_run_logged <secs> <readings-file> <worktree> <log> -- cmd...
#
# **The redirection has to be inside, on the command, never around the
# call.** run.sh's `spec_run` wrote
#
#     rc=$(mut_run_with_deadline ... -- crystal spec ... > "$jdir/stdout.log" 2>&1)
#
# and that redirect applies to the whole function, so the status it
# echoes went into the log too: measured at 331716e1, every
# `stdout.log` ended in a bare `0` or `1` and every `rc` was EMPTY. So
# `[ "$rc" = "124" ]` could never be true and **`DID-NOT-FINISH` never
# fired**: a hung mutant was killed at the deadline, left no JUnit, and
# the refusal ended the run -- the stall the deadline was written to
# prevent. The baselines printed `exit ,` for the same reason.
mut_run_logged() {
  local secs="$1" readings="$2" w="$3" log="$4"; shift 5   # the 5th is the literal --
  mut_run_with_deadline "$secs" "$readings" "$w" -- \
    bash -c 'exec "$@" > "$0" 2>&1' "$log" "$@"
}

# Restore is unconditional and idempotent: correct after a crash as well
# as after a loop that is still sane, where a hunk-by-hunk revert is only
# correct in the second case.
#
# `git checkout -- .` and NOT `git clean -fdx`: `lib/` is a gitignored
# symlink farm that `-x` deletes, and every mutation is to a tracked
# file, so restoring tracked files is sufficient and complete.
mut_restore() {
  git -C "$1" checkout -- .
}
