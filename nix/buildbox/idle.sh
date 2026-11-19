# shellcheck shell=bash disable=SC2153
# (No shebang: NixOS's `script` supplies one. SC2153: the upper-case
# names are the inputs listed below, read from the environment.)
#
# The build box's idle auto-down (plan 281, BUILDBOX; Paul approved,
# 2026-11-07). A systemd timer on the box runs this every minute. Once
# the box has had no build and no SSH session for idle_minutes, it powers
# itself off. A shutdown from inside an EBS instance stops it rather than
# terminating it, so the disk, the nix store and the host key are kept,
# and `just box up` (or the next box check) starts it again in about 30 s.
#
# Busy is either of:
#   - a directory in /nix/var/nix/builds: a build is running;
#   - an established connection to sshd: every remote build, every
#     `nix store ping` and every interactive login is one.
# A box that is busy now records the time. One that has been idle for the
# whole window stops sshd, so that nothing new can connect, and then
# checks both once more. If anything is there it starts sshd again and
# keeps the box; if not, it powers off. sshd.service is KillMode=process
# (read on the box, 2026-11-07, as nixpkgs' sshd module sets it), so
# stopping it leaves an open session, and any build riding on it, alive.
# A client that tries to connect in that moment is refused; the boxcheck
# wake then finds the box stopping and starts it again.
#
# The clock is the box's uptime, not the wall clock, so a clock step
# cannot cut the window short. The last busy time lives in /run, which
# every boot clears, so a box that was just started counts as busy and
# gets the whole window; and uptime starts again at every boot too.
#
# NixOS runs this under `set -e`, which it prepends to every `script`.
# Every probe here is written to succeed when what it looks at is
# missing: a missing /nix/var/nix/builds is 0 builds, not an exit that
# would leave the box running forever.
#
# Written without a dollar-brace or two single quotes in a row: main.tf
# puts this text into the box's NixOS configuration through templatefile
# and a Nix string, and both read those as their own syntax. main.tf
# refuses the plan if either appears.
#
# Every input can be replaced, for the spec that runs this on a machine
# that is not the box (nix/buildbox/idle-spec.sh): BOX_NOW (seconds),
# UPTIME (the uptime file), BUILDS_DIR, BUSY_DIRS and BUSY_SSH (counts
# now), BUSY_DIRS_FINAL and BUSY_SSH_FINAL (counts at the final check),
# IDLE_STATE (the file), the commands POWEROFF, SSHD_STOP and
# SSHD_START, and for the buildbox.stopping post KWIKE_SOCKET (the kwike
# daemon's socket) and KWIKE_POST (a command that takes the event on
# stdin in place of the post). No `set -u`: an input left unset is the
# normal case on the box, and testing for one needs the dollar-brace
# form ruled out above.
set -o pipefail

limit_minutes="$BUILDBOX_IDLE_MINUTES"
[ -n "$limit_minutes" ] || limit_minutes=30
state="$IDLE_STATE"
[ -n "$state" ] || state=/run/buildbox-idle/last-busy
builds="$BUILDS_DIR"
[ -n "$builds" ] || builds=/nix/var/nix/builds
uptime_file="$UPTIME"
[ -n "$uptime_file" ] || uptime_file=/proc/uptime
poweroff="$POWEROFF"
[ -n "$poweroff" ] || poweroff="systemctl poweroff"
sshd_stop="$SSHD_STOP"
[ -n "$sshd_stop" ] || sshd_stop="systemctl stop sshd.service"
sshd_start="$SSHD_START"
[ -n "$sshd_start" ] || sshd_start="systemctl start sshd.service"
now="$BOX_NOW"
if [ -z "$now" ]; then
  # Exit 3 is "no decision" (plan 1352, S4c), apart from 0 (checked) and
  # 1 (the power-off failed): the box's idle unit runs the fallback on it.
  if ! { read -r up _ <"$uptime_file"; } 2>/dev/null; then
    echo "buildbox-idle: cannot read the uptime file $uptime_file, so no decision" >&2
    exit 3
  fi
  now="$(echo "$up" | cut -d. -f1)"
