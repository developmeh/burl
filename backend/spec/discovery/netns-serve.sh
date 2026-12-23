#!/usr/bin/env bash
#
# Two network namespaces, each running the real `burl-backend serve` and
# the `Lister` the Serve panel reads, and the acceptance criteria of plan
# 411's slice D1-1 checked across them:
#
#     ns A  10.97.0.1  veth-a  <--->  veth-b  10.97.0.2  ns B
#
#   1. absence: before anything serves, nothing holds UDP 5353 and the
#      list is empty, with this machine hearing its own question;
#   2. a host serving loopback holds no 5353 and advertises nothing;
#   3. A and B serving on LAN addresses see each other within one look,
#      and each hides itself, while without its fingerprint it lists
#      itself (the control);
#   4. a stopped B is withdrawn from A's list by its goodbye, about a
#      second later rather than at once;
#   5. with a nixos-fw-shaped rule dropping 5353 in A, A reports Filtered,
#      and with 5353 allowed it does not (the control);
#   6. a fetch from B on port 7374 writes A's recent_hosts, and with 5353
#      still dropped in A the probe lists B from that file, on 7374; with
#      5353 allowed, its LAN row and its recent row are one row, merged on
#      the fingerprint the fetch pinned;
#   7. a host whose hostname has no first label goes on serving, and
#      does not advertise;
#   8. a unicast question from off the link gets no answer, and the same
#      question from on it does. A third namespace, C, is routed to B
#      through A:
#
#          ns C  10.98.0.2  veth-c  <--->  veth-ac  10.98.0.1  ns A
#
#      so C can reach B's port 5353 the way a machine behind a router or
#      a VPN can, and is on none of B's subnets. 8b gives B an address
#      with a /0 mask, which must not make C on-link. 8c gives B a
#      WireGuard interface whose /24 holds C's address, which must not
#      make C on-link either: a tunnel's subnet is the VPN. The same /24
#      on veth-b, a broadcast link, does, which is the control.
#   9. B, serving on all interfaces, follows its address: when it moves,
#      A lists B at the new one once the old has missed two looks, one
#      row throughout, saying where it moved from; when B has none, it
#      stops advertising and goes on serving; when one returns, A lists B
#      at it (plan 411 slice D2).
#  10. B on two networks: a fourth namespace, D, on a second link that
#      appears while B serves, lists B at B's address on that link, and A
#      still lists B at its own. 10b puts a full-tunnel VPN on B's default
#      route, so the group routes into the tunnel, and A and D still list
#      B; 10c has B still list A behind it (plan 411 slice D3).
#
# Run by `checks.burl-discovery-netns` and by `just discovery397`. It
# refuses rather than skips when the namespaces are unavailable, for the
# reason netns397.sh gives. Nothing here touches a real interface: both
# stacks are private to the namespaces.
#
#     backend/spec/discovery/netns-serve.sh BURL_BACKEND DISCOVER397
#
# The inside runs as PID 1 of a PID namespace of its own
# (`--pid --fork --kill-child --mount-proc`), so however it ends, SIGKILL
# included, the kernel ends every process it started. Without it, a run
# killed before its EXIT trap left its last serve running in an orphaned
# namespace: 18 such serves were found on 2026-10-17, from runs a day old,
# beside 16 of netns397.sh's responders left the same way
# (netns-reap.sh is the arm that says so).
#
# BURL_BACKEND is a built `burl-backend` (`nix build .#burl-backend`);
# DISCOVER397 is `crystal build prototype/discovery397.cr`.
set -uo pipefail

die() { echo "netns-serve: $*" >&2; exit 1; }

if [ "${1:-}" != "--inside" ]; then
  backend="${1:-}"; discover="${2:-}"
  [ -x "$backend" ] || die "usage: $0 BURL_BACKEND DISCOVER397 (no burl-backend at '$backend')"
  [ -x "$discover" ] || die "usage: $0 BURL_BACKEND DISCOVER397 (no discover397 at '$discover')"
  for tool in ip unshare nsenter iptables ss; do
    command -v "$tool" >/dev/null || die "$tool is not on PATH"
  done
  unshare --user --map-root-user --net --pid --fork --kill-child --mount-proc true 2>/dev/null \
    || die "this machine will not give an unprivileged user namespace with a network namespace in it. REFUSING rather than skipping."
  # `NETNS_SERVE_OUT` names the log directory instead, for netns-reap.sh,
  # which has to know it while this is still running.
  out="${NETNS_SERVE_OUT:-$(mktemp -d -t netns-serve-XXXXXX)}"
  BACKEND="$(readlink -f "$backend")" DISCOVER="$(readlink -f "$discover")" OUT="$out" \
    unshare --user --map-root-user --net --pid --fork --kill-child --mount-proc bash "$0" --inside
  status=$?
  echo "netns-serve: logs under $out"
  exit $status
