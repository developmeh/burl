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

# Resident plus swapped memory of the given pids, in KiB; 0 for none.
# Swap counts because the OOM victims on lenovo had ~27 GB of it: RSS
# alone would read a process being paged out as one getting smaller.
#
# Through `cat`, never awk's own file arguments: a pid that exits
# between being listed and being read is a missing file, and gawk treats
# that as fatal and prints NOTHING -- an empty sample, not a smaller one.
mut_mem_kb() {
  local p files=()
  for p in "$@"; do files+=("/proc/$p/status"); done
  { [ ${#files[@]} -gt 0 ] && cat "${files[@]}" 2>/dev/null; } |
    awk '/^(VmRSS|VmSwap):/ { kb += $2 } END { print kb + 0 }'
}

# Every pid in a process group: one `ps`, cheap enough to run every 2 s.
mut_group_pids() {
  ps -e -o pgid=,pid= 2>/dev/null | awk -v g="$1" '$1 == g { print $2 }'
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
# state, and `wchan` are sampled for every pid in the run's group, at the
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
#
# ## The deadline is wall clock, not a count of `sleep 1`s
#
# It counted loop iterations, and an iteration is `sleep 1` PLUS
# whatever the box makes the rest of it cost. Measured on lenovo-server
# at 352291d7: mutant 703 ran 1819 s against a 1800 s deadline and the
# deadline never fired (no `readings.tsv`) -- the box was in a swap
# storm at load 57, so 1800 iterations took longer than 1800 s and the
# OOM killer got there first. A deadline that stretches exactly when the
# machine is the problem is the wrong way round.
#
# ## Memory is sampled while it runs, and capped
#
# Every `MUT_MEM_EVERY` seconds (default 2) the resident and swapped
# memory of every process in the command's group goes into `memory.tsv`
# beside the readings, rewritten each time so it survives the process
# dying -- an OOM-killed process leaves no `/proc` to ask. Above
# `MUT_MEM_MAX_MB` (default 8192; 0 turns the cap off) the group is
# killed exactly as at the deadline, the readings say **which limit**
# fired, and the status is the same 124: a mutant that allocates without
# bound is one no example terminates from, which is DID-NOT-FINISH.
#
# This exists because nothing capped it. On lenovo-server at 352291d7
# mutants 702, 703 and 714 (`diff3.cr:122`, `:132`) grew a spec binary
# to 13.9 GB resident plus ~27 GB of swap, and the kernel's OOM killer
# took **25-30 of the box's other processes first** -- grafana, otelcol,
# tempo, coredns, k0s controllers, which run at oom_score_adj 975-1000
# against the mutant's 0 -- before it reached the mutant (`journalctl
# -k`, 2026-10-06 08:01, 08:31, 10:13). The cap stops it short of the
# box; `mut_run_logged`'s oom_score_adj is the backstop for an allocator
# fast enough to get between two samples.
#
# Sampled by process GROUP, never `mut_own_pids`, at the samples AND at
# the deadline: that walks every `/proc/*/exe` (3.3 s a call on this box
# with a full process table, 0.41 s on idle lenovo), and on a contended
# box it is what stretched a 10 s deadline to 29.6 s (note 382). `setsid`
# made the group, the kill goes to it, and crystal's driver, the compiler
# and the spec binary are all in it.
mut_run_with_deadline() {
  local secs="$1" readings="$2" w="$3"; shift 4     # the 4th is the literal --
  local mem="${readings%/*}/memory.tsv" every="${MUT_MEM_EVERY:-2}"
  local cap_kb=$(( ${MUT_MEM_MAX_MB:-8192} * 1024 ))
  local t0=$SECONDS now sampled_at=0 kb peak=0 peak_at=- pids="" why="" capped=""
  local started; started="$(date +%s)"
  mut_mem_write "$mem" "$started" "$every" 0 - 0 - ""
  setsid "$@" & local pid=$! pgid rc
  # **The group is numbered by the child's pid** once setsid() has run in
  # it, and until then the child is in OUR group. A group read with `ps`
  # here could land before setsid() and name the caller's group, and the
  # deadline's kill would then take the caller. So the group is $pid by
  # construction, and every signal goes through mut_signal_group. That
  # holds only with job control off, as in every caller here: with `set
  # -m` the background child leads its own group, setsid(1) forks, $!
  # exits at once, and the run would read as finished while the command
  # ran on unwatched (burl-ff, measured).
  pgid="$pid"
  while :; do
    kill -0 "$pid" 2>/dev/null || { wait "$pid"; echo $?; return 0; }
    now=$((SECONDS - t0))
    [ "$now" -ge "$secs" ] && { why="deadline ${secs}s expired"; break; }
    if [ -n "$pgid" ] && [ $((now - sampled_at)) -ge "$every" ]; then
      sampled_at=$now
      pids="$(mut_group_pids "$pgid" | tr '\n' ' ')"
      kb=$(mut_mem_kb $pids)
      [ "$kb" -gt "$peak" ] && { peak=$kb; peak_at=$now; }
      mut_mem_write "$mem" "$started" "$every" "$peak" "$peak_at" "$kb" "$now" "${pids% }"
      if [ "$cap_kb" -gt 0 ] && [ "$kb" -gt "$cap_kb" ]; then
        why="memory cap ${MUT_MEM_MAX_MB:-8192} MiB exceeded: $((kb / 1024)) MiB rss+swap at ${now}s"
        capped=1; break
      fi
    fi
    sleep 1
  done
  # **Over the cap, the kill comes FIRST** (burl-ff, note 382): the
  # readings below took long enough on a contended box that a perl
  # growing 50 MiB per 0.1 s, detected at 521 MiB, lived another 20 s
  # and reached 2,296 MiB. What the row needs is already in memory.tsv.
  if [ -n "$capped" ]; then
    mut_signal_group KILL "$pid"
    wait "$pid" 2>/dev/null
    { printf '# %s; killed at once, nothing sampled after\n' "$why"
      mut_mem_line "$mem"; } > "$readings" 2>/dev/null
    echo 124
    return 0
  fi
  mut_group_readings "$pgid" "$why" "$mem" > "$readings" 2>/dev/null
  mut_signal_group TERM "$pid"
  sleep 2
  mut_signal_group KILL "$pid"
  wait "$pid" 2>/dev/null
  echo 124
  return 0
}

# Signal the group mut_run_with_deadline made, numbered by its child's
# pid, and never any other group. A child still shown in another group
# has not run setsid() yet, and that group is the CALLER's. So it waits
# for the child to join its own, at most 20 reads 0.1 s apart (about 2 s
# unloaded; each read is a `ps`, so longer on a loaded box), and past
# that signals the child alone and says so. A child `ps` no longer shows
# has been reaped: its group, if it made one, outlives it while any
# member is alive and its number is not reused meanwhile. Once the group
# is empty the number is free, but pids are allocated cyclically up to
# pid_max, so it cannot come round again in the seconds before the next
# signal. -pid is ours or nobody's.
mut_signal_group() {               # <SIG> <pid>
  local g n=0
  while g="$(ps -o pgid= -p "$2" 2>/dev/null | tr -d ' ')"; [ -n "$g" ] && [ "$g" != "$2" ] && [ "$n" -lt 20 ]; do
    sleep 0.1; n=$((n + 1))
  done
  if [ -z "$g" ] || [ "$g" = "$2" ]; then kill -"$1" "-$2" 2>/dev/null; return 0; fi
  echo "mutation: pid $2 is not in its own process group after 2 s (it is in $g); signalling it alone, never group $g" >&2
  kill -"$1" "$2" 2>/dev/null
  return 0
}

# memory.tsv: the run's start (epoch, for the kernel line's window) and
# the latest sample. Rewritten whole each time so it survives a death.
mut_mem_write() {                  # <file> <started> <every> <peak> <peak_at> <kb> <at> <pids>
  printf '# rss+swap of the run'\''s process group, KiB, sampled every %ss\n# started_epoch\t%s\n# peak_kb\tpeak_at_s\tlast_kb\tlast_at_s\tpids\n' \
    "$3" "$2" > "$1" 2>/dev/null
  [ "$5" = - ] || printf '%s\t%s\t%s\t%s\t%s\n' "$4" "$5" "$6" "$7" "$8" >> "$1" 2>/dev/null
}

# The deadline's readings, taken BEFORE the kill (that is their point,
# 0005), from the process group only and with shell builtins only --
# no `mut_own_pids` walk of every `/proc/*/exe` and no fork per pid,
# because the box is slowest exactly when this runs: a 10 s deadline
# returned at 29.6 s on a contended box when it walked (note 382).
mut_group_readings() {             # <pgid> <why> <memory.tsv>
  local pgid="$1" p line rest r hz up now start elapsed ut kt cpu wch comm sampled=0
  printf '# %s; sampled before the kill\n' "$2"
  printf '# pid\tstate\tutime_s\tstime_s\telapsed_s\tcpu_per_s\twchan\tcomm\n'
  hz=$(getconf CLK_TCK 2>/dev/null || echo 100)
  read -r up _ < /proc/uptime; now=${up%%.*}
  for p in $([ -n "$pgid" ] && mut_group_pids "$pgid"); do
    read -r line < "/proc/$p/stat" 2>/dev/null || continue
    comm="${line#*(}"; comm="${comm%)*}"; rest="${line##*) }"
    read -r -a r <<< "$rest"     # r[0] is field 3 (state); utime 14, stime 15, start 22
    ut=${r[11]}; kt=${r[12]}; start=${r[19]}
    elapsed=$(( now - start / hz ))
    cpu=$(( elapsed > 0 ? (ut + kt) * 100 / hz / elapsed : 0 ))
    wch="?"; read -r wch < "/proc/$p/wchan" 2>/dev/null
    printf '%s\t%s\t%d.%02d\t%d.%02d\t%s\t%d.%02d\t%s\t%s\n' "$p" "${r[0]}" \
      $((ut / hz)) $((ut * 100 / hz % 100)) $((kt / hz)) $((kt * 100 / hz % 100)) \
      "$elapsed" $((cpu / 100)) $((cpu % 100)) "${wch:-?}" "$comm"
    sampled=$((sampled+1))
  done
  # **An empty sample is stated, never left as an empty file.** A
  # readings file with no rows and one with no sampler are the same
  # artefact, and this whole function exists because two causes that
  # produce the same observation cannot be told apart afterwards.
  [ "$sampled" = 0 ] && printf '# NO PIDS SAMPLED -- the deadline expired with nothing in the run'\''s process group alive.\n'
  mut_mem_line "$3"
}

# Refuse a sites file that names one site twice.
#
#     mut_sites_unique_or_refuse <sites-body>
#
# `sites.awk` used to print a line's k occurrences of a token as k
# identical sites, and `mutate.awk` mutated the first for all of them:
# one mutant run k times, the other occurrences never run, and every
# repeat a row in the denominator (203 of 5,828 at 352291d7). It now
# numbers them (`tok#k`), so a duplicate line is a sites file written by
# the old awk -- and running it would be that baseline again.
mut_sites_unique_or_refuse() {
  local dups
  dups="$(sort "$1" | uniq -d)"
  [ -z "$dups" ] && return 0
  echo "mutation: REFUSING -- $(printf '%s\n' "$dups" | grep -c .) site(s) appear more than once" \
       "in $1, so one mutant would run for each and the other occurrences" \
       "on those lines never would. Regenerate it with this sites.awk," \
       "which numbers them. First: $(printf '%s\n' "$dups" | head -1)" >&2
  return 12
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

# The ui shard's generated help text, in the place `HelpText` reads it.
#
#     mut_write_help <worktree>      # writes <worktree>/ui/generated/burl-ui-help.txt
#
# `ui/src/burl_ui/help_text.cr` embeds `ui/generated/burl-ui-help.txt` at
# compile time, and that file is built, never committed (`ui/.gitignore`).
# `packages.burl-ui` and `checks.burl-ui-spec` write it in their
# buildPhase. This runner runs `crystal spec` in the dev shell, which has
# no buildPhase, so the file was absent and `HelpText::TEXT` was `""`.
# Three examples assert on the real page and failed in EVERY run, the
# unmutated baseline included: `help_text_spec.cr:23` (`.available?`),
# `help_panel_spec.cr:36` (`LINES.size` was 1, wanted more than 22) and
# `help_panel_spec.cr:67` (the scroll limit was 0, wanted more than 3).
# Measured at 14f2e610 on the build box: those three, 3 of 11 red with the
# generation step cut out of the check, 11 of 11 green with it.
#
# The run excluded them by identity, so nothing looked wrong, but a mutant
# that only those three could kill read as a survivor. They were the
# baseline's whole non-passing set for ui.
#
# The file comes from the flake's own `packages.burl-ui-help-text`, which
# the two builds copy too, so there is one recipe and no fourth copy of it.
# It is gitignored, so `mut_assert_clean` does not see it and a mutant's
# `git checkout -- .` does not remove it.
#
# Refuses, as the guards here do, when it cannot produce a NON-EMPTY file:
# an empty one is the failure this exists to prevent.
mut_write_help() {
  local w="$1" out p
  out="$w/ui/generated/burl-ui-help.txt"
  p="$(cd "$w" && nix build "$w#burl-ui-help-text" --no-link --print-out-paths 2>/dev/null | tail -1)"
  if [ -z "$p" ] || [ ! -s "$p" ]; then
    echo "mutation: REFUSING -- could not build packages.burl-ui-help-text from" \
         "$w${p:+ (got \"$p\", which is missing or empty)}. Without ui/generated/burl-ui-help.txt" \
         "three help examples fail in every run, the baseline included." >&2
    return 15
  fi
  mkdir -p "$w/ui/generated" && cp "$p" "$out" && chmod u+w "$out" || return 15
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
    # No testcase recorded is a crash whatever the exit status says. An
    # exit of 0 with no JUnit is the same fact as an exit of 1 with none:
    # nothing ran to a result. Measured on the box at 0de5fa73,
    # `svg_child.cr:279` flipped to `if` stops the binary after one
    # character of output and exits 0, and refusing there ended a run
    # 124 mutants in. Neither a kill (nothing failed) nor a survivor
    # (nothing passed), which is what CRASHED already is.
    mut_crash_readings "$jdir" "$rc" "$n" "-"; echo CRASHED; return 0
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
# `mut_run_with_deadline` does at a deadline: what is left is the exit
# status, the signal it encodes, how far the run got, the log's last
# lines, the memory sampled while it ran, and the kernel's own record.
#
# **The signal is read from the log when the status does not carry it.**
# A shell reports a death by signal N as 128+N, but Crystal's own SIGSEGV
# handler prints `Invalid memory access (signal 11)` and exits **11** --
# measured end to end on this runner, where a SIGSEGV to a spec worker
# came back as `exit 11`.
#
# **And from `crystal spec`'s own driver when neither carries it.** The
# spec binary is a CHILD of the `crystal` driver, which reports a child
# killed by a signal as a sentence and exits **1** (crystal 1.21.0,
# `compiler/crystal/command.cr:355-359`). So the status is 1 whatever
# the signal was, and the sentence is the only trace of it. It names a
# class, not one signal (`process/status.cr:211-245`, unix):
# `Process terminated abnormally` is ABRT, KILL, QUIT, TERM or HUP. That
# sentence is all 702, 703 and 714 on lenovo-server left -- SIGKILLed by
# the OOM killer -- and with `signal -` they read as unexplained.
#
# The memory sampled while it ran says which of the class it likely
# was, and the kernel log says for certain where this box lets us read
# it: an OOM kill names the pid, and `memory.tsv` holds the pids.
mut_crash_readings() {
  local jdir="$1" rc="$2" n="$3" want="$4" sig="-" logged from="-"
  if [ "$rc" -gt 128 ] 2>/dev/null; then
    sig="$(kill -l $((rc - 128)) 2>/dev/null || echo "?")"; from="exit status"
  elif logged="$(grep -o -m1 '(signal [0-9]*)' "$jdir/stdout.log" 2>/dev/null | tr -dc '0-9')" && [ -n "$logged" ]; then
    sig="$(kill -l "$logged" 2>/dev/null || echo "?")"; from="the log's (signal N)"
  elif sig="$(mut_driver_signal "$jdir/stdout.log")"; then
    from="crystal's driver: $(grep -m1 -E "$MUT_DRIVER_SAYS" "$jdir/stdout.log")"
  else
    sig="-"
  fi
  local said
  said="$(grep -o -m1 -E "$MUT_CRASH_SIGNATURES" "$jdir/stdout.log" 2>/dev/null)" || said=none
  {
    printf '# crashed: exit %s, signal %s\n' "$rc" "$sig"
    printf '# signal read from: %s\n' "$from"
    printf '# testcases recorded %s, baseline %s\n' "$n" "$want"
    printf '# signature: %s\n' "${said:-none}"
    mut_mem_line "$jdir/memory.tsv"
    mut_oom_line "$jdir/memory.tsv"
    printf '# last 20 lines of stdout.log:\n'
    tail -20 "$jdir/stdout.log" 2>/dev/null
  } > "$jdir/crash.txt"
}

# The sentences `crystal`'s driver prints for a child that died by a
# signal, mapped to the signals that produce each one
# (`process/status.cr`, `ExitReason#description` and `#exit_reason`).
# `..., the cause is unknown` is left out on purpose: it is not a signal.
MUT_DRIVER_SAYS='^Process (terminated abnormally$|was interrupted|hit a breakpoint|terminated because of|received and didn.t handle signal)'
mut_driver_signal() {
  local line
  line="$(grep -m1 -E "$MUT_DRIVER_SAYS" "$1" 2>/dev/null)" || return 1
  case "$line" in
    "Process terminated abnormally")                 echo 'ABRT|HUP|KILL|QUIT|TERM' ;;
    "Process was interrupted")                       echo INT ;;
    "Process hit a breakpoint"*)                     echo TRAP ;;
    *"invalid memory access")                        echo 'BUS|SEGV' ;;
    *"invalid instruction")                          echo ILL ;;
    *"floating-point system exception")              echo FPE ;;
    "Process received and didn't handle signal "*)   echo "${line##* }" ;;
    *)                                               echo '?' ;;
  esac
}

