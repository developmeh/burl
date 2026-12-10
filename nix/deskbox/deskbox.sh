#!/bin/bash
# The desktop builder's side of slice DESKBOX (plan 281). Paul's desktop
# is a second nix builder, used only while nobody is logged in at it
# (Paul, 2026-11-16: "I game on this too so when I am logged in don't use
# it"). The same file is installed twice. Each mode reads the same
# predicate, so the three can never disagree about who is logged in:
#
#   gate  The forced command on the builder's ssh key, which sits in
#         ~samuraipanzer/.ssh/authorized_keys. Every ssh-ng connection the
#         laptop's nix daemon opens runs this first. If someone is logged
#         in, it refuses and nix moves on to the next builder, the AWS box.
#         Otherwise it runs nix-daemon. Builds already running keep their
#         connections and finish there (Paul: "it should finish its work
#         and transition to aws"). Selected when SSH_ORIGINAL_COMMAND is
#         nix-daemon's.
#   ask   The same key with the command `ask`. Prints `free` or `busy` and
#         the reason, and runs nothing and writes nothing. The laptop's
#         wrapper uses it to choose a route before it takes a slot, and any
#         probe may call it as often as it likes.
#   hold  The same key with the command `hold`. Answers exactly as ask and,
#         on free, also renews the wrapper lease (below). Only the
#         wrapper's watcher calls it, every 15 s while it holds the
#         desktop's lock. ANY CALLER THAT HOLDS PERIODICALLY KEEPS THE
#         DESKTOP AWAKE, so nothing else calls it.
#   limits The same key with the command `limits`, bare. Prints
#         `max-jobs N cores M`, what the daemon builds with, read by the
#         system nix from /etc/nix/nix.conf alone (plan 281,
#         SSHNG-LIMITS): an ssh-ng store forwards no client setting, so
#         `just check` asks here instead of printing flags that never
#         arrive. Read-only: logged in or not, it writes nothing and
#         never renews the lease.
#   idle  Run by root's burl-deskbox-idle.timer once a minute. It puts the
#         desktop to sleep, by SLEEP_METHOD, after IDLE_MINUTES idle ticks
#         in a row: suspend by default, power off where the unit's
#         poweroff.conf says so (the desktop offers only s2idle, which
#         leaves the fans and lights on). A tick is idle when no nix
#         build is running and nobody is logged in. While someone is
#         logged in, it never sleeps the desktop: the desktop's own power
#         settings are left to do that (Paul: "If I am logged in just leave
#         it running and it will suspend itself"). A live wrapper lease
#         makes a tick busy too.
#   stat  Run by the user's kwike watch every 30 s: the box's stat.sh
#         object plus "login", so the fleet pane can show the desktop's
#         state from its kwike stream with no ssh.
#
# WHO COUNTS AS LOGGED IN (measured on the desktop, 2026-11-16, systemd
# 255): any logind session with Class=user, Remote=no and a State other
# than closing. That is the graphical session on seat0, or a local text
# console, and a locked screen still counts. An ssh session (Remote=yes)
# does not count: the builder's own connections are ssh sessions of the
# same user, and logind cannot tell them apart from Paul's. The sddm login
# screen (Class=greeter) does not count either: it is what is left when
# nobody is logged in.
#
# WHICH WAY THIS FAILS: closed. If loginctl fails or prints something
# unreadable, the answer is "logged in". The gate then refuses, `ask`
# says busy and idle never suspends. A broken probe costs an AWS run,
# never a build under Paul's session.
#
# IDLE COUNTS TICKS, NOT TIME. /proc/uptime runs on through suspend,
# because it is CLOCK_BOOTTIME. A clock-based window would read the hours
# asleep as idle and suspend again straight after the wake, before the
# build the wake was for could arrive. A tick count does not move while
# the machine sleeps. It is reset to 0 by any busy tick and just before
# each suspend.
#
# THE WRAPPER LEASE (plan 281, BUG DESKSLEEP). A laptop check holds the
# desktop's lock for minutes before its first derivation reaches the
# desktop, while nix evaluates and runs its dry run. No build dir and no
# builder connection exist yet, so without a lease idle suspends a desktop
# the laptop is about to use (it did, 2026-11-17 01:35). So `hold` writes
# the time to LEASE_FILE whenever it answers free, and idle counts a tick
# as busy while that time is under LEASE_SECONDS (300) old. The watcher's
# 15 s holds renew it about 20 times per lease; a laptop that dies stops
# renewing, and the desktop then suspends LEASE_SECONDS plus IDLE_MINUTES
# ticks after the last hold. Plain `ask` never renews: a desktop that
# answers free while its build path fails is asked by every route attempt
# and built on by none, and a renewing ask would keep it awake for good.
# The time is the wall clock, which runs on through suspend, so a wake
# always finds the old lease expired. hold runs as samuraipanzer and idle
# as root, so the file sits in samuraipanzer's home and root only reads
# it, and only when it is a regular file and not a symlink: a FIFO there
# would block the read and wedge the idle unit. Anything but digits in it,
# or a time in the future, counts as no lease: a bad file costs a suspend,
# never a desktop kept awake. A failed write leaves hold's answer as it
# was.
#
# Inputs, replaceable for deskbox-spec.sh, which runs this off the
# desktop with every side effect stubbed: LOGINCTL (the command), NIX_DAEMON
# (the daemon to exec), BUILDS_DIR, IDLE_STATE (the tick file), IDLE_MINUTES,
# SUSPEND (the command), INHIBIT (systemd-inhibit, for the gate),
# INHIBIT_LIST (the command listing inhibitors, for idle), HOLD_SECONDS (60),
# SLEEP (the command the hold runs), DESK_NOW (the time, in seconds),
# LEASE_FILE and LEASE_SECONDS (300), SLEEP_METHOD (suspend, poweroff or
# none), POWEROFF (the command poweroff runs) and NIX (the system nix,
# for limits).
#
# SLEEP_METHOD is how idle puts the desktop to sleep once it has been idle
# for IDLE_MINUTES ticks. It is a setting because whether the desktop
# should suspend at all is open: one suspend in three hung on resume in
# the NVIDIA driver (plan 281, DESKSLEEP residual), and Paul's ruling
# among keeping suspend, stopping, and powering off instead becomes this
# one value (plan 1352, S3). An unknown value never sleeps.
set -uo pipefail