fi

# ---- inside: this shell is namespace A, root over its own stack ----

"$(command -v unshare)" --net sleep 600 &
bpid=$!
for _ in $(seq 1 50); do [ -e "/proc/$bpid/ns/net" ] && break; sleep 0.1; done
[ -e "/proc/$bpid/ns/net" ] || die "the second namespace never appeared"
inb() { nsenter --net="/proc/$bpid/ns/net" --preserve-credentials "$@"; }

ip link add veth-a type veth peer name veth-b || exit 1
ip link set veth-b netns "$bpid" || exit 1
ip addr add 10.97.0.1/24 dev veth-a && ip link set veth-a up && ip link set lo up || exit 1
ip route add 224.0.0.0/4 dev veth-a || exit 1
inb ip addr add 10.97.0.2/24 dev veth-b && inb ip link set veth-b up && inb ip link set lo up || exit 1
inb ip route add 224.0.0.0/4 dev veth-b || exit 1

fails=0
pids=()
check() { # check NAME CONDITION-COMMAND...
  local name=$1; shift
  if "$@"; then echo "PASS  $name"; else echo "FAIL  $name"; fails=$((fails + 1)); fi
}
cleanup() { for p in "${pids[@]}" "$bpid"; do kill "$p" 2>/dev/null; done; }
trap cleanup EXIT

# Each side has its own config directory, so its own host key and its own
# recent_hosts, as two machines would.
mkdir -p "$OUT/a" "$OUT/b"
# A runtime folder each, so the two serves' sockets do not share a name.
mkdir -m 700 "$OUT/a/run" "$OUT/b/run" || die "runtime folders"
XDG_CONFIG_HOME="$OUT/a/config" "$BACKEND" create "$OUT/a/notes.burl" >/dev/null || die "create A"
XDG_CONFIG_HOME="$OUT/b/config" "$BACKEND" create "$OUT/b/notes.burl" >/dev/null || die "create B"

holds_5353() { "$@" ss -lun | grep -q ':5353 '; }
watch_a() { "$DISCOVER" watch "$@" 2>>"$OUT/a/watch.err"; }
watch_b() { inb "$DISCOVER" watch "$@" 2>>"$OUT/b/watch.err"; }
# show_code SIDE: asks SIDE's serve for a code, which it shows only when
# asked, waiting for the serve to be there to ask.
show_code() {
  for _ in $(seq 1 100); do
    XDG_CONFIG_HOME="$OUT/$1/config" XDG_RUNTIME_DIR="$OUT/$1/run" "$BACKEND" code "$OUT/$1/notes.burl" >/dev/null 2>&1 && return 0
    sleep 0.1
  done
  return 1
}
# serve SIDE LOG ARGS...: starts a serve and waits for its host line.
serve() {
  local side=$1 log=$2; shift 2
  local run=()
  [ "$side" = b ] && run=(nsenter --net="/proc/$bpid/ns/net" --preserve-credentials)
  XDG_CONFIG_HOME="$OUT/$side/config" XDG_RUNTIME_DIR="$OUT/$side/run" "${run[@]}" "$BACKEND" serve "$OUT/$side/notes.burl" --print-code "$@" \
    >"$log" 2>&1 &
  last_pid=$!
  pids+=("$last_pid")
  show_code "$side"
  for _ in $(seq 1 100); do grep -q '^code ' "$log" 2>/dev/null && return 0; sleep 0.1; done
  echo "netns-serve: serve on $side never printed a code; its log:" >&2; cat "$log" >&2
  return 1
}
# Returns only once the pid is gone, so the next arm never meets a server
# still holding its port: INT, then TERM, then KILL, five seconds each.
stop() {
  local sig
  for sig in INT TERM KILL; do
    kill -"$sig" "$1" 2>/dev/null
    for _ in $(seq 1 50); do [ -e "/proc/$1" ] || return 0; sleep 0.1; done
  done
  echo "netns-serve: pid $1 outlived INT, TERM and KILL" >&2
  return 1
}
# The fingerprint a serve printed: its key pair's, "v2:...".
fp_of() { sed -n 's/^host \(v2:[^ ]*\).*/\1/p' "$1"; }

echo "netns-serve: A 10.97.0.1 <-- veth --> 10.97.0.2 B"

