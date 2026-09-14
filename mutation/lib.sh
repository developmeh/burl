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
