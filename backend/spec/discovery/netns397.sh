#!/usr/bin/env bash
#
# Two network namespaces, a veth pair between them, and burl's prototype
# responder and browser on opposite ends of it (ticket #397).
#
# ## What this is for
#
# ADR-0034 §8 rejected a hand-rolled mDNS responder partly because it is
# "structurally untestable by this project's gate", measured on this host
# 2026-09-04: a nix build sandbox has only `lo`, `IP_ADD_MEMBERSHIP` on
# `224.0.0.251` fails ENODEV, and a datagram to the group fails
# ENETUNREACH.  Every one of those measurements reproduces exactly.  The
# conclusion drawn from them does not, because the thing that was not
# tried is **nesting**: `unshare(CLONE_NEWUSER|CLONE_NEWNET)` succeeds
# both here and inside a nix build sandbox, and inside that namespace the
# process is root with CAP_NET_ADMIN over a network stack it can build.
#
# So this script makes two machines out of one, with real interfaces, no
# root, and no daemon:
#
#     ns A  10.97.0.1  veth-a  <--->  veth-b  10.97.0.2  ns B
#            browser                            responder
#
# and the browser has to find the responder across it.  The sender's
# `IP_MULTICAST_LOOP` is irrelevant here for the same reason it was the
# whole question in the socat probe that found this: the two ends are in
# different network namespaces, so nothing either one sends can reach
# itself.
#
# **This script exits 0 inside a real `nix build`**, measured 2026-09-06
# with `crystal`, `iproute2` and `util-linux` as the derivation's only
# native build inputs.  That is the whole claim: not that multicast can
# be faked in the sandbox, but that this repository's gate can run the
# real responder and the real browser on two interfaces.
#
# ## What it still cannot answer
#
# Three things, and none of them is "does the socket work" -- see the
# header of `src/burl/discovery.cr`.  A veth pair has no Avahi competing
# for port 5353, no IGMP-snooping switch, no access point converting
# multicast to unicast, and no second machine that also wants to be
# called `paul`.
#
# ## Usage
#
#     backend/spec/discovery/netns397.sh [path-to-burl-discover397]
#
# The binary defaults to one built on the spot, which needs only
# `crystal` -- the discovery tree has no shard dependencies.
#
# ## Why it refuses rather than skips
#
# It depends on unprivileged user namespaces being enabled on this
# machine, which is host policy and not a flake input.  A harness that
# printed "skipped" when they are off would be #205's finding in a new
# place: a check that reports the same green whether or not it ran.  So
# an unavailable namespace is exit 1 with the reason, and the caller
# decides what that means.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
backend="$(cd "$here/../.." && pwd)"
bin="${1:-}"

die() { echo "netns397: $*" >&2; exit 1; }

command -v ip >/dev/null || die "iproute2 is not on PATH"
command -v unshare >/dev/null || die "util-linux's unshare is not on PATH"
command -v nsenter >/dev/null || die "util-linux's nsenter is not on PATH"

if ! unshare --user --map-root-user --net --pid --fork --kill-child --mount-proc true 2>/dev/null; then
  die "this machine will not give an unprivileged user namespace with a network
  namespace in it.  That is host policy (user.max_user_namespaces, or a
  hardened kernel), not something this script can arrange.  REFUSING rather
  than skipping: a harness that goes green without running is the failure
  #205 documented."
fi

if [ -z "$bin" ]; then
  bin="$(mktemp -t burl-discover397-XXXXXX)"
  # No `shards install`: `src/burl/discovery/` requires nothing but
  # Crystal's stdlib, which is the property that lets this run on the
  # other machine as well as this one.
  ( cd "$backend" && crystal build prototype/discovery397.cr -o "$bin" ) \
    || die "could not build prototype/discovery397.cr"
fi
[ -x "$bin" ] || die "$bin is not executable"

# `ip netns add` wants to bind-mount under /var/run/netns, which needs a
# writable /run -- and a nix build sandbox has none.  Naming the second
# namespace by the pid of a process living in it needs nothing mounted
# anywhere, so this works in both places.
export BIN="$bin"
export IP="$(command -v ip)"
export UNSHARE="$(command -v unshare)"
export NSENTER="$(command -v nsenter)"
export OUT="$(mktemp -d -t netns397-XXXXXX)"

"$UNSHARE" --user --map-root-user --net --pid --fork --kill-child --mount-proc bash -c '
set -uo pipefail

"$UNSHARE" --net sleep 120 &
bpid=$!
# A deadline and a condition, never a bare `pgrep -f` -- which on this
# machine matches the shell running it and every other agent besides.
for _ in $(seq 1 50); do
  [ -e "/proc/$bpid/ns/net" ] && break
  sleep 0.1
done
[ -e "/proc/$bpid/ns/net" ] || { echo "netns397: the second namespace never appeared" >&2; exit 1; }
inb() { "$NSENTER" --net=/proc/$bpid/ns/net --preserve-credentials "$@"; }

"$IP" link add veth-a type veth peer name veth-b            || exit 1
"$IP" link set veth-b netns "$bpid"                          || exit 1
"$IP" addr add 10.97.0.1/24 dev veth-a                       || exit 1
"$IP" link set veth-a up                                     || exit 1
"$IP" link set lo up
# Without this the join is ENODEV and the send is ENETUNREACH -- which is
# exactly what ADR-0034 SS8 measured in a sandbox that had no route to add.
"$IP" route add 224.0.0.0/4 dev veth-a                       || exit 1
inb "$IP" addr add 10.97.0.2/24 dev veth-b                   || exit 1
inb "$IP" link set veth-b up                                 || exit 1
inb "$IP" link set lo up
inb "$IP" route add 224.0.0.0/4 dev veth-b                   || exit 1

echo "netns397: A 10.97.0.1  <-- veth -->  10.97.0.2 B"

# nsenter by name, not through `inb`: a function run with `&` is a
# subshell, and `$!` would name it rather than the responder, so the kill
# below would miss the responder (netns-serve.sh arm 7, 2026-10-17).
"$NSENTER" --net=/proc/$bpid/ns/net --preserve-credentials "$BIN" advertise burl-397-responder 7373 \
  --address=10.97.0.2 \
  --fingerprint=SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA \
  > "$OUT/responder.log" 2>&1 &
rpid=$!
for _ in $(seq 1 50); do
  grep -q "advertising" "$OUT/responder.log" 2>/dev/null && break
  kill -0 "$rpid" 2>/dev/null || break
  sleep 0.1
done

"$BIN" browse 3 > "$OUT/browse.log" 2>&1
status=$?

kill "$rpid" 2>/dev/null
kill "$bpid" 2>/dev/null
wait "$rpid" 2>/dev/null
echo "--- responder (namespace B) ---"; cat "$OUT/responder.log"
echo "--- browser (namespace A) ---";   cat "$OUT/browse.log"
exit $status
'
status=$?

if [ $status -eq 0 ] && grep -q "http://10.97.0.2:7373" "$OUT/browse.log" 2>/dev/null; then
  echo "netns397: ok -- the browser found the responder across a veth pair"
  exit 0
fi
echo "netns397: FAILED (exit $status).  Logs under $OUT" >&2
exit 1