loginctl_cmd=${LOGINCTL:-/usr/bin/loginctl}
nix_daemon=${NIX_DAEMON:-/nix/var/nix/profiles/default/bin/nix-daemon}
builds=${BUILDS_DIR:-/nix/var/nix/builds}
state=${IDLE_STATE:-/var/lib/burl-deskbox/idle-ticks}
limit=${IDLE_MINUTES:-30}
suspend_cmd=${SUSPEND:-/usr/bin/systemctl suspend}
sleep_method=${SLEEP_METHOD:-suspend}
poweroff_cmd=${POWEROFF:-/usr/bin/systemctl poweroff}
inhibit_cmd=${INHIBIT:-/usr/bin/systemd-inhibit}
inhibit_list_cmd=${INHIBIT_LIST:-/usr/bin/systemd-inhibit --list --no-legend --no-pager}
hold=${HOLD_SECONDS:-60}
sleep_cmd=${SLEEP:-sleep}
now=${DESK_NOW:-$(date +%s)}
lease_file=${LEASE_FILE:-/home/samuraipanzer/.local/state/burl-deskbox/lease}
lease_secs=${LEASE_SECONDS:-300}
# The first system nix there is: the default profile's, as here, or
# NixOS's, as on the AWS box.
system_nix=/nix/var/nix/profiles/default/bin/nix
[ -f "$system_nix" ] && [ -x "$system_nix" ] || { [ -f /run/current-system/sw/bin/nix ] && [ -x /run/current-system/sw/bin/nix ] && system_nix=/run/current-system/sw/bin/nix; }
nix_cmd=${NIX:-$system_nix}

