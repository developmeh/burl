#!/usr/bin/env bash
# Serialize heavy Crystal/nix builds across the burl worktrees.
#
# Why this exists: the limit on this box is MEMORY, not cores. Each
# `crystal` in a backend-spec build peaks around 2.4 GB RSS. With 14
# cores and ~31 GB it is tempting to run seven worktrees at once -- and
# that is what turns a 9:51 build into 25+ minutes, because the machine
# goes to swap and sits at ~25% iowait with the cores idle. Slower is
# the good outcome; the bad one is an OOM kill, which surfaces as a
# confusing compiler failure and gets debugged as a code problem.
#
# Usage:  burl-buildslot.sh nix build .#checks.x86_64-linux.burl-backend-spec
#         BURL_BUILD_KIND=check burl-buildslot.sh just check
# Slots:  BURL_BUILD_SLOTS=n (default 4)
#
# Raised 2 -> 4 on measurement, not on feel: with both slots held and
# eight jobs queued the box read 90% idle, 6% iowait, 23 GB free. The
# original 2 was calibrated against seven concurrent builds on a
# memory-pressured machine, and #379 later showed the real serialiser is
# the ext4 journal rather than RAM. At 6% iowait there is headroom.
# Re-measure before raising again; the point is the number tracks a
# reading, not a preference.
#
# #488, fixed 2026-09-13. Two defects, both measured by the Fable seat:
#
#   1. A WAITER USED TO WIPE THE HOLDER'S LINE. `exec 9>file` opens with
#      O_TRUNC, so every probe of an already-held slot truncated it. Any
#      message built on the file's contents would have raced with that
#      and reported "held by nobody" while the lock was held. Every open
#      here is `>>`; the holder truncates deliberately, AFTER it wins.
#
#   2. THE HOLDER IS NOT RECOVERABLE FROM /proc/locks, and a message
#      built on it fails CONFIDENT. `flock -n 9` records the pid of the
#      util-linux flock child, which has already exited by the time
#      anyone reads it -- measured: recorded pid 3969014 gone, while the
#      shell actually holding the lock was 3968982. On a box with this
#      many sessions a dead pid is a future neighbour, so that message
#      would eventually name the wrong live process. The holder writes
#      its own identity instead.
#
# Nor is mtime a holder reading. Because every probe used to truncate,
# a slot's mtime measured the last time ANY invocation TRIED it -- which
# is a queue-depth reading and was misread as occupancy.
#
# WHICH WAY THIS FAILS: safe, with one caveat it prints itself. If a
# wrapper is killed while its child keeps fd 9, the lock is live and the
# line names a dead wrapper -- so the line is checked against /proc and
# says so when that has happened. It never invents a live holder.
set -uo pipefail

slots=${BURL_BUILD_SLOTS:-4}
kind=${BURL_BUILD_KIND:-build}
# The burl mod's fleet board reads this folder (hooks/slots.ts), so keep
# the default unless the mod is changed to match.
dir=${BURL_SLOT_DIR:-$HOME/.claude/burl-slots}
mkdir -p "$dir"
# Without flock no slot can be held, so nothing runs: refuse, and say how
# to get it. macOS has none; Linux has it in util-linux.
command -v flock >/dev/null 2>&1 || { echo "burl-buildslot: needs flock, and there is none on PATH. On macOS: brew install flock. On Linux it is part of util-linux." >&2; exit 127; }

# Every line ends ` start=<n>`: this wrapper's start time, field 22 of
# /proc/$$/stat. A pid alone is not an identity, because a dead holder's
# pid can be reused by another wrapper, and the line would then read as
# live. A reader compares the field with /proc/<pid>/stat (the mod's
# hooks/slots.ts). Fields are counted after the last `)`, since the
# command name in field 2 may hold spaces. New fields go after this one.
start_of() {
  local stat after_comm
  { stat=$(</proc/"$1"/stat); } 2>/dev/null || return 0
  read -ra after_comm <<<"${stat##*) }"
  printf '%s' "${after_comm[19]}"
}
start=$(start_of $$)

# The time a line records, as `date -Is` prints it on GNU: the mod's
# hooks/slots.ts reads the offset with its colon (+01:00). BSD date has
# no -I, and %z prints +0100, so the colon goes in here.
iso_now() {
  local t
  t=$(date '+%Y-%m-%dT%H:%M:%S%z')
  printf '%s:%s' "${t%??}" "${t#"${t%??}"}"
}

# Whether a pid is a live process, on any Unix. kill -0 is refused for
# another user's process, so ps decides then.
alive() { kill -0 "$1" 2>/dev/null || ps -p "$1" >/dev/null 2>&1; }