# 1. Absence.
check "1 nothing holds 5353 in A before serving" bash -c '! ss -lun | grep -q ":5353 "'
check "1 nothing holds 5353 in B before serving" bash -c "! nsenter --net=/proc/$bpid/ns/net --preserve-credentials ss -lun | grep -q ':5353 '"
watch_a 4 >"$OUT/1-a.txt"
check "1 A's list is empty and hears itself: Nothing" grep -q '^t=[0-9.]* state=Nothing rows=0' "$OUT/1-a.txt"

# 2. Loopback serving advertises nothing.
serve b "$OUT/2-b-serve.log" --bind=127.0.0.1 || exit 1
loop_pid=$last_pid
check "2 a loopback serve in B holds no 5353" bash -c "! nsenter --net=/proc/$bpid/ns/net --preserve-credentials ss -lun | grep -q ':5353 '"
watch_a 4 >"$OUT/2-a.txt"
# Every line, not any line: a leak that arrived after the first look
# would print Nothing first and a row later.
check "2 A lists nothing from a loopback serve, on any line" bash -c "! grep -q 'rows=[1-9]' '$OUT/2-a.txt'"
check "2 and its look ends on Nothing" grep -q '^t=[0-9.]* state=Nothing rows=0' "$OUT/2-a.txt"
stop "$loop_pid"

# 3. Both serve on the LAN and see each other within one look.
serve a "$OUT/3-a-serve.log" --bind=0.0.0.0 || exit 1
a_pid=$last_pid
serve b "$OUT/3-b-serve.log" --bind=0.0.0.0 || exit 1
b_pid=$last_pid
fp_a="$(fp_of "$OUT/3-a-serve.log")"; fp_b="$(fp_of "$OUT/3-b-serve.log")"
check "3 a LAN serve in B holds 5353 (presence control)" holds_5353 inb
watch_a 8 --own="$fp_a" >"$OUT/3-a.txt" &
wa=$!
watch_b 8 --own="$fp_b" >"$OUT/3-b.txt"
wait "$wa"
first_row_time() { awk '/rows=[1-9]/ { sub(/^t=/, "", $1); print $1; exit }' "$1"; }
within_look() { local t; t="$(first_row_time "$1")"; [ -n "$t" ] && awk -v t="$t" 'BEGIN { exit !(t < 3.0) }'; }
check "3 A lists B within one look ($(first_row_time "$OUT/3-a.txt")s)" within_look "$OUT/3-a.txt"
check "3 B lists A within one look ($(first_row_time "$OUT/3-b.txt")s)" within_look "$OUT/3-b.txt"
check "3 A's row for B is B's address, tagged LAN" grep -q 'http://10.97.0.2:7373 sources=Lan' "$OUT/3-a.txt"
check "3 B's row for A is A's address, tagged LAN" grep -q 'http://10.97.0.1:7373 sources=Lan' "$OUT/3-b.txt"
check "3 A hides itself" bash -c "! grep -q 'http://10.97.0.1:' '$OUT/3-a.txt'"
# The control for both "hides itself" arms: without --own, A lists its own
# advert, so the hiding above is the fingerprint filter's doing.
watch_a 4 >"$OUT/3-a-noown.txt"
check "3 control: without --own, A lists itself" grep -q 'http://10.97.0.1:7373 sources=Lan' "$OUT/3-a-noown.txt"
check "3 B hides itself" bash -c "! grep -q 'http://10.97.0.2:' '$OUT/3-b.txt'"
check "3 the name carries the suffix of B's fingerprint" grep -q " on .* (${fp_b:3:4}) http://10.97.0.2" "$OUT/3-a.txt"

# 4. B stops; its goodbye withdraws it from A's running list about a
# second later (`Lister::GOODBYE_GRACE`, RFC 6762 §10.1).
watch_a 9 --own="$fp_a" --epoch >"$OUT/4-a.txt" &
wa=$!
sleep 4
stopped_at="$(date +%s.%N)"
stop "$b_pid"
wait "$wa"
check "4 A listed B before it stopped" grep -q 'http://10.97.0.2:7373' "$OUT/4-a.txt"
check "4 A's list ends empty after B stopped, and says Nothing" bash -c "tail -n 1 '$OUT/4-a.txt' | grep -q 'state=Nothing rows=0'"
# The first empty list after B was listed, not the empty one the look
# starts with.
withdrawn_at="$(awk '/rows=[1-9]/ { seen = 1 } seen && /rows=0/ { sub(/^t=/, "", $1); print $1; exit }' "$OUT/4-a.txt")"
# Seconds from the stop to that empty list: watch's epoch line puts
# `stopped_at` on its t= axis.
epoch="$(sed -n 's/^epoch=//p' "$OUT/4-a.txt")"
gone_after="$(awk -v e="$epoch" -v t="$withdrawn_at" -v s="$stopped_at" \
  'BEGIN { if (e != "" && t != "") printf "%.2f", e + t - s }')"