# Prints why someone counts as logged in, and succeeds, when anyone does.
# Also succeeds, saying so, when loginctl cannot be read (fails closed).
# Fails, printing nothing, only when every session was read and none counts.
logged_in() {
  local ids id fields class remote st
  if ! ids=$($loginctl_cmd list-sessions --no-legend 2>/dev/null); then
    echo "loginctl list-sessions failed; counting as logged in"
    return 0
  fi
  for id in $(printf '%s\n' "$ids" | awk 'NF { print $1 }'); do
    case $id in '' | *[!0-9a-zA-Z]*) echo "unreadable session id '$id'; counting as logged in"; return 0 ;; esac
    if ! fields=$($loginctl_cmd show-session "$id" -p Class -p Remote -p State 2>/dev/null); then
      # A session that closed between the list and the read is gone, and
      # sessions close all the time here: every builder connection and
      # every ssh probe is one. Counting that as a login stopped a
      # measurement on 2026-11-16 ("show-session 64 failed"). So list
      # again: an id a successful list no longer shows is skipped. A
      # failure on a session still listed, or a second list that fails
      # too, counts as logged in.
      local again
      if again=$($loginctl_cmd list-sessions --no-legend 2>/dev/null) \
        && ! printf '%s\n' "$again" | awk -v id="$id" '$1 == id { found = 1 } END { exit !found }'; then
        continue
      fi
      echo "loginctl show-session $id failed; counting as logged in"
      return 0
    fi
    class=$(printf '%s\n' "$fields" | sed -n 's/^Class=//p')
    remote=$(printf '%s\n' "$fields" | sed -n 's/^Remote=//p')
    st=$(printf '%s\n' "$fields" | sed -n 's/^State=//p')
    if [ -z "$class" ] || [ -z "$remote" ] || [ -z "$st" ]; then
      echo "session $id has no Class, Remote or State; counting as logged in"
      return 0
    fi
    if [ "$class" = user ] && [ "$remote" = no ] && [ "$st" != closing ]; then
      echo "session $id is a local login (Class=user, Remote=no, State=$st)"
      return 0
    fi
  done
  return 1
}

# Seconds since the newest local login (the sessions logged_in counts),
# from logind's Timestamp. Fails when there is none, or one cannot be read.
seconds_since_login() {
  local id fields class remote st ts t newest=""
  for id in $($loginctl_cmd list-sessions --no-legend 2>/dev/null | awk 'NF { print $1 }'); do
    fields=$($loginctl_cmd show-session "$id" -p Class -p Remote -p State -p Timestamp 2>/dev/null) || return 1
    class=$(printf '%s\n' "$fields" | sed -n 's/^Class=//p')
    remote=$(printf '%s\n' "$fields" | sed -n 's/^Remote=//p')
    st=$(printf '%s\n' "$fields" | sed -n 's/^State=//p')
    [ "$class" = user ] && [ "$remote" = no ] && [ "$st" != closing ] || continue
    ts=$(printf '%s\n' "$fields" | sed -n 's/^Timestamp=//p')
    # An empty one must not reach date, which reads "" as today's midnight.
    [ -n "$ts" ] || return 1
    t=$(date -d "$ts" +%s 2>/dev/null) || return 1
    if [ -z "$newest" ] || [ "$t" -gt "$newest" ]; then newest=$t; fi
  done
  [ -n "$newest" ] || return 1
  # A login stamped in the future (a clock step, or logind and this host
  # disagreeing) counts as just now, so the hold is never longer than
  # HOLD_SECONDS (FUTUREHOLD, plan 1352).
  local since=$((now - newest))
  [ "$since" -ge 0 ] || since=0
  echo "$since"
}

