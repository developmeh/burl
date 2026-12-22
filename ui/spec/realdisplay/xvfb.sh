#!/usr/bin/env bash
# realdisplay: helper
# A private Xvfb that is certain to be the caller's own. lib.sh sources
# this for the cases; perf/ui.sh and ui/handoff-check.sh source it alone.
# It is a file of its own because it is an input of the perf run: a change
# to lib.sh must not take every measure again.
#
# The caller defines `rd_die` and `rd_note`, sets `$RD_WORK` to a directory
# of its own, and kills `$RD_XVFB_PID` when it is done. Needs on PATH:
# Xvfb, xdpyinfo and perl.

# The pid of the process listening on display $1's sockets, as the kernel
# gives it to a client that connects, one a line: the abstract socket and
# the one under /tmp, which two servers can hold separately.
rd_display_owners() { # :N
  perl -MSocket -e '
    for my $path ("\0/tmp/.X11-unix/X$ARGV[0]", "/tmp/.X11-unix/X$ARGV[0]") {
      socket(my $s, AF_UNIX, SOCK_STREAM, 0) or die "socket: $!\n";
      connect($s, pack("S a*", AF_UNIX, $path)) or next;
      my $cred = getsockopt($s, SOL_SOCKET, SO_PEERCRED) or die "SO_PEERCRED: $!\n";
      print unpack("i", $cred), "\n";
    }' "${1#:}" | sort -u
}

# Starts an Xvfb of our own, $1 for a screen and the rest as its own
# arguments, on the first free display from :90, and leaves `$RD_DISP` and
# `$RD_XVFB_PID`.
#
# A free number is one with no lock file, and that is not proof: a server
# can be there without its lock. Our Xvfb then dies, the other one
# answers, and burl would open, and be clicked, on somebody else's
# display. So the display has to belong to the pid started here, and to no
# other; if it does not, the next number is tried, five in all.
rd_start_xvfb() { # WxHx24 [XVFB-ARG...]
  local d owners tries=0 screen="$1"
  shift
  command -v perl >/dev/null || rd_die "perl not on PATH -- it is what asks a display who owns it"
  RD_DISP=""
  # Never reuse a display this process has already used. A second
  # `rd_start` after an `rd_cleanup` would otherwise pick the same
  # number while the old Xvfb was still releasing it, and the new server
  # and the dying one fight over it -- which surfaces as `BadWindow` on
  # `X_SendEvent` and a case that fails for a reason nothing on screen
  # explains. Measured: the manifest case did exactly this.
  for d in $(seq 90 99); do
    [ -e "/tmp/.X${d}-lock" ] && continue
    case " ${RD_USED_DISPLAYS:-} " in *" :$d "*) continue ;; esac
    [ "$tries" -lt 5 ] || break
    tries=$((tries + 1))
    RD_USED_DISPLAYS="${RD_USED_DISPLAYS:-} :$d"
    Xvfb ":$d" -screen 0 "$screen" +extension GLX "$@" >"$RD_WORK/xvfb.log" 2>&1 &
    RD_XVFB_PID=$!
    owners=""
    for _ in $(seq 1 50); do
      if DISPLAY=":$d" xdpyinfo >"$RD_WORK/xdpy.txt" 2>&1; then
        owners="$(rd_display_owners ":$d")"
        break
      fi
      kill -0 "$RD_XVFB_PID" 2>/dev/null || break
      sleep 0.1
    done
    if [ "$owners" = "$RD_XVFB_PID" ]; then
      RD_DISP=":$d"
      return 0
    fi
    rd_note "display :$d is not ours (pid ${owners:-none} answers, we started $RD_XVFB_PID) -- trying the next"
    kill "$RD_XVFB_PID" 2>/dev/null
    RD_XVFB_PID=""
  done
  rd_die "no display of our own after $tries tries between :90 and :99; the last Xvfb said: $(tail -3 "$RD_WORK/xvfb.log" 2>/dev/null)"
}