# Not at once: B's goodbye leaves after `stopped_at`, and A keeps B for a
# second after hearing it. 0.9, not 1.0, because watch rounds t= to 0.1 s.
check "4 A keeps B through the goodbye's grace (gone ${gone_after}s after the stop)" \
  awk -v g="$gone_after" 'BEGIN { exit !(g != "" && g >= 0.9) }'
# A goodbye, not two misses, which would take two REASKs (30 s). Measured
# 1.00-1.06 s over seven runs at load 7-19 (2026-10-30), so 2 s leaves
# most of a second for a slow stop.
check "4 and drops B within 2 s of the stop" \
  awk -v g="$gone_after" 'BEGIN { exit !(g != "" && g < 2.0) }'
stop "$a_pid"

# 5. A nixos-fw-shaped INPUT chain in A: lo, ESTABLISHED/RELATED and the
# allow-listed TCP ports in, everything else dropped.
fw() {
  iptables -F INPUT && iptables -P INPUT DROP &&
    iptables -A INPUT -i lo -j ACCEPT &&
    iptables -A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT &&
    iptables -A INPUT -p tcp --dport 7373 -j ACCEPT &&
    iptables -A INPUT -p tcp --dport 7374 -j ACCEPT
}
serve b "$OUT/5-b-serve.log" --bind=0.0.0.0 || exit 1
b_pid=$last_pid
fw || die "iptables refused the nixos-fw-shaped rules. This kernel must have nf_tables, nft_compat, xt_conntrack and nf_conntrack available: the host must have them loaded, or allow them to autoload."
watch_a 4 >"$OUT/5-a-drop.txt"
check "5 with 5353 dropped, A reports Filtered" grep -q 'state=Filtered rows=0' "$OUT/5-a-drop.txt"
iptables -A INPUT -p udp --dport 5353 -j ACCEPT
watch_a 4 >"$OUT/5-a-open.txt"
check "5 control: with 5353 allowed, A is not Filtered and lists B" grep -q 'state=Listed rows=1' "$OUT/5-a-open.txt"
check "5 control: and never reports Filtered" bash -c "! grep -q Filtered '$OUT/5-a-open.txt'"
stop "$b_pid"

# 6. Port 7374: a fetch writes recent_hosts, and the probe lists B from it
# while 5353 is dropped again.
fw
serve b "$OUT/6-b-serve.log" --bind=10.97.0.2 --port=7374 || exit 1
b_pid=$last_pid
code="$(sed -n 's/^code \([0-9]*\).*/\1/p' "$OUT/6-b-serve.log" | tail -n 1)"
check "6 recent_hosts is absent before the fetch" bash -c "[ ! -e '$OUT/a/config/burl/recent_hosts' ]"
XDG_CONFIG_HOME="$OUT/a/config" "$BACKEND" fetch http://10.97.0.2:7374 "$OUT/a/pulled.burl" --code="$code" \
  >"$OUT/6-a-fetch.log" 2>&1
check "6 the fetch from B:7374 succeeded" grep -q 'sha256 verified' "$OUT/6-a-fetch.log"
check "6 the fetch wrote recent_hosts with port 7374" \
  grep -q '^10.97.0.2 7374 ' "$OUT/a/config/burl/recent_hosts"
# Through the file, read by the reader the panel's listing uses.
watch_a 4 --recent-file="$OUT/a/config/burl/recent_hosts" >"$OUT/6-a.txt"
check "6 with 5353 dropped, A still lists B, as recent, on 7374" \
  grep -q "http://10.97.0.2:7374 sources=Recent" "$OUT/6-a.txt"
check "6 and the LAN half says Filtered above it" grep -q 'state=Filtered rows=1' "$OUT/6-a.txt"

# 6b. With 5353 allowed, B is heard on the LAN as well, and the fetch
# above pinned its fingerprint in A's known_hosts. The panel attaches that
# pin to the recent host (`RecentHosts.recent`), and it is what makes the
# LAN row and the recent row one row.
iptables -A INPUT -p udp --dport 5353 -j ACCEPT
watch_a 4 --recent-file="$OUT/a/config/burl/recent_hosts" \
  --known-hosts="$OUT/a/config/burl/known_hosts" >"$OUT/6b-a.txt"
