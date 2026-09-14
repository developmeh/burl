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

# The edit landed, and ONLY the edit landed.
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
mut_assert_landed() {
  local w="$1" file="$2" op="$3" muterr="$4" dirt stat added deleted
  dirt="$(mut_dirt "$w")"
  [ "$(printf '%s\n' "$dirt" | grep -c .)" = "1" ] || { echo "NO-files:$(printf '%s\n' "$dirt" | grep -c .)"; return 1; }
  grep -q 'MUTATE-FAILED' "$muterr" 2>/dev/null && { echo "NO-notfound"; return 1; }
  stat="$(git -C "$w" diff --numstat -- "$file")"
  added="$(printf '%s' "$stat" | awk '{print $1+0}')"
  deleted="$(printf '%s' "$stat" | awk '{print $2+0}')"
  if [ "$op" = "EARLY_EXIT" ]; then
    [ "$added" = "0" ] && [ "$deleted" = "1" ] || { echo "NO-shape:$added/$deleted"; return 1; }
  else
    [ "$added" = "1" ] && [ "$deleted" = "1" ] || { echo "NO-shape:$added/$deleted"; return 1; }
  fi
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
mut_reap_or_refuse() {
  local w="$1" pid exe alive=""
  for pid in $(ls /proc 2>/dev/null | grep -E '^[0-9]+$'); do
    exe="$(readlink "/proc/$pid/exe" 2>/dev/null)" || continue
    case "$exe" in
      "$w"/*) alive="$alive $pid" ;;
    esac
  done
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
