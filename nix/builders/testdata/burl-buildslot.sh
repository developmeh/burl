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
#         BURL_BUILD_KIND=boxcheck burl-buildslot.sh nix develop -c just check
#         BURL_BUILD_KIND=boxbuild burl-buildslot.sh nix build .#checks.x86_64-linux.burl-lint
# Slots:  BURL_BUILD_SLOTS=n (default 4)
#         BURL_BOX_CHECK_SLOTS=n (default 3, the box's jobs in /etc/nix/machines; see the boxcheck section)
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
dir=${BURL_SLOT_DIR:-/home/paulscoder/.claude/burl-slots}
mkdir -p "$dir"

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

# Who holds a lock, as the holder itself records it. Checked against
# /proc rather than trusted: a wrapper can be killed while a child keeps
# the fd, and that is the one case where the line outlives its process.
# Its pid may since have been reused, which only the line's start= can
# show; a line with none, from a wrapper started before the field, is
# checked for the pid alone. A pid that exits between the two tests reads
# as reused, and its holder is gone either way.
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
  if [ ! -e "/proc/$pid" ]; then
    printf '%s (pid gone; a child still holds the fd)' "$line"
  elif [ -n "$want" ] && [ "$(start_of "$pid")" != "$want" ]; then
    printf '%s (pid reused; holder gone)' "$line"
  else
    printf '%s' "$line"
  fi
}