check "6b setup: the fetch pinned B in A's known_hosts, by the key B printed" \
  grep -qxF "10.97.0.2 $(fp_of "$OUT/6-b-serve.log")" "$OUT/a/config/burl/known_hosts"
check "6b B is one row, found both ways" grep -q 'http://10.97.0.2:7374 sources=Lan|Recent ' "$OUT/6b-a.txt"
check "6b and never two rows" bash -c "! grep -q 'rows=[2-9]' '$OUT/6b-a.txt'"
stop "$b_pid"

# 7. A hostname with no first label (".x") cannot be advertised. B goes on
# serving without the advert: the code is printed, the log says why, and a
# fetch from A succeeds.
iptables -F INPUT && iptables -P INPUT ACCEPT
# `hostname` refuses ".x" before asking the kernel, so this calls
# sethostname(2) itself: syscall 170 on x86_64 Linux, 161 on aarch64. 161
# has never been run (2026-10-17: only x86_64 has passed this arm), so the
# setup arm below names the number it used. On any other machine the call
# fails, and so does that arm.
case "$(uname -m)" in x86_64) nr=170 ;; aarch64) nr=161 ;; *) nr=-1 ;; esac
sethost='syscall('"$nr"', $ARGV[0], length $ARGV[0]) == 0 or die "sethostname: $!\n"'
# nsenter by name, not through `inb`: a shell function run with `&` is a
# subshell, and `$!` names that subshell, not the server it starts. Until
# 2026-10-17 this line used `inb`, so `stop` signalled the subshell and
# B's server outlived it, reparented to PID 1, still holding 7373 when the
# next arm served (measured: `$!` was comm `bash`, the server a separate
# pid). Called directly, nsenter execs unshare, which execs bash, which
# execs burl-backend, so `$!` is the server.
nsenter --net="/proc/$bpid/ns/net" --preserve-credentials unshare --uts bash -c "perl -e '$sethost' .x && echo hostname=\$(uname -n) && XDG_CONFIG_HOME='$OUT/b/config' XDG_RUNTIME_DIR='$OUT/b/run' exec '$BACKEND' serve '$OUT/b/notes.burl' --print-code --bind=0.0.0.0" \
  >"$OUT/7-b-serve.log" 2>&1 &
b_pid=$!
pids+=("$b_pid")
show_code b
for _ in $(seq 1 100); do grep -q '^code ' "$OUT/7-b-serve.log" 2>/dev/null && break; [ -e "/proc/$b_pid" ] || break; sleep 0.1; done
check "7 setup: B's hostname really is .x (sethostname as syscall $nr on $(uname -m))" grep -qx 'hostname=.x' "$OUT/7-b-serve.log"
check "7 B says it is not advertising" grep -q 'not advertising' "$OUT/7-b-serve.log"
code="$(sed -n 's/^code \([0-9]*\).*/\1/p' "$OUT/7-b-serve.log" | tail -n 1)"
# The fetch is the proof of serving: the code is printed by the main loop
# even when the HTTP fiber has died, so it proves nothing.
XDG_CONFIG_HOME="$OUT/a/config" timeout 20 "$BACKEND" fetch http://10.97.0.2:7373 "$OUT/a/pulled7.burl" --code="$code" \
  >"$OUT/7-a-fetch.log" 2>&1
check "7 B is still serving: a fetch from it succeeds" grep -q 'sha256 verified' "$OUT/7-a-fetch.log"
watch_a 4 >"$OUT/7-a.txt"
check "7 and A lists nothing from it" bash -c "! grep -q 'rows=[1-9]' '$OUT/7-a.txt'"
stop "$b_pid"

# 8. Off the link. C sits behind A, which forwards, and B routes C's
# subnet back through A, so a datagram from C reaches B's 5353 and B's
# answer could reach C. Only the on-link check stands between them.
"$(command -v unshare)" --net sleep 600 &
cpid=$!
pids+=("$cpid")
for _ in $(seq 1 50); do [ -e "/proc/$cpid/ns/net" ] && break; sleep 0.1; done
[ -e "/proc/$cpid/ns/net" ] || die "the third namespace never appeared"
inc() { nsenter --net="/proc/$cpid/ns/net" --preserve-credentials "$@"; }
ip link add veth-ac type veth peer name veth-c || exit 1
ip link set veth-c netns "$cpid" || exit 1
ip addr add 10.98.0.1/24 dev veth-ac && ip link set veth-ac up || exit 1
echo 1 > /proc/sys/net/ipv4/ip_forward || die "A will not forward (net.ipv4.ip_forward)"
inc ip addr add 10.98.0.2/24 dev veth-c && inc ip link set veth-c up && inc ip link set lo up || exit 1
inc ip route add default via 10.98.0.1 || exit 1
inb ip route add 10.98.0.0/24 via 10.97.0.1 || exit 1