# Prints the lease's age in seconds and succeeds while it is live.
lease_age() {
  local ts
  [ -f "$lease_file" ] && [ ! -L "$lease_file" ] || return 1
  ts=$(head -c 32 "$lease_file" 2>/dev/null) || return 1
  ts=${ts%$'\n'}
  case $ts in '' | *[!0-9]*) return 1 ;; esac
  [ "$ts" -le "$now" ] && [ $((now - ts)) -lt "$lease_secs" ] || return 1
  echo $((now - ts))
}

# Written beside the lease and renamed over it, so idle never reads half a
# number.
renew_lease() {
  local tmp="$lease_file.tmp.$$"
  if mkdir -p "$(dirname "$lease_file")" && printf '%s\n' "$now" >"$tmp" && mv -f "$tmp" "$lease_file"; then
    return 0
  fi
  rm -f "$tmp"
  return 1
}

builds_running() {
  { find "$builds" -mindepth 1 -maxdepth 1 2>/dev/null || true; } | wc -l
}

# Open builder connections: the gate's inhibitors, listed by logind. A
# connection copying inputs before its build has started has no build
# dir yet, but it has one of these.
connections_open() {
  { $inhibit_list_cmd 2>/dev/null || true; } | awk '$1 == "burl"' | wc -l
}

mode=${1:-}
if [ -z "$mode" ]; then
  # Run as the forced command: the client's command picks the mode.
  case ${SSH_ORIGINAL_COMMAND:-} in
    ask) mode=ask ;;
    hold) mode=hold ;;
    limits) mode=limits ;;
    'nix-daemon --stdio' | */nix-daemon' --stdio') mode=gate ;;
    *)
      echo "burl-deskbox: this key runs only nix-daemon --stdio, ask, hold or limits, not: ${SSH_ORIGINAL_COMMAND:-(an interactive login)}" >&2
      exit 2
      ;;
  esac
fi