fi

kwike_socket="$KWIKE_SOCKET"
[ -n "$kwike_socket" ] || kwike_socket=/var/lib/kwike/.kwike/daemon.sock

# buildbox.stopping, posted to the box's kwike daemon over its socket
# (configuration.nix.tftpl, kwike-daemon). KWIKE_POST replaces the post
# for the spec: it is run with the event's JSON on stdin.
post_stopping() {
  local event
  event="$(printf '{"type":"buildbox.stopping","payload":{"idle_s":%s,"limit_minutes":%s,"uptime_s":%s}}' "$idle" "$limit_minutes" "$now")"
  # printf's own stderr is dropped: when the reader exits before reading
  # (a failed post, or curl giving up on a missing socket) and SIGPIPE is
  # ignored, as in a nix build, bash's printf says "write error: Broken
  # pipe" on some runs and not others. The pipeline's status, which
  # pipefail already takes from the failing reader, is unchanged, and
  # burl-boxd has no such line (plan 281 FLAKY ROUTECONTROL: boxd-parity
  # F's transcripts differed by it; 18 of 1000 runs, measured).
  if [ -n "$KWIKE_POST" ]; then
    printf '%s' "$event" 2>/dev/null | $KWIKE_POST
  else
    printf '%s' "$event" 2>/dev/null | curl -sS -o /dev/null -f --max-time 5 --unix-socket "$kwike_socket" \
      -X POST -H Content-Type:application/json --data-binary @- http://localhost/events
  fi
}

build_dirs() { { find "$builds" -mindepth 1 -maxdepth 1 2>/dev/null || true; } | wc -l; }
ssh_sessions() { { ss -Htn state established '( sport = :22 )' || true; } | wc -l; }

busy() { # dirs ssh: true when either count is above 0
  [ "$1" -gt 0 ] || [ "$2" -gt 0 ]
}

dirs="$BUSY_DIRS"
[ -n "$dirs" ] || dirs="$(build_dirs)"
sessions="$BUSY_SSH"
[ -n "$sessions" ] || sessions="$(ssh_sessions)"

mkdir -p "$(dirname "$state")"
if busy "$dirs" "$sessions" || [ ! -s "$state" ]; then
  echo "$now" >"$state"
  exit 0
fi

last="$(cat "$state")"
idle=$((now - last))
if [ "$idle" -lt $((limit_minutes * 60)) ]; then
  exit 0
fi

# The final check, with sshd stopped so that nothing new arrives between
# it and the power-off. Anything that ends this script early starts sshd
# again.
$sshd_stop
trap '$sshd_start' EXIT
dirs="$BUSY_DIRS_FINAL"
[ -n "$dirs" ] || dirs="$(build_dirs)"
sessions="$BUSY_SSH_FINAL"
[ -n "$sessions" ] || sessions="$(ssh_sessions)"
if busy "$dirs" "$sessions"; then
  echo "$now" >"$state"
  echo "buildbox-idle: idle $idle s, but busy at the final check ($dirs build dirs, $sessions ssh sessions); kept"
  exit 0
fi

trap - EXIT
echo "buildbox-idle: no build and no ssh session for $idle s (limit $limit_minutes min); powering off"
# Say so over kwike first (plan 1272, slice 3): the laptop's stream gets
# buildbox.stopping before the power-off ends it, so a reader knows the
# box went down on purpose rather than dropping. The post is bounded
# (5 s) and a post that fails is reported and ignored: nothing here may
# keep the box from powering off.
if ! post_stopping; then
  echo "buildbox-idle: could not post buildbox.stopping to kwike; powering off anyway"
fi
# A power-off that fails leaves the box up, and it must not be left up
# with sshd stopped, where nothing could reach it.
if ! $poweroff; then
  $sshd_start
  echo "buildbox-idle: the power-off failed; sshd started again"
  exit 1
fi