serve b "$OUT/8-b-serve.log" --bind=0.0.0.0 || exit 1
b_pid=$last_pid
# The route, both ways, over TCP: a connect completes only if B's SYN-ACK
# came back to C through A. Without it, "no answer" below would be a
# missing route rather than a refusal.
check "8 setup: C reaches B through A (a TCP connect to 7373 completes)" \
  inc timeout 5 bash -c 'exec 3<>/dev/tcp/10.97.0.2/7373'
inc "$DISCOVER" ask 10.97.0.2 3 >"$OUT/8-c-ask.txt" 2>&1
check "8 an off-link asker in C gets no answer from B" grep -q '^no answer from 10.97.0.2' "$OUT/8-c-ask.txt"
# That the question arrived and was the check's to drop, not lost.
check "8 and B heard C's question and dropped it as off-link" \
  grep -q 'ignored a question from 10.98.0.2:[0-9]*: not on a directly attached subnet' "$OUT/8-b-serve.log"
"$DISCOVER" ask 10.97.0.2 3 >"$OUT/8-a-ask.txt" 2>&1
check "8 control: the same unicast question from A, on the link, is answered" \
  grep -q '^answered by 10.97.0.2: http://10.97.0.2:7373' "$OUT/8-a-ask.txt"

# 8b. An interface address with a /0 mask, which getifaddrs reports with
# netmask 0.0.0.0. Counted as a subnet it would contain every address and
# turn the check off. `noprefixroute`, so B's routing does not change and
# C's question still arrives. The wait outlasts the responder's one-second
# cache of the subnets, so the second question sees the new address.
inb ip addr add 10.99.0.2/0 dev veth-b noprefixroute || exit 1
check "8b setup: B has an address with a /0 mask" bash -c "nsenter --net=/proc/$bpid/ns/net --preserve-credentials ip -4 -o addr show dev veth-b | grep -q '10.99.0.2/0'"
sleep 1.5
inc "$DISCOVER" ask 10.97.0.2 3 >"$OUT/8b-c-ask.txt" 2>&1
check "8b with a /0 interface in B, C still gets no answer" grep -q '^no answer from 10.97.0.2' "$OUT/8b-c-ask.txt"
inb ip addr del 10.99.0.2/0 dev veth-b

# 8c. A point-to-point interface whose subnet holds C's address. Its
# "subnet" is the far side of a tunnel, so C must still get no answer
# (`OnLink.subnet_for` skips IFF_POINTOPOINT). WireGuard, because the
# sandbox has no /dev/net/tun for a tun device (measured 2026-10-29:
# `ip tuntap` fails there with "open: No such file or directory"), and a
# wireguard link needs only the kernel module. So a tun device itself is
# untested: this arm covers the flag test, not every point-to-point
# driver's flags. No peer and a /24: a
# peer address would give a /32 mask, and nothing but the peer would be
# inside it. `noprefixroute` as in 8b, so B still answers C through A.
dropped() { grep -c 'ignored a question from 10.98.0.2:[0-9]*: not on a directly attached subnet' "$OUT/8-b-serve.log"; }
inb ip link add wg-b type wireguard \
  || die "B cannot make a wireguard interface for arm 8c. The host kernel must have the wireguard module: load it with 'modprobe wireguard'."
inb ip addr add 10.98.0.5/24 dev wg-b noprefixroute && inb ip link set wg-b up || exit 1
check "8c setup: B has an up point-to-point interface holding 10.98.0.5/24" bash -c \
  "nsenter --net=/proc/$bpid/ns/net --preserve-credentials ip -o link show dev wg-b | grep -q '<[^>]*POINTOPOINT[^>]*,UP[,>]' &&
   nsenter --net=/proc/$bpid/ns/net --preserve-credentials ip -4 -o addr show dev wg-b | grep -q '10.98.0.5/24'"