case $mode in
  gate)
    if why=$(logged_in); then
      # Hold the refusal until HOLD seconds after the newest local login
      # (burl-coordinator's ruling, 2026-11-16). The laptop's wrapper wakes
      # the AWS box when it sees the login, about 30 s from stopped. A
      # refusal before the box answers would fail the derivation, because
      # nix with max-jobs 0 and no builder left fails at once (measured,
      # arm C). Held, the connection runs nothing here, and nix then takes
      # the refusal to the AWS box. A login time that cannot be read is
      # not held: the refusal goes at once, which is the old risk and
      # never work on the desktop.
      if since=$(seconds_since_login) && [ "$since" -lt "$hold" ]; then
        echo "burl-deskbox: someone logged in at the desktop $since s ago; holding the refusal $((hold - since)) s so the AWS box can wake" >&2
        $sleep_cmd $((hold - since))
      fi
      echo "burl-deskbox: refusing a build, someone is logged in at the desktop ($why)" >&2
      exit 1
    fi
    # Every builder connection holds a logind block inhibitor for its
    # whole life, so nothing suspends the desktop under a running build
    # (AC 10): not this script's idle mode, KDE, the greeter, or logind.
    # From an ssh session that takes a polkit rule (root step, note 1347):
    # without it, systemd-inhibit says "Access denied" and exits 1, nix
    # reads the refusal like any other, and the build goes to AWS. That
    # fails closed: a build never runs here unprotected.
    #
    # Two inhibitors, one inside the other, not one for sleep:idle. From
    # an ssh session logind refuses the combined one with "Access denied",
    # though polkit allows each action and each alone succeeds (measured on
    # the desktop, systemd 255, 2026-11-16).
    exec $inhibit_cmd --what=sleep --mode=block --who=burl \
      --why="nix build for the laptop (burl deskbox)" \
      $inhibit_cmd --what=idle --mode=block --who=burl \
      --why="nix build for the laptop (burl deskbox)" $nix_daemon --stdio
    ;;
  ask | hold)
    if why=$(logged_in); then
      echo "busy $why"
    else
      [ "$mode" = ask ] || renew_lease >/dev/null 2>&1 || true
      echo "free"
    fi
    ;;
  limits)
    # Under exactly NIX_USER_CONF_FILES=/dev/null: the daemon reads
    # /etc/nix/nix.conf and nix's defaults, never this user's config or an
    # NIX_CONFIG in the ssh session. nix prints max-jobs = auto as its
    # number, so anything but a number is a failed read, and a failed
    # read prints nothing on stdout.
    vals=()
    for name in max-jobs cores; do
      v=$(env -i NIX_USER_CONF_FILES=/dev/null "$nix_cmd" --extra-experimental-features nix-command config show "$name" 2>&1)
      rc=$?
      if [ $rc -ne 0 ] || ! [[ $v =~ ^[0-9]+$ ]]; then
        first=${v%%$'\n'*}
        echo "burl-deskbox: limits: $nix_cmd config show $name gave no number: ${first:-(nothing)}" >&2
        exit 1
      fi
      vals+=("$v")
    done
    echo "max-jobs ${vals[0]} cores ${vals[1]}"
    ;;
  idle)
    mkdir -p "$(dirname "$state")"
    ticks=$(cat "$state" 2>/dev/null || true)
    case $ticks in '' | *[!0-9]*) ticks=0 ;; esac
    if why=$(logged_in); then
      echo 0 >"$state"
      exit 0
    fi
    if lease_age >/dev/null; then
      echo 0 >"$state"
      exit 0
    fi
    n=$(builds_running)
    c=$(connections_open)
    if [ "$n" -gt 0 ] || [ "$c" -gt 0 ]; then
      echo 0 >"$state"
      exit 0
    fi
    ticks=$((ticks + 1))
    if [ "$ticks" -lt "$limit" ]; then
      echo "$ticks" >"$state"
      exit 0
    fi
    # Reset before suspending, so the wake starts a fresh window rather
    # than suspending again on the first tick after it.
    echo 0 >"$state"
    case $sleep_method in
      suspend)
        echo "burl-deskbox-idle: no build and nobody logged in for $ticks ticks (limit $limit); suspending"
        if ! $suspend_cmd; then
          echo "burl-deskbox-idle: the suspend failed"
          exit 1
        fi
        ;;
      poweroff)
        echo "burl-deskbox-idle: no build and nobody logged in for $ticks ticks (limit $limit); powering off"
        if ! $poweroff_cmd; then
          echo "burl-deskbox-idle: the power-off failed"
          exit 1
        fi
        ;;
      none)
        echo "burl-deskbox-idle: no build and nobody logged in for $ticks ticks (limit $limit); SLEEP_METHOD is none, so staying up"
        ;;
      *)
        echo "burl-deskbox-idle: SLEEP_METHOD is '$sleep_method', not suspend, poweroff or none; staying up"
        exit 2
        ;;
    esac
    ;;
  stat)
    # One buildbox.stat for the desktop's kwike (AC 8): nix/buildbox/stat.sh's
    # object, plus "login": "free" or "busy", from the predicate above. The
    # fleet pane reads the field to tell a desktop taking work from one
    # Paul is logged in to, without opening ssh (AC 9). A stat.sh that fails
    # fails this, so kwike stores no event for that tick, as on the box.
    stat_sh=${STAT_SH:?deskbox.sh stat needs STAT_SH, the path of nix/buildbox/stat.sh}
    obj=$(bash "$stat_sh") || exit 1
    case $obj in '{'*'}') ;; *) echo "burl-deskbox: stat.sh printed no object: $obj" >&2; exit 1 ;; esac
    login=free
    logged_in >/dev/null && login=busy
    printf '%s,"login":"%s"}\n' "${obj%\}}" "$login"
    ;;
  *)
    echo "usage: deskbox.sh gate|ask|hold|limits|idle|stat (or as an ssh forced command)" >&2
    exit 2
    ;;
esac
