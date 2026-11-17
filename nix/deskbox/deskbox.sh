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
#         the reason, and runs nothing. The laptop's wrapper uses it to
#         choose a route before it takes a slot.
#   idle  Run by root's burl-deskbox-idle.timer once a minute. It suspends
#         the desktop after IDLE_MINUTES idle ticks in a row. A tick is
#         idle when no nix build is running and nobody is logged in. While
#         someone is logged in, it never suspends: the desktop's own power
#         settings are left to do that (Paul: "If I am logged in just leave
#         it running and it will suspend itself").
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
# Inputs, replaceable for deskbox-spec.sh, which runs this off the
# desktop with every side effect stubbed: LOGINCTL (the command), NIX_DAEMON
# (the daemon to exec), BUILDS_DIR, IDLE_STATE (the tick file), IDLE_MINUTES,
# SUSPEND (the command), INHIBIT (systemd-inhibit, for the gate),
# INHIBIT_LIST (the command listing inhibitors, for idle), HOLD_SECONDS (60),
# SLEEP (the command the hold runs) and DESK_NOW (the time, in seconds).
set -uo pipefail

loginctl_cmd=${LOGINCTL:-/usr/bin/loginctl}
nix_daemon=${NIX_DAEMON:-/nix/var/nix/profiles/default/bin/nix-daemon}
builds=${BUILDS_DIR:-/nix/var/nix/builds}
state=${IDLE_STATE:-/var/lib/burl-deskbox/idle-ticks}
limit=${IDLE_MINUTES:-30}
suspend_cmd=${SUSPEND:-/usr/bin/systemctl suspend}
inhibit_cmd=${INHIBIT:-/usr/bin/systemd-inhibit}
inhibit_list_cmd=${INHIBIT_LIST:-/usr/bin/systemd-inhibit --list --no-legend --no-pager}
hold=${HOLD_SECONDS:-60}
sleep_cmd=${SLEEP:-sleep}
now=${DESK_NOW:-$(date +%s)}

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
  echo $(($now - newest))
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
    'nix-daemon --stdio' | */nix-daemon' --stdio') mode=gate ;;
    *)
      echo "burl-deskbox: this key runs only nix-daemon --stdio or ask, not: ${SSH_ORIGINAL_COMMAND:-(an interactive login)}" >&2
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
  ask)
    if why=$(logged_in); then
      echo "busy $why"
    else
      echo "free"
    fi
    ;;
  idle)
    mkdir -p "$(dirname "$state")"
    ticks=$(cat "$state" 2>/dev/null || true)
    case $ticks in '' | *[!0-9]*) ticks=0 ;; esac
    if why=$(logged_in); then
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
    echo "burl-deskbox-idle: no build and nobody logged in for $ticks ticks (limit $limit); suspending"
    if ! $suspend_cmd; then
      echo "burl-deskbox-idle: the suspend failed"
      exit 1
    fi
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
    echo "usage: deskbox.sh gate|ask|idle|stat (or as an ssh forced command)" >&2
    exit 2
    ;;
esac