# `# memory: ...` from a memory.tsv, or a line saying there was none.
mut_mem_line() {
  local peak at last lat
  if [ -s "$1" ] && read -r peak at last lat _ < <(grep -v '^#' "$1"); then
    printf '# memory: peak %s MiB rss+swap at %ss; last sample %s MiB at %ss\n' \
      $((peak / 1024)) "$at" $((last / 1024)) "$lat"
  else
    printf '# memory: not sampled (the run ended before the first sample)\n'
  fi
}

# `# kernel: ...` -- whether the kernel log holds an OOM kill of THIS
# run, read off the run's own window. Four answers, kept apart because
# "not ours", "none at all" and "could not look" are different findings:
# a box may not let this user read the kernel log (lenovo-server's
# samurai can, through group `adm`).
#
# **The window, not the pid alone** (burl-ff, note 382). Matching a pid
# over the last 3 h handed the mutant a neighbour's kill whenever its pid
# NUMBER had been used before -- lenovo's pids wrap in about 12 h, so 3 h
# spans about a million -- and missed a victim that started after the
# last 2 s sample, which is exactly the fast allocator the backstop is
# for. So a kill counts only between the run's start (`started_epoch`
# in memory.tsv) and now, and is ours if its pid was sampled OR it is a
# `crystal-run-*` at oom_score_adj 1000, which `mut_run_logged` set. The
# timestamps are filtered here, not by `--since` alone, so the rule is
# this function's and a stub can test it.
mut_oom_line() {
  local started pids klog now
  started="$(sed -n 's/^# started_epoch\t//p' "$1" 2>/dev/null)"
  if [ -z "$started" ]; then printf '# kernel: no run window recorded; OOM not checked\n'; return 0; fi
  pids="$(grep -v '^#' "$1" 2>/dev/null | cut -f5)"
  if ! journalctl -k -q --no-pager -n 1 >/dev/null 2>&1; then
    printf '# kernel: log not readable here (journalctl -k); OOM not checked\n'; return 0
  fi
  now="$(date +%s)"
  klog="$(journalctl -k -q --no-pager -o short-unix --since="@$started" 2>/dev/null)"
  awk -v s="$started" -v e="$((now + 5))" -v pids=" $pids " '
    $1 + 0 < s || $1 + 0 > e || !/Killed process [0-9]+ \(/ { next }
    {
      line = $0; sub(/^.*kernel: /, "", line)
      p = $0; sub(/^.*Killed process /, "", p); c = p; sub(/ .*/, "", p)
      sub(/^[0-9]+ \(/, "", c); sub(/\).*/, "", c)
      adj = ""; if (match($0, /oom_score_adj:-?[0-9]+/)) adj = substr($0, RSTART + 14, RLENGTH - 14)
      n++
      if (!hit && (index(pids, " " p " ") || (c ~ /^crystal-run-/ && adj == "1000"))) hit = line
    }
    END {
      if (hit != "") print "# kernel: " hit
      else if (n) printf "# kernel: %d OOM kill(s) in the run'\''s window, none of this run'\''s (not among sampled pids %s, and no crystal-run-* at oom_score_adj 1000)\n", n, (pids ~ /^ *$/ ? "-" : substr(pids, 2, length(pids) - 2))
      else print "# kernel: no OOM kill in the run'\''s window"
    }' <<<"$klog"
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
#
# Each reading has to be found, not merely fail to say "none". A full disk
# leaves crash.txt empty or missing, and that explains nothing.
mut_crash_explained() {
  local c="$1"
  grep -qs '^# crashed: exit [0-9]*, signal [^-]' "$c" && return 0
  grep -qsE "^# signature: ($MUT_CRASH_SIGNATURES)" "$c" && return 0
  grep -qs '^# testcases recorded [1-9]' "$c" && return 0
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

# Each shard's dev shell, resolved ONCE from the unmutated tree.
#
#     mut_dev_env <shard-dir> <flake> <profile> <log>   # echoes <profile> made absolute, or REFUSES (13)
#
# **A flake that is the worktree is copied into the store every time
# the worktree's content changes, and a mutant changes it.** Before
# this, every `nix develop "$W"` in the loop evaluated the flake afresh,
# so each mutant left one ~67 MB `-source` copy of the whole tree in
# the store, with no GC root. Measured on lenovo-server, 2026-10-30:
# 6,621 such copies, 434 GiB, the disk at 100% -- which stopped the
# e2962e7c baseline at 5,624 of 6,122 with `No space left on device`.
#
# `nix develop --profile` saves the shell's environment as a GC-rooted
# profile, and `nix develop <profile>` re-enters it from the store
# without evaluating the flake, so nothing about the tree is copied
# again. Measured at dbb0cf7e: the profile's `env` equals the flake's,
# variable for variable, in both shards; three mutated trees added
# three `-source` copies through the flake and none through the profile.
#
# Called while the tree is clean, so the environment is the unmutated
# tree's. A dev shell depends on the flake's nix files, never on a `.cr`
# file, so it is the same environment every mutant would have had.
mut_dev_env() {
  local dir="$1" flake="$2" profile log="$4"
  profile="$(cd "$(dirname "$3")" && pwd)/$(basename "$3")" || return 13
  if ( cd "$dir" && nix develop "$flake" --profile "$profile" -c true ) > "$log" 2>&1 \
     && [ -e "$profile" ]; then
    echo "$profile"; return 0
  fi
  echo "mutation: REFUSING -- could not save the dev shell for $flake as a" \
       "profile ($log). Without it every mutant would evaluate the" \
       "flake again and copy the tree into the store." >&2
  tail -5 "$log" >&2 2>/dev/null
  return 13
}

# Where a worktree's saved dev shells live, and their removal.
#
#     mut_dev_env_dir <worktree>        # echoes the worktree's own git dir
#     mut_drop_dev_envs <dir>           # removes every profile link there
#
# **One fixed place per worktree, not the run's output dir, because a
# SIGKILL runs no trap** (burl-support's K1 on 48711e38). An OOM kill is
# a SIGKILL. The links a killed run leaves are live GC roots -- nix
# registers `gcroots/auto/<hash>` pointing at `<profile>-<n>-link` -- and
# they pin the shells' closures, 3.9 GiB for backend and 3.5 GiB for ui
# (measured with `nix path-info -S`). Kept in each run's output dir, a
# supervisor's next chunk never saw them, and runs on different flake
# locks would each pin a different ~4 GiB. Here, each run removes what a
# killed run before it left, so at most one pair per worktree survives.
#
# The git dir and not the tree: nothing in it is tracked or shows in
# `git status`, so the clean-tree guards never see the profiles, and a
# linked worktree has a git dir of its own.
mut_dev_env_dir() { git -C "$1" rev-parse --absolute-git-dir; }
mut_drop_dev_envs() {
  rm -f "$1"/mut-dev-env-backend "$1"/mut-dev-env-backend-*-link \
        "$1"/mut-dev-env-ui "$1"/mut-dev-env-ui-*-link
}

# One run per worktree.
#
#     mut_lock_worktree_or_refuse <git-dir> <worktree>   # holds the lock, or REFUSES (14)
#
# A second run on the same worktree mutates the tree the first is
# testing, and its `mut_drop_dev_envs` deletes the first run's saved
# shells, so the first run's next build refuses (burl-support, reading
# lane-mutleak at 1cf5b676). The clean-tree guards cannot catch it: the
# tree is clean for the whole of a run's baseline phase.
#
# The lock is `flock` on `mut-run.lock` in the git dir, beside the saved
# shells, so it never shows in `git status`. It is held on a descriptor
# of the calling shell and lasts until that shell exits, however it
# exits: the kernel drops a flock when the last holder of the descriptor
# closes it, SIGKILL included. Children inherit the descriptor, so a
# spec worker that outlives run.sh keeps the worktree locked until it
# dies too. The file is never removed, because a run that removed it
# would let a third run lock a new file of the same name while the
# second still held the old one.
mut_lock_worktree_or_refuse() {
  local lock="$1/mut-run.lock"
  # Without flock on PATH the test below fails as if the lock were held.
  command -v flock >/dev/null || {
    echo "mutation: REFUSING -- flock (util-linux) is not on PATH, so the run lock cannot be taken." >&2; return 14; }
  exec {MUT_RUN_LOCK_FD}>>"$lock" || {
    echo "mutation: REFUSING -- cannot open the run lock $lock." >&2; return 14; }
  if ! flock -n "$MUT_RUN_LOCK_FD"; then
    echo "mutation: REFUSING -- $2 is in use: another run holds $lock" \
         "(\`fuser -v\` on it names the process). Two runs on one worktree each" \
         "mutate the tree the other is testing. Wait for it to finish, or use" \
         "another worktree." >&2
    return 14
  fi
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
#
# **And at oom_score_adj 1000, so the kernel takes the run before the
# box.** Inherited by everything the command starts. Raising your own
# score needs no privilege. At 0, the mutant ranked below every k0s and
# grafana process on lenovo-server (975-1000), and the OOM killer took
# 25-30 of them before reaching it, three times. This is the backstop
# for an allocator fast enough to get past `MUT_MEM_MAX_MB` between two
# samples. A box that refuses the write still runs the command.
mut_run_logged() {
  local secs="$1" readings="$2" w="$3" log="$4"; shift 5   # the 5th is the literal --
  mut_run_with_deadline "$secs" "$readings" "$w" -- \
    bash -c 'echo 1000 > /proc/self/oom_score_adj 2>/dev/null; exec "$@" > "$0" 2>&1' "$log" "$@"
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

# A hash command that hashes stdin, or a refusal naming it (plan 281,
# DESKHASH).  `sample.sh` orders its draw by `sha256sum` of each site and
# `survivors.sh` keys each row by an `md5sum` of its line, both read from
# a pipe.  On the desk, sourcing the nix profile to reach `nix` put
# bazelisk's `sha256sum` ahead of /usr/bin: it takes only a file and
# prints a usage line for stdin, so every key came back the same, the
# draw had no order, and the sampler exited 0.  A wrong sample or a
# survivors file whose keys collide is the quiet failure this file
# exists to refuse, so the command is asked once, at start, to digest a
# fixed string, and is named by its path when it does not.
mut_require_stdin_hash() {         # <command> <its digest of "burl">
  local path got
  path="$(command -v "$1")" || {
    echo "mutation: REFUSING -- no $1 on PATH." >&2
    return 2
  }
  got="$(printf burl | "$1" 2>/dev/null | cut -d' ' -f1)"
  [ "$got" = "$2" ] && return 0 # rule:stdinhash
  echo "mutation: REFUSING -- $1 is $path, and it does not hash stdin:" \
       "\"burl\" gave '$got', not $2.  Put a coreutils $1 first on PATH." >&2
  return 2
}