before=$(dropped)
sleep 1.5
inc "$DISCOVER" ask 10.97.0.2 3 >"$OUT/8c-c-ask.txt" 2>&1
check "8c with C's subnet on a point-to-point interface in B, C still gets no answer" grep -q '^no answer from 10.97.0.2' "$OUT/8c-c-ask.txt"
check "8c and B heard C's question and dropped it as off-link" bash -c "[ \"\$(grep -c 'ignored a question from 10.98.0.2:[0-9]*: not on a directly attached subnet' '$OUT/8-b-serve.log')\" -gt $before ]"
inb ip link del wg-b
# The control: the same /24 on veth-b, which is not point-to-point, puts
# C on the link, so the refusal above is the flag's doing and not the
# subnet's shape.
inb ip addr add 10.98.0.5/24 dev veth-b noprefixroute || exit 1
sleep 1.5
inc "$DISCOVER" ask 10.97.0.2 3 >"$OUT/8c-c-ask-control.txt" 2>&1
check "8c control: the same /24 on veth-b, a broadcast link, and C is answered" \
  grep -q '^answered by 10.97.0.2: http://10.97.0.2:7373' "$OUT/8c-c-ask-control.txt"
inb ip addr del 10.98.0.5/24 dev veth-b
stop "$b_pid"

# 9. B serves on all interfaces and its address changes under it, as a
# laptop's does when it roams to another Wi-Fi network or onto a dock.
# B re-reads its address every 5 s (`Serve::Host::ADDRESS_POLL`).
# Removing veth-b's only address takes its 224/4 route with it, so the
# route is added again with the new address.
serve b "$OUT/9-b-serve.log" --bind=0.0.0.0 || exit 1
b_pid=$last_pid
# A moves the row at the end of the look in which the old address
# misses its second, about 39 s in: each look lasts 3 s
# (`Listing::LOOK`), and the next starts 15 s after it ends (`REASK`).
watch_a 50 >"$OUT/9-a.txt" &
wa=$!
sleep 4
inb ip -batch - <<'BATCH' || exit 1
addr del 10.97.0.2/24 dev veth-b
addr add 10.97.0.3/24 dev veth-b
route add 224.0.0.0/4 dev veth-b
BATCH
wait "$wa"
# The watch's final state: its lines from the last `t=` line on.
awk '/^t=/ { block = "" } { block = block $0 "\n" } END { printf "%s", block }' \
  "$OUT/9-a.txt" >"$OUT/9-a-last.txt"
check "9 A listed B at its first address before the change" grep -q 'http://10.97.0.2:7373 sources=Lan' "$OUT/9-a.txt"
check "9 A lists B at its new address after the change" grep -q 'http://10.97.0.3:7373 sources=Lan' "$OUT/9-a-last.txt"
check "9 and no longer at the old one" bash -c "! grep -q 'http://10.97.0.2:' '$OUT/9-a-last.txt'"
check "9 and says where it moved from" grep -q 'moved_from=10.97.0.2:7373' "$OUT/9-a-last.txt"
# The row moves: it is never two rows, and never gone in between.
check "9 B is one row on every line" bash -c "! grep -q 'rows=[2-9]' '$OUT/9-a.txt'"
check "9 B's row never empties between its two addresses" \
  awk '/rows=[1-9]/ { seen = 1 } seen && /rows=0/ { bad = 1 } END { exit bad }' "$OUT/9-a.txt"
check "9 B's log names the change" grep -q 'address changed from 10.97.0.2 to 10.97.0.3' "$OUT/9-b-serve.log"

# 9b. B loses its only address, and with it the route to the group: it
# stops advertising and goes on serving. A new address brings it back.
inb ip addr del 10.97.0.3/24 dev veth-b || exit 1
for _ in $(seq 1 80); do grep -q 'no route to the mDNS group' "$OUT/9-b-serve.log" && break; sleep 0.1; done
check "9b B says it is not advertising, with no route" grep -q 'not advertising: no route to the mDNS group' "$OUT/9-b-serve.log"
check "9b and holds no 5353" bash -c "! nsenter --net=/proc/$bpid/ns/net --preserve-credentials ss -lun | grep -q ':5353 '"
check "9b and its serve is still running" test -e "/proc/$b_pid"
inb ip -batch - <<'BATCH' || exit 1
addr add 10.97.0.4/24 dev veth-b
route add 224.0.0.0/4 dev veth-b
BATCH
watch_a 9 >"$OUT/9b-a.txt"
check "9b with an address again, A lists B at it" grep -q 'http://10.97.0.4:7373 sources=Lan' "$OUT/9b-a.txt"
check "9b B's log names the return" grep -q 'address changed from none to 10.97.0.4' "$OUT/9-b-serve.log"
stop "$b_pid"