# Who holds a lock, as the holder itself records it. Checked rather than
# trusted: a wrapper can be killed while a child keeps the fd, and that
# is the one case where the line outlives its process. Its pid may since
# have been reused, which only the line's start= can show, and only where
# /proc gives a start time (Linux): without it, and for a line with no
# start=, the pid alone is checked. A pid that exits between the two
# tests reads as reused, and its holder is gone either way.
holder_of() {
  local f=$1 line pid want=
  line=$(cat "$f" 2>/dev/null) || return 0
  [ -n "$line" ] || return 0
  pid=${line#check }
  pid=${pid%% *}
  case $line in *" start="*) want=${line##* start=}; want=${want%% *} ;; esac
  # A line with no pid is printed as it stands. Tested, an empty pid would
  # read /proc//stat, which is /proc/stat, and `self` the waiter's own.
  case $pid in '' | *[!0-9]*) printf '%s' "$line"; return 0 ;; esac
  if ! alive "$pid"; then
    printf '%s (pid gone; a child still holds the fd)' "$line"
  elif [ -n "$want" ] && [ -n "$start" ] && [ "$(start_of "$pid")" != "$want" ]; then
    printf '%s (pid reused; holder gone)' "$line"
  else
    printf '%s' "$line"
  fi
}

# A whole `nix flake check` is not one of the jobs the slot count is
# calibrated for, and #488 was that mismatch: a check took the slots in
# the same order every targeted build takes them, so it queued behind
# all iteration -- invisibly, because waiting printed nothing.
#
# A check takes the `check` lock first, so checks serialise against each
# other rather than against the box, and then walks the slots in REVERSE
# so it lands on the one a default-4 build reaches last.
#
# Two check locks were tried on 2026-10-30 (the owner: "6 build, 2 check
# slots"). One combined check then peaked at ~27 of 30 GB, and a goldens
# run beside it was reaped, so the owner ruled one slot again (question prompt,
# 2026-10-30: "One slot, serialize"). BURL_CHECK_SLOTS=2 still works. The
# first lock keeps the name `check`, which other tools read.
if [ "$kind" = check ]; then
  check_slots=${BURL_CHECK_SLOTS:-1}
  ckfile=
  ck_announced=0
  while [ -z "$ckfile" ]; do
    for c in $(seq 1 "$check_slots"); do
      f="$dir/check"; [ "$c" -gt 1 ] && f="$dir/check$c"
      exec 8>>"$f"
      if flock -n 8; then ckfile=$f; break; fi
      exec 8>&-
    done
    if [ -z "$ckfile" ]; then
      if [ "$ck_announced" -eq 0 ]; then
        ck_announced=1
        echo "burl-buildslot: all $check_slots check lock(s) busy, waiting. Holders:" >&2
        for c in $(seq 1 "$check_slots"); do
          f="$dir/check"; [ "$c" -gt 1 ] && f="$dir/check$c"
          echo "  $(basename "$f"): $([ -r "$f" ] && holder_of "$f" || echo 'holder unknown')" >&2
        done
      fi
      sleep 10
    fi
  done
  : >"$ckfile"
  printf 'check %s in %s at %s: %s start=%s\n' "$$" "$PWD" "$(iso_now)" "$*" "$start" >&8
  order=$(seq "$slots" -1 1)
else
  order=$(seq 1 "$slots")
fi

announced=0
waited=0
while :; do
  for i in $order; do
    exec 9>>"$dir/slot$i"
    if flock -n 9; then
      # Won it. Only now is truncating safe, and it is what keeps a
      # stale holder line from outliving the slot.
      : >"$dir/slot$i"
      printf '%s %s in %s at %s: %s start=%s\n' "$$" "$kind" "$PWD" "$(iso_now)" "$*" "$start" >&9
      [ "$waited" -gt 0 ] && echo "burl-buildslot: waited ${waited}s for slot$i" >&2
      "$@"
      rc=$?
      : >"$dir/slot$i"
      [ "$kind" = check ] && : >"$ckfile"
      exec 9>&-
      exit $rc
    fi
    exec 9>&-
  done
  # Announce on ENTERING the wait, not only on leaving it. Silence is
  # the one signal that reads as "still working", and a queued run's
  # empty log used to look exactly like a hung one.
  if [ "$announced" -eq 0 ]; then
    announced=1
    {
      echo "burl-buildslot: all $slots slot(s) busy, waiting. Holders:"
      for i in $order; do
        echo "  slot$i: $(holder_of "$dir/slot$i" || true)"
      done
    } >&2
  fi
  sleep 10
  waited=$((waited + 10))
done
