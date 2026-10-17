# realdisplay: case
# The Serve panel's mDNS browser holds UDP 5353 only while the panel is
# open (plan 411, D1-2; ADR-0034 §6, nothing listens by default). The
# build sandbox has no multicast route, so `discovery_panel_spec.cr`'s
# example for this is pending there; this case is where the pair is
# measured, on a host with a route, through the real binary and real keys.
#
# Sockets are counted on the app's own descriptors: entries of
# /proc/net/udp on port 14E9 (5353) whose inode is one of the app's open
# fds. /proc/net/udp lists the whole network namespace, so the inode match
# keeps Avahi or a neighbour's 5353 out of the count.
. "$(dirname "$0")/lib.sh"

# An empty config directory: no recent host is probed, and the person's
# settings are neither read nor written.
RD_CFG="$(mktemp -d)"
export XDG_CONFIG_HOME="$RD_CFG"
RD_WINDOW=1280x800 rd_start
trap 'rd_cleanup; rm -rf "$RD_CFG"' EXIT
rd_assert_hold_margin

app_5353() {
  local inodes n=0 fd target inode
  inodes="$(awk 'NR > 1 && $2 ~ /:14E9$/ { print $10 }' /proc/net/udp)"
  for fd in /proc/"$RD_APP_PID"/fd/*; do
    target="$(readlink "$fd" 2>/dev/null)" || continue
    for inode in $inodes; do
      [ "$target" = "socket:[$inode]" ] && n=$((n + 1))
    done
  done
  echo "$n"
}

# Waits up to $2 seconds for the count to read $1, and prints what it read.
app_5353_until() {
  local want="$1" deadline got
  deadline=$(awk -v s="$2" 'BEGIN { srand(); print srand() + s }')
  while :; do
    got="$(app_5353)"
    [ "$got" = "$want" ] && break
    [ "$(awk 'BEGIN { srand(); print srand() }')" -ge "$deadline" ] && break
    sleep 0.1
  done
  echo "$got"
}

rd_check_eq "no 5353 socket before the panel opens" 0 "$(app_5353)"
# The no-input hold: three seconds of nothing still opens nothing.
sleep 3
rd_check_eq "none after a 3 s hold with no input" 0 "$(app_5353)"

rd_shot before_menu
# F10 opens the File menu with no row highlighted; the first Down lands
# on the first row, so ten reach "Serve", the tenth on a fresh notebook,
# and Return opens it. A wrong count opens another row, and the presence
# check below fails rather than passing on nothing.
rd_key F10
for _ in 1 2 3 4 5 6 7 8 9 10; do rd_key Down; done
rd_key Return
sleep 1
rd_shot panel_open
rd_note "panel opened: $(rd_diff before_menu panel_open) px changed (saved as panel_open.png)"
[ -n "${RD_KEEP:-}" ] && cp "$RD_WORK/panel_open.png" "$RD_KEEP/"

# The presence half: what makes the absence below an absence of a socket
# that was there.
rd_check_eq "one 5353 socket while the panel is open" 1 "$(app_5353_until 1 5)"
# What the first look settled to on this host, for a person to read.
sleep 3
rd_shot panel_settled
[ -n "${RD_KEEP:-}" ] && cp "$RD_WORK/panel_settled.png" "$RD_KEEP/"

rd_key Escape
# `Lister#close` returns at once and releases the socket off the frame's
# thread, so the release is waited for, within a bound.
rd_check_eq "none within 2 s of Escape" 0 "$(app_5353_until 0 2)"

exit "$RD_RC"