# 10. B is on two networks at once, as a laptop on Wi-Fi with a dock on
# another network is: A's, and D's behind a second link that appears
# while B serves. D is a fourth namespace that knows only that link. B
# joins the group on every interface that can carry it, so each network
# lists B at B's address on it (plan 411 slice D3).
serve b "$OUT/10-b-serve.log" --bind=0.0.0.0 || exit 1
b_pid=$last_pid
"$(command -v unshare)" --net sleep 600 &
dpid=$!
pids+=("$dpid")
for _ in $(seq 1 50); do [ -e "/proc/$dpid/ns/net" ] && break; sleep 0.1; done
[ -e "/proc/$dpid/ns/net" ] || die "the fourth namespace never appeared"
ind() { nsenter --net="/proc/$dpid/ns/net" --preserve-credentials "$@"; }
watch_d() { ind "$DISCOVER" watch "$@" 2>>"$OUT/a/watch.err"; }
inb ip link add veth-bd type veth peer name veth-d || exit 1
inb ip link set veth-d netns "$dpid" || exit 1
inb ip addr add 10.96.0.1/24 dev veth-bd && inb ip link set veth-bd up || exit 1
ind ip addr add 10.96.0.2/24 dev veth-d && ind ip link set veth-d up && ind ip link set lo up || exit 1
ind ip route add 224.0.0.0/4 dev veth-d || exit 1
# The new link is joined at B's next address poll, 5 s at most.
watch_d 12 >"$OUT/10-d.txt"
watch_a 6 >"$OUT/10-a.txt"
check "10 D, on B's second network, lists B at its address there" grep -q 'http://10.96.0.1:7373 sources=Lan' "$OUT/10-d.txt"
check "10 A still lists B at its address on A's network" grep -q 'http://10.97.0.4:7373 sources=Lan' "$OUT/10-a.txt"
check "10 and A never sees B's address on D's network" bash -c "! grep -q '10.96.0.1' '$OUT/10-a.txt'"
check "10 B's log names the second network" grep -q 'address changed from 10.97.0.4 to 10.97.0.4, 10.96.0.1' "$OUT/10-b-serve.log"
stop "$b_pid"

# 10b. A full-tunnel VPN holds B's default route, and B has no route of
# its own for the group, as a laptop does not: the group follows the
# default route into the tunnel. B starts serving after the VPN is up.
# A WireGuard interface is point-to-point and carries no multicast, so
# it is never joined, and B stays on its two networks.
inb ip link add wg-vpn type wireguard \
  || die "B cannot make a wireguard interface for arm 10b. The host kernel must have the wireguard module: load it with 'modprobe wireguard'."
inb ip addr add 10.8.0.2/24 dev wg-vpn && inb ip link set wg-vpn up || exit 1
inb ip route del 224.0.0.0/4 dev veth-b || exit 1
inb ip route add default dev wg-vpn || exit 1
check "10b setup: in B the group routes into the VPN" bash -c \
  "nsenter --net=/proc/$bpid/ns/net --preserve-credentials ip route get 224.0.0.251 | grep -q 'dev wg-vpn'"
serve b "$OUT/10b-b-serve.log" --bind=0.0.0.0 || exit 1
b_pid=$last_pid
watch_a 6 >"$OUT/10b-a.txt"
watch_d 6 >"$OUT/10b-d.txt"
check "10b with the VPN on B's default route, A still lists B at its LAN address" grep -q 'http://10.97.0.4:7373 sources=Lan' "$OUT/10b-a.txt"
check "10b and D still lists B at its address there" grep -q 'http://10.96.0.1:7373 sources=Lan' "$OUT/10b-d.txt"
check "10b B never announces its VPN address" bash -c "! grep -q '10.8.0.2' '$OUT/10b-a.txt' '$OUT/10b-d.txt'"
stop "$b_pid"

# 10c. The same B, behind the same VPN, still lists what serves on its
# LAN: its Serve panel asks and listens on every interface too.
serve a "$OUT/10c-a-serve.log" --bind=0.0.0.0 || exit 1
a_pid=$last_pid
watch_b 6 >"$OUT/10c-b.txt"
check "10c with the VPN on B's default route, B lists A at its LAN address" grep -q 'http://10.97.0.1:7373 sources=Lan' "$OUT/10c-b.txt"
stop "$a_pid"

for f in "$OUT"/[0-9]-*.txt "$OUT"/10*-*.txt; do echo "--- $(basename "$f")"; cat "$f"; done
if [ "$fails" -eq 0 ]; then
  echo "netns-serve: ok -- every arm passed"
  exit 0
fi
echo "netns-serve: FAILED ($fails arm(s))"
exit 1