# A boxcheck is a whole check whose every derivation builds on the remote
# builder (plan 281, BUILDBOX; Paul, 2026-11-07: "lets just see how many
# concurrent checks we can run on to box and free up my laptop"). It
# takes one of boxcheck1..BURL_BOX_CHECK_SLOTS and nothing else: not the
# local `check` lock, whose one slot is sized for this machine's memory,
# and no build slot, because none of its builds run here. It exports
# BURL_CHECK_JOBS=0, so `just check` sends every buildable derivation to
# the box. It refuses when the box does not answer, rather than quietly
# building here. The holder line has the `check` format, so holder_of()
# and the mod's slots.ts read it.
#
# A boxbuild is any other nix build sent to the box: a targeted check, a
# suite run of a staged mutant (burl-coordinator, 2026-11-08, on Paul's
# "lets get the coordinator to take some action to direct some exuection
# to the extra resources"). It is the same as a boxcheck but for how it
# keeps builds off this machine: it appends `max-jobs = 0` to NIX_CONFIG,
# which reaches `nix build`, `nix flake check` and any recipe that runs
# them, rather than BURL_CHECK_JOBS, which only `just check` reads. It
# takes a lock from the same pool, so box checks and box builds together
# stay within BURL_BOX_CHECK_SLOTS, the concurrency the box was measured
# at. Its holder line names the command, as a check's does.
if [ "$kind" = boxcheck ] || [ "$kind" = boxbuild ]; then
  # A boxbuild takes no local slot, so it may only run what builds on the
  # box: anything else would run here outside the slots that keep this
  # machine's memory in bounds (burl-support-3). The command is matched by
  # its words, not by a glob over all of them, which a later `-c just
  # check` could satisfy: `nix build …`, `nix flake check …`, `just check
  # …`, or `nix develop [ref…]` whose FIRST `-c` or `--command` is
  # followed by `just check` (the form lanes run checks in).
  #
  # And no job count but 0. A `--max-jobs N`, `-jN`, or a short flag that
  # bundles it (`-Lj2`, which nix expands) beats NIX_CONFIG's `max-jobs =
  # 0` and builds here (burl-support-3, nix 2.34.8). Rather than parse
  # nix's flags, a nix command gets `--max-jobs 0` appended: the last
  # spelling wins (measured by burl-support-3: `-Lj2 --max-jobs 0` builds
  # nothing here). A `--` is refused, since anything after it is not
  # nix's. `just check` passes `--max-jobs ${BURL_CHECK_JOBS-4}` itself,
  # and BURL_CHECK_JOBS is 0 below.
  if [ "$kind" = boxbuild ]; then
    shape=""
    if [ "${1:-}" = nix ] && [ "${2:-}" = build ]; then
      shape=nix
    elif [ "${1:-}" = nix ] && [ "${2:-}" = flake ] && [ "${3:-}" = check ]; then
      shape=nix
    elif [ "${1:-}" = just ] && { [ "${2:-}" = check ] || [ "${2:-}" = check-commit ]; }; then
      shape=just
    elif [ "${1:-}" = nix ] && [ "${2:-}" = develop ]; then
      i=3
      while [ "$i" -le "$#" ]; do
        if [ "${!i}" = -c ] || [ "${!i}" = --command ]; then
          j=$((i + 1))
          k=$((i + 2))
          if [ "${!j:-}" = just ] && { [ "${!k:-}" = check ] || [ "${!k:-}" = check-commit ]; }; then shape=develop; command_at=$i; fi
          break
        fi
        i=$((i + 1))
      done
    fi
    if [ -z "$shape" ]; then
      echo "burl-buildslot: a boxbuild runs only \`nix build\`, \`nix flake check\`, \`just check …\` or \`just check-commit …\` (optionally as \`nix develop … -c just check …\`), whose builds go to the box; this would run here: $*" >&2
      echo "  Run it as a plain build instead: burl-buildslot.sh $*" >&2
      exit 2
    fi
    if [ "$shape" = nix ]; then
      for a in "$@"; do
        if [ "$a" = -- ]; then
          echo "burl-buildslot: a boxbuild appends \`--max-jobs 0\` to a nix command, which a \`--\` would put out of nix's reach; drop the \`--\`" >&2
          exit 2
        fi
      done
      set -- "$@" --max-jobs 0
    fi
    # `nix develop` builds its shell first, here, at whatever job count its
    # own flags give it: `nix develop -j4 -c just check` built a dev shell
    # on this machine (burl-support-3, real nix). So `--max-jobs 0` goes
    # in as nix develop's last flag, just before the matched `-c`; after
    # the `-c` is `just`'s, which BURL_CHECK_JOBS covers.
    if [ "$shape" = develop ]; then
      for ((n = 3; n < command_at; n++)); do
        if [ "${!n}" = -- ]; then
          echo "burl-buildslot: a boxbuild puts \`--max-jobs 0\` before nix develop's \`-c\`, which a \`--\` would put out of nix's reach; drop the \`--\`" >&2
          exit 2
        fi
      done
      set -- "${@:1:command_at-1}" --max-jobs 0 "${@:command_at}"
    fi
  fi
  box_answers() { ${BURL_BOX_ANSWERS:-nix store ping --store ssh-ng://buildbox} >/dev/null 2>&1; }
  # The box stops itself after 30 idle minutes (nix/buildbox/idle.sh), so a
  # box that does not answer is usually a stopped one: wake it with `box
  # up` (about 30 s from stopped, measured 2026-11-07) and go on. The wake
  # takes the `boxup` lock and asks again inside it, so checks that find
  # the box down together share one wake rather than each starting one.
  # It runs master's box.sh (BURL_BOX_REPO), whose state every checkout
  # shares.
  wake_box() {
    box_repo=${BURL_BOX_REPO:-/home/paulscoder/repos/burl}
    exec 7>>"$dir/boxup"
    flock 7
    if ! box_answers; then
      echo "burl-buildslot: the build box does not answer; waking it (just box up, from $box_repo)" >&2
      ${BURL_BOX_UP:-nix develop "$box_repo#buildbox" -c bash "$box_repo/nix/buildbox/box.sh" up} >&2 || true
    fi
    exec 7>&-
    box_answers
  }

  # The desktop builder (plan 281, DESKBOX): Paul's desktop, listed in
  # /etc/nix/machines beside the AWS box at a higher speedFactor, which is
  # what nix ranks by (measured: arm E2, the desktop listed second still
  # took the first derivation), used only while nobody is logged in at it (Paul, 2026-11-16: "I game on this too so when I am logged in
  # don't use it"). This wrapper only decides what to wake. nix picks the
  # builder for each derivation, and the desktop's gate (nix/deskbox/
  # deskbox.sh, the builder key's forced command) refuses every new
  # connection while someone is logged in there.
  #
  # The route is decided after the slot is won, not before: a wait for a
  # slot can last minutes, and an answer from before it is stale
  # (burl-support, F1). It is one of:
  #   free     the desktop answers "free" AND a real ssh-ng connection
  #            through the system ssh config (the path the nix daemon
  #            takes) works: the desktop builds, the AWS box is left alone,
  #            and a watcher asks again at once and every BURL_DESK_POLL s,
  #            waking the AWS box on any answer that is not "free" (F3).
  #            The gate holds a refusal for 60 s after a login, so the next
  #            derivation lands on the box rather than failing.
  #   not free Paul logged in, the build path failing (F4), or no answer
  #            within BURL_DESK_WAKE_TIMEOUT (30 s, three times the 10 s
  #            wake measured on 2026-11-16) of one Wake-on-LAN packet (Paul:
  #            "Always wake, then check"): the AWS box, woken as before.
  # A desktop that did not answer a wake is not woken again for
  # BURL_DESK_NOANSWER_TTL (600 s), so a desktop that is off costs one
  # 30-s wait, not one per build (S2).
  #
  # With no builder key there is no desktop builder, and nothing here runs.
  desk_key=${BURL_DESK_KEY:-/home/paulscoder/.ssh/deskbox_builder_ed25519}
  # Every ask is bounded, the whole ssh, not only its connect (S1).
  desk_ask() {
    timeout "${BURL_DESK_ASK_TIMEOUT:-10}" ${BURL_DESK_ASK:-ssh -i "$desk_key" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=3 \
      -o HostKeyAlias=deskbox -o UserKnownHostsFile=/home/paulscoder/.ssh/deskbox.known_hosts \
      -o StrictHostKeyChecking=yes samuraipanzer@192.168.1.44 ask} </dev/null 2>/dev/null | head -1
  }
  # `hold` answers exactly as `ask` and, on free, also renews the desktop's
  # 5-minute lease, which keeps its idle timer from suspending it (plan 281,
  # BUG DESKSLEEP). Only the watcher calls it, so only a run that holds
  # deskcheck keeps the desktop awake; the route ask above never does. It
  # needs a deskbox.sh that knows `hold`: an older one refuses it with exit
  # 2 and no answer, which the watcher reads as the desktop gone.
  desk_hold() {
    timeout "${BURL_DESK_ASK_TIMEOUT:-10}" ${BURL_DESK_HOLD:-ssh -i "$desk_key" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=3 \
      -o HostKeyAlias=deskbox -o UserKnownHostsFile=/home/paulscoder/.ssh/deskbox.known_hosts \
      -o StrictHostKeyChecking=yes samuraipanzer@192.168.1.44 hold} </dev/null 2>/dev/null | head -1
  }
  # The build path itself: an ssh-ng store connection to `deskbox`, the
  # host /etc/ssh/ssh_config names for root's daemon too. It runs the gate's
  # daemon arm, so a refused inhibitor or a wrong daemon path fails here
  # rather than in every derivation (F4).
  desk_path() {
    timeout "${BURL_DESK_ASK_TIMEOUT:-10}" ${BURL_DESK_PATH:-nix store ping --store ssh-ng://deskbox} </dev/null 2>&1 | tail -1
    return "${PIPESTATUS[0]}"
  }
  # The magic packet: six 0xff bytes, then the MAC sixteen times, as a UDP
  # broadcast to port 9. socat is in the system closure (the buildbox
  # ProxyCommand runs it), so it is found there when it is not on PATH.
  desk_wol() {
    if [ -n "${BURL_DESK_WOL:-}" ]; then $BURL_DESK_WOL; return; fi
    local socat mac=6c02e041fb95 hex
    socat=$(command -v socat || grep -o '/nix/store/[^ ]*-socat-[^ /]*/bin/socat' /etc/ssh/ssh_config | head -1)
    [ -x "$socat" ] || { echo "burl-buildslot: no socat for the Wake-on-LAN packet" >&2; return 1; }
    hex="ffffffffffff$(printf "$mac%.0s" $(seq 16))"
    printf '%b' "$(printf '%s' "$hex" | sed 's/../\\x&/g')" | "$socat" -u - UDP-DATAGRAM:192.168.1.255:9,broadcast
  }
  box_slots=${BURL_BOX_CHECK_SLOTS:-3}
  bxfile=
  bx_announced=0
  # The route, decided right before the lock it needs is taken (F1).
  desk_route=0
  if [ -r "$desk_key" ]; then
    noanswer="$dir/desk-noanswer"
    answer=$(desk_ask)
    # The cache file's age, read once: another wrapper may remove it
    # between two reads (burl-support, G3).
    missed=$(stat -c %Y "$noanswer" 2>/dev/null) || missed=0
    age=$(( $(date +%s) - missed ))
    if [ -z "$answer" ] && [ "$missed" != 0 ] && [ "$age" -lt "${BURL_DESK_NOANSWER_TTL:-600}" ]; then
      echo "burl-buildslot: the desktop did not answer a wake $(( age / 60 )) min ago; using the AWS box" >&2
      answer=noanswer-cached
    elif [ -z "$answer" ]; then
      echo "burl-buildslot: the desktop does not answer; sending it a Wake-on-LAN packet" >&2
      desk_wol || true
      deadline=$((SECONDS + ${BURL_DESK_WAKE_TIMEOUT:-30}))
      while [ -z "$answer" ] && [ "$SECONDS" -lt "$deadline" ]; do
        sleep 2
        answer=$(desk_ask)
      done
      if [ -z "$answer" ]; then
        touch "$noanswer"
        echo "burl-buildslot: the desktop did not answer within ${BURL_DESK_WAKE_TIMEOUT:-30} s of a Wake-on-LAN packet; using the AWS box" >&2
      fi
    fi
    # Only a real answer clears it; a cached miss must not (G1).
    case $answer in free | busy*) rm -f "$noanswer" ;; esac
    case $answer in
      free)
        if why=$(desk_path); then
          desk_route=1
        else
          echo "burl-buildslot: the desktop is free but its build path fails ($why); using the AWS box" >&2
        fi
        ;;
      busy*)
        echo "burl-buildslot: not using the desktop, someone is logged in there (${answer#busy }); using the AWS box" >&2
        ;;
    esac
  fi

  # The desktop's own lock pool (burl-coordinator, S6): deskcheck1..
  # BURL_DESK_CHECK_SLOTS (1). It counts runs, not derivations: one run
  # fans out many derivations, and nix keeps the desktop to its maxJobs in
  # /etc/nix/machines, making the rest wait for a slot there (arms E and
  # E2). A desktop run never takes one of the AWS box's slots, and the two
  # pools add up. The lock is tried, never waited for: with the desktop's pool
  # full the run waits for an AWS slot instead, so an answer is never
  # stale by the time the desktop builds (F1).
  if [ "$desk_route" = 1 ]; then
    for c in $(seq 1 "${BURL_DESK_CHECK_SLOTS:-1}"); do
      f="$dir/deskcheck$c"
      exec 8>>"$f"
      if flock -n 8; then bxfile=$f; break; fi
      exec 8>&-
    done
    if [ -z "$bxfile" ]; then
      desk_route=0
      echo "burl-buildslot: the desktop's ${BURL_DESK_CHECK_SLOTS:-1} lock(s) are busy; using the AWS box" >&2
    fi
    [ "$desk_route" = 0 ] || echo "burl-buildslot: building on the desktop (nobody is logged in there)" >&2
  fi
  while [ -z "$bxfile" ]; do
    for c in $(seq 1 "$box_slots"); do
      f="$dir/boxcheck$c"
      exec 8>>"$f"
      if flock -n 8; then bxfile=$f; break; fi
      exec 8>&-
    done
    if [ -z "$bxfile" ]; then
      if [ "$bx_announced" -eq 0 ]; then
        bx_announced=1
        echo "burl-buildslot: all $box_slots box lock(s) busy (box checks and box builds share them), waiting. Holders:" >&2
        for c in $(seq 1 "$box_slots"); do
          f="$dir/boxcheck$c"
          echo "  $(basename "$f"): $([ -r "$f" ] && holder_of "$f" || echo 'holder unknown')" >&2
        done
      fi
      sleep 10
    fi
  done
  : >"$bxfile"
  printf 'check %s in %s at %s: %s start=%s\n' "$$" "$PWD" "$(date -Is)" "$*" "$start" >&8
  if [ "$desk_route" = 0 ] && ! box_answers && ! wake_box; then
    echo "burl-buildslot: the build box does not answer, and \`just box up\` did not bring it back (nix store ping --store ssh-ng://buildbox failed)." >&2
    if [ "$kind" = boxbuild ]; then
      echo "  Read its output above, or build here: burl-buildslot.sh $*" >&2
    else
      echo "  Read its output above, or run a local check: BURL_BUILD_KIND=check NIX_CONFIG='builders =' burl-buildslot.sh just check" >&2
    fi
    : >"$bxfile"
    exit 2
  fi
  # Both: `just check` passes `--max-jobs ${BURL_CHECK_JOBS-4}` itself
  # (justfile), which would beat NIX_CONFIG, so a boxbuild of a check
  # needs BURL_CHECK_JOBS too.
  export BURL_CHECK_JOBS=0
  if [ "$kind" = boxbuild ]; then
    export NIX_CONFIG="${NIX_CONFIG:+$NIX_CONFIG
}max-jobs = 0"
  fi
  # The desktop watcher, for as long as the command runs: `hold` at once,
  # then every BURL_DESK_POLL s (15), and on the first answer that is not
  # "free" (a login, or the desktop gone) wake the AWS box (F3). A wake that
  # fails says so and is tried again at the next poll (S5). It never holds
  # the slot lock (fd 8), it ends when the wrapper does, whatever killed it
  # (F2), and nothing it starts keeps the caller's stdout or stderr open
  # past it (S3): its naps and asks run with their output elsewhere.
  #
  # It keeps holding after the wake, until the wrapper ends. Nix still
  # prefers the desktop for every derivation it will take, so a run that
  # saw one missed answer (a dropped ssh, a 10-s timeout) can go on building
  # there, and between derivations only the lease keeps the desktop from
  # suspending. So a miss never stops renewal: the desktop can suspend under
  # a held lock only after LEASE_SECONDS (300) of answers that all failed,
  # about 20 polls, or 12 if each one runs to its 10-s timeout.
  watch_pid=""
  if [ "$desk_route" = 1 ]; then
    wrapper_pid=$$
    (
      exec 8>&-
      nap=""
      woke=0
      trap '[ -z "$nap" ] || kill "$nap" 2>/dev/null; exit 0' TERM INT HUP
      # The wrapper's start time as well as its pid: a pid reused after the
      # wrapper dies would otherwise keep this holding, and the desktop
      # awake, for as long as the new process lives.
      while kill -0 "$wrapper_pid" 2>/dev/null && [ "$(start_of "$wrapper_pid")" = "$start" ]; do
        a=$(desk_hold)
        if [ "$a" != free ] && [ "$woke" = 0 ]; then
          if [ -z "$a" ]; then why="the desktop stopped answering"; else why="${a#busy }"; fi
          echo "burl-buildslot: the desktop is no longer free mid-run ($why); its running builds finish there if they can, and the rest go to the AWS box" >&2
          if box_answers || wake_box; then
            woke=1
          else
            echo "burl-buildslot: waking the AWS box failed; trying again in ${BURL_DESK_POLL:-15} s" >&2
          fi
        fi
        sleep "${BURL_DESK_POLL:-15}" </dev/null >/dev/null 2>&1 &
        nap=$!
        wait "$nap"
        nap=""
      done
    ) >/dev/null &
    watch_pid=$!
    # EXIT only. A TERM, INT or HUP kills the wrapper at once, as before this
    # route existed: bash would hold a trap for them until the command ended
    # (burl-support, G2). The watcher then sees the wrapper gone at its next
    # poll. Its stderr stays the caller's, for its messages, so a caller
    # reading to EOF can wait for an ask (10 s) or a wake in flight (S3).
    trap '[ -z "$watch_pid" ] || kill "$watch_pid" 2>/dev/null' EXIT
  fi
  "$@"
  rc=$?
  [ -z "$watch_pid" ] || kill "$watch_pid" 2>/dev/null || true
  watch_pid=""
  : >"$bxfile"
  exec 8>&-
  exit $rc
fi

# A whole `nix flake check` is not one of the jobs the slot count is
# calibrated for, and #488 was that mismatch: a check took the slots in
# the same order every targeted build takes them, so it queued behind
# all iteration -- invisibly, because waiting printed nothing.
#
# A check takes the `check` lock first, so checks serialise against each
# other rather than against the box, and then walks the slots in REVERSE
# so it lands on the one a default-4 build reaches last.
#
# Two check locks were tried on 2026-10-30 (Paul: "6 build, 2 check
# slots"). One combined check then peaked at ~27 of 30 GB, and a goldens
# run beside it was reaped, so Paul ruled one slot again (question prompt,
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
  printf 'check %s in %s at %s: %s start=%s\n' "$$" "$PWD" "$(date -Is)" "$*" "$start" >&8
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
      printf '%s %s in %s at %s: %s start=%s\n' "$$" "$kind" "$PWD" "$(date -Is)" "$*" "$start" >&9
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
