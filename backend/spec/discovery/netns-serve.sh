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
#   4. a stopped B is withdrawn from A's list by its goodbye;
#   5. with a nixos-fw-shaped rule dropping 5353 in A, A reports Filtered,
#      and with 5353 allowed it does not (the control);
#   6. a fetch from B on port 7374 writes A's recent_hosts, and with 5353
#      still dropped in A the probe lists B from that file, on 7374; with
#      5353 allowed, its LAN row and its recent row are one row, merged on
#      the fingerprint the fetch pinned;
#   7. a host whose hostname has no first label goes on serving, and
#      does not advertise.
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
XDG_CONFIG_HOME="$OUT/a/config" "$BACKEND" create "$OUT/a/notes.burl" >/dev/null || die "create A"
XDG_CONFIG_HOME="$OUT/b/config" "$BACKEND" create "$OUT/b/notes.burl" >/dev/null || die "create B"

holds_5353() { "$@" ss -lun | grep -q ':5353 '; }
watch_a() { "$DISCOVER" watch "$@" 2>>"$OUT/a/watch.err"; }
watch_b() { inb "$DISCOVER" watch "$@" 2>>"$OUT/b/watch.err"; }
# serve SIDE LOG ARGS...: starts a serve and waits for its host line.
serve() {
  local side=$1 log=$2; shift 2
  local run=()
  [ "$side" = b ] && run=(nsenter --net="/proc/$bpid/ns/net" --preserve-credentials)
  XDG_CONFIG_HOME="$OUT/$side/config" "${run[@]}" "$BACKEND" serve "$OUT/$side/notes.burl" "$@" \
    >"$log" 2>&1 &
  last_pid=$!
  pids+=("$last_pid")
  for _ in $(seq 1 100); do grep -q '^code ' "$log" 2>/dev/null && return 0; sleep 0.1; done
  echo "netns-serve: serve on $side never printed a code; its log:" >&2; cat "$log" >&2
  return 1
}
stop() { kill -INT "$1" 2>/dev/null; for _ in $(seq 1 50); do [ -e "/proc/$1" ] || return 0; sleep 0.1; done; kill "$1"; }
fp_of() { sed -n 's/^host \(SHA256:[^ ]*\).*/\1/p' "$1"; }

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
check "3 the name carries the suffix of B's fingerprint" grep -q " on .* (${fp_b:7:4}) http://10.97.0.2" "$OUT/3-a.txt"

# 4. B stops; its goodbye withdraws it from A's running list.
watch_a 9 --own="$fp_a" >"$OUT/4-a.txt" &
wa=$!
sleep 4
stop "$b_pid"
wait "$wa"
check "4 A listed B before it stopped" grep -q 'http://10.97.0.2:7373' "$OUT/4-a.txt"
check "4 A's list ends empty after B stopped, and says Nothing" bash -c "tail -n 1 '$OUT/4-a.txt' | grep -q 'state=Nothing rows=0'"
# The first empty list after B was listed, not the empty one the look
# starts with.
withdrawn_at="$(awk '/rows=[1-9]/ { seen = 1 } seen && /rows=0/ { sub(/^t=/, "", $1); print $1; exit }' "$OUT/4-a.txt")"
# A goodbye, not two misses: two misses would take two REASKs, 30 s.
check "4 withdrawn by the goodbye, not by misses (at ${withdrawn_at}s)" \
  awk -v t="$withdrawn_at" 'BEGIN { exit !(t != "" && t < 7.0) }'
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
check "6b setup: the fetch pinned B in A's known_hosts" grep -q "^10.97.0.2 $(fp_of "$OUT/6-b-serve.log")" "$OUT/a/config/burl/known_hosts"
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
inb unshare --uts bash -c "perl -e '$sethost' .x && echo hostname=\$(uname -n) && XDG_CONFIG_HOME='$OUT/b/config' exec '$BACKEND' serve '$OUT/b/notes.burl' --bind=0.0.0.0" \
  >"$OUT/7-b-serve.log" 2>&1 &
b_pid=$!
pids+=("$b_pid")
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

for f in "$OUT"/[0-9]-*.txt; do echo "--- $(basename "$f")"; cat "$f"; done
if [ "$fails" -eq 0 ]; then
  echo "netns-serve: ok -- every arm passed"
  exit 0
fi
echo "netns-serve: FAILED ($fails arm(s))"
exit 1
