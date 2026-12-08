#!/usr/bin/env bash
# Usage: bash nix/builders/wake-parity.sh <wrapper> <burl-route> <builders.toml>
#
# Plan 1352, slice S3 (AC 6 and 7): `burl-route wake <builder>` against the
# wrapper's own wake (~/.claude/burl-buildslot.sh, or the snapshot in
# testdata/), on the same stubbed world, and `burl-route plan`'s spill:
# probe. python3 must be on PATH (a UDP listener).
#
#   W  the packet. The wrapper's socat line, with a stub socat that keeps
#      its stdin and its arguments, against burl-route's native send,
#      caught by a UDP listener on loopback: the same 102 bytes, and the
#      wrapper's target is the builders file's wol_address.
#   D  the desktop's arms. Each world is run through the wrapper, whose
#      wake is the first thing a run does, then through `burl-route wake
#      desktop`, and both reduce to: how many packets went, what became
#      of the no-answer file (absent, touched or kept), and whether the
#      desktop answered.
#   A  the AWS box's arms, the same way: how many `box up`s ran and the
#      exit status (the wrapper's run is refused, exit 2, when its wake
#      fails). Two at once, a wrapper and burl-route, and two burl-routes,
#      share one `box up` through the boxup lock.
#   B  the bounds (AC 7b): a hung ask and a hung answers check end within
#      their stated seconds. The wrapper has no bound on its answers check
#      and is not run there.
#   S  the spill: line (AC 7a): `burl-route plan` probes the builder nix
#      may spill onto, and a hung one is reported within its bound. The
#      wrapper has no such probe, so only the plan is read.
#
# Every side effect is stubbed: its own slot dir, and a PATH of the stub
# dir plus coreutils, util-linux, sed and grep for the wrapper.
set -uo pipefail
W=${1:?wrapper}; R=${2:?burl-route}; CFG0=${3:?builders.toml}
H=$(mktemp -d); trap 'kill $(jobs -p) 2>/dev/null; rm -rf "$H"' EXIT
failed=0; cases=0
mkdir -p "$H/bin" "$H/slots"; touch "$H/key"
B=$(command -v bash)
# The builders file, with the AWS box's asks bounded at 2 s, so part B is
# quick. The desktop's address is set per part.
sed '/^wake = "aws"$/a ask_timeout = 2' "$CFG0" >"$H/cfg.toml"
CFG=$H/cfg.toml
cat >"$H/bin/ask" <<A
#!$B
echo ask >>"$H/calls"
n=\$(grep -c '^ask' "$H/calls")
s=\$(cat "$H/desk" 2>/dev/null)
case \$s in asleep-then-free) [ "\$n" -gt 2 ] && echo free ;; asleep-then-busy) [ "\$n" -gt 2 ] && echo "busy session 3" ;; asleep) ;; hang) sleep 30 ;; *) echo "\$s" ;; esac
A
# The watcher's renewing ask (DESKSLEEP), answered as ask is and logged as
# `hold`. Stubbed like the rest: the live wrapper's default is a real ssh.
sed 's/^echo ask >>/echo hold >>/' "$H/bin/ask" >"$H/bin/hold"
# Nothing may reach a real host: an ssh that is not stubbed (a default the
# harness forgot, as `hold` was) is logged here and fails, and the run
# fails at the end if anything called it.
printf '#!%s\necho "ssh $*" >>"%s/ssh.calls"\nexit 255\n' "$B" "$H" >"$H/bin/ssh"
printf '#!%s\necho path >>"%s/calls"\necho "Trusted: 1"\n' "$B" "$H" >"$H/bin/path"
printf '#!%s\necho wol >>"%s/calls"\n' "$B" "$H" >"$H/bin/wol"
printf '#!%s\necho answers >>"%s/calls"\n[ -e "%s/aws-hang" ] && sleep 30\n[ -e "%s/aws-up" ]\n' "$B" "$H" "$H" "$H" >"$H/bin/boxanswers"
printf '#!%s\necho boxup >>"%s/calls"\nsleep "${BOXUP_SLEEP:-0}"\n[ -n "${BOXUP_FAILS:-}" ] || touch "%s/aws-up"\n' "$B" "$H" "$H" >"$H/bin/boxup"
# The wrapper's socat, found by `command -v socat`: keeps what it was sent.
printf '#!%s\necho "$*" >"%s/socat.args"\ncat >"%s/wrapper.bytes"\n' "$B" "$H" "$H" >"$H/bin/socat"
for c in just nix make; do printf '#!%s\necho "run %s $*" >>"%s/calls"\n' "$B" "$c" "$H" >"$H/bin/$c"; done
chmod +x "$H/bin/"*
P="$H/bin:$(dirname "$(command -v flock)"):$(dirname "$(command -v seq)"):$(dirname "$(command -v sed)"):$(dirname "$(command -v grep)"):$(dirname "$(command -v timeout)")"
wenv() {
  env -i PATH="$P" HOME="$H" BURL_BUILD_KIND=boxcheck BURL_SLOT_DIR="$H/slots" BURL_DESK_KEY="$H/key" \
    BURL_DESK_ASK="$H/bin/ask" BURL_DESK_HOLD="$H/bin/hold" BURL_DESK_PATH="$H/bin/path" BURL_DESK_WOL="${WOLCMD-$H/bin/wol}" BURL_BOX_ANSWERS="$H/bin/boxanswers" BURL_BOX_UP="$H/bin/boxup" \
    BURL_DESK_WAKE_TIMEOUT="${WAKE:-30}" BURL_DESK_POLL=1 BURL_DESK_ASK_TIMEOUT="${ASKT:-10}" \
    BURL_BUILDERS="$CFG" BOXUP_FAILS="${BOXUP_FAILS:-}" BOXUP_SLEEP="${BOXUP_SLEEP:-0}" "$@"
}
c() { grep -c "^$1\$" "$H/calls" 2>/dev/null || true; }
ok() { cases=$((cases + 1)); echo "ok: $*"; }
# STOP_AT_FAIL=1 (mutants.sh, MUTANT-SPEED): stop at the first FAIL, since
# one red is all a mutant needs. The control never sets it.
bad() {
  cases=$((cases + 1)); echo "FAIL: $*"; failed=1
  [ -z "${STOP_AT_FAIL:-}" ] || { echo "stopped at the first FAIL (STOP_AT_FAIL), after $cases case(s)"; exit 1; }
}
now_ms() { echo $(($(date +%s%N) / 1000000)); }

# The world a case starts from.
miss=$H/slots/desk-noanswer
reset() {
  rm -f "$H/aws-up" "$H/aws-hang" "$H/calls" "$miss" "$H/slots/boxup"
  [ -z "${CACHED:-}" ] || touch "$miss"
  [ -z "${EXPIRED:-}" ] || touch -d "@$(($(date +%s) - 700))" "$miss"
  [ -z "${UP:-}" ] || touch "$H/aws-up"
  [ -z "${HANG:-}" ] || touch "$H/aws-hang"
  echo "$DESK" >"$H/desk"
  MTIME=$(stat -c %Y "$miss" 2>/dev/null || echo none)
}
missstate() {
  local m; m=$(stat -c %Y "$miss" 2>/dev/null || echo none)
  if [ "$m" = none ]; then echo absent; elif [ "$m" = "$MTIME" ]; then echo kept; else echo touched; fi
}

# --- W: the packet's bytes
cat >"$H/listen.py" <<'PY'
import os, socket, sys
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.bind(("127.0.0.1", 0))
with open(sys.argv[1] + ".tmp", "w") as f:
    f.write(str(s.getsockname()[1]))
os.rename(sys.argv[1] + ".tmp", sys.argv[1] + ".port")
s.settimeout(20)
d, _ = s.recvfrom(4096)
open(sys.argv[1], "wb").write(d)
PY
python3 "$H/listen.py" "$H/go.bytes" & lpid=$!
for _ in $(seq 100); do [ -e "$H/go.bytes.port" ] && break; sleep 0.1; done
port=$(cat "$H/go.bytes.port" 2>/dev/null)
want_addr=$(sed -n '/^wake = "wol"$/,/^\[\[/s/^wol_address = "\(.*\)"$/\1/p' "$CFG")
sed "s/^wol_address = .*/wol_address = \"127.0.0.1:$port\"/" "$H/cfg.toml" >"$H/cfg-lo.toml"
DESK=asleep; reset
WOLCMD= WAKE=2 wenv timeout 20 "$B" "$W" just check >"$H/out" 2>&1
reset
CFG=$H/cfg-lo.toml WOLCMD= WAKE=2 wenv "$R" wake desktop >"$H/gout" 2>&1; grc=$?
wait "$lpid"
if [ ! -s "$H/wrapper.bytes" ] || [ ! -s "$H/go.bytes" ]; then
  bad "W: a packet is missing (wrapper $(wc -c <"$H/wrapper.bytes" 2>/dev/null), burl-route $(wc -c <"$H/go.bytes" 2>/dev/null)); $(cat "$H/gout")"
elif ! cmp -s "$H/wrapper.bytes" "$H/go.bytes"; then
  bad "W: the packets differ: wrapper $(od -An -tx1 "$H/wrapper.bytes" | tr -d ' \n' | head -c 40)..., burl-route $(od -An -tx1 "$H/go.bytes" | tr -d ' \n' | head -c 40)..."
elif [ "$(cat "$H/socat.args")" != "-u - UDP-DATAGRAM:$want_addr,broadcast" ]; then
  bad "W: the wrapper sent to '$(cat "$H/socat.args")', the builders file says $want_addr"
elif [ "$grc" != 2 ]; then
  bad "W: burl-route wake exited $grc on a desktop that never answers"
else
  ok "W: the packet: $(wc -c <"$H/go.bytes") bytes, byte-identical, to $want_addr, broadcast"
fi

# --- D: the desktop's arms
darm() { # <name> <desk>
  local name=$1; DESK=$2
  reset
  wenv timeout 40 "$B" "$W" just check >"$H/out" 2>&1
  local answered=y; grep -q 'did not answer' "$H/out" && answered=n
  local bt="wol=$(c wol) miss=$(missstate) answered=$answered"
  reset
  wenv timeout 40 "$R" wake desktop >"$H/gout" 2>&1; local rc=$?
  answered=n; [ "$rc" = 0 ] && answered=y
  local pt="wol=$(c wol) miss=$(missstate) answered=$answered"
  local extra; extra=$(grep -v -e '^ask$' -e '^wol$' "$H/calls" 2>/dev/null | tr '\n' ';')
  if [ -n "$extra" ]; then bad "D: $name: burl-route wake desktop also called '$extra'"
  elif [ "$bt" = "$pt" ]; then ok "D: $name: $bt"
  else bad "D: $name"; echo "  wrapper:    $bt"; echo "  burl-route: $pt"; sed 's/^/    /' "$H/gout" "$H/out"; fi
}
darm "asleep, then free: one packet, answered" asleep-then-free
WAKE=2 darm "asleep for good: one packet, the miss remembered" asleep
CACHED=1 WAKE=2 darm "a remembered miss: no packet, kept" asleep
EXPIRED=1 WAKE=10 darm "a miss past its TTL, then busy: woken again, the miss cleared" asleep-then-busy
EXPIRED=1 WAKE=2 darm "a miss past its TTL, still asleep: touched again" asleep
CACHED=1 darm "free with a miss on file: a real answer clears it" free
CACHED=1 darm "an answer that is neither free nor busy: the miss kept" maybe
ASKT=1 WAKE=2 darm "a hung ask is cut off: one packet, the miss remembered" hang

# --- A: the AWS box's arms. The wrapper reaches its wake when the desktop
# has someone logged in.
aarm() { # <name>
  local name=$1; DESK="busy session 3"
  reset
  wenv timeout 40 "$B" "$W" just check >"$H/out" 2>&1; local brc=$?
  local bt="boxup=$(c boxup) rc=$brc"
  reset
  wenv timeout 40 "$R" wake aws >"$H/gout" 2>&1; local prc=$?
  local pt="boxup=$(c boxup) rc=$prc"
  if [ "$bt" = "$pt" ]; then ok "A: $name: $bt"
  else bad "A: $name"; echo "  wrapper:    $bt"; echo "  burl-route: $pt"; sed 's/^/    /' "$H/gout" "$H/out"; fi
}
aarm "down, box up works: one box up, exit 0"
UP=1 aarm "up: no box up, exit 0"
BOXUP_FAILS=1 aarm "down, box up fails: one box up, exit 2"
# Two at once share one box up: whichever takes the lock first wakes the
# box, the other asks again inside the lock and finds it up.
together() { # <name> <cmd-a...> -- <cmd-b...>
  local name=$1; shift; DESK="busy session 3"
  reset
  local a=() b=()
  while [ "$1" != -- ]; do a+=("$1"); shift; done; shift; b=("$@")
  BOXUP_SLEEP=1 wenv timeout 40 "${a[@]}" >"$H/out" 2>&1 & local p1=$!
  BOXUP_SLEEP=1 wenv timeout 40 "${b[@]}" >"$H/gout" 2>&1 & local p2=$!
  wait "$p1"; local r1=$?; wait "$p2"; local r2=$?
  if [ "$(c boxup)" = 1 ] && [ "$r1" = 0 ] && [ "$r2" = 0 ]; then ok "A: $name: one box up, both exit 0"
  else bad "A: $name: $(c boxup) box up(s), exits $r1 $r2"; sed 's/^/    /' "$H/out" "$H/gout"; fi
}
together "a wrapper and burl-route at once" "$B" "$W" just check -- "$R" wake aws
together "two burl-routes at once" "$R" wake aws -- "$R" wake aws

# --- B: the bounds
bounded() { # <name> <limit-s> <want-rc> <cmd...>
  local name=$1 limit=$2 want=$3; shift 3
  local t0; t0=$(now_ms)
  wenv timeout 60 "$@" >"$H/gout" 2>&1; local rc=$?
  local el=$(($(now_ms) - t0))
  if [ "$rc" = "$want" ] && [ "$el" -le $((limit * 1000)) ]; then ok "B: $name: exit $rc in $((el / 1000)).$((el % 1000 / 100)) s (bound $limit s)"
  else bad "B: $name: exit $rc (want $want) in $el ms (bound $limit s)"; sed 's/^/    /' "$H/gout"; fi
}
DESK=hang; reset
ASKT=1 WAKE=2 bounded "a hung ask, a 1-s ask and a 2-s wake" 10 2 "$R" wake desktop
DESK="busy session 3"; HANG=1 reset
bounded "an answers check that hangs, a 2-s ask_timeout" 9 2 "$R" wake aws
[ "$(c boxup)" = 1 ] || bad "B: the hung answers check should read as down, and wake once ($(c boxup))"

# --- S: the spill: line
spill() { # <name> <limit-s> <want-line> [DESK, UP, HANG via env]
  local name=$1 limit=$2 want=$3
  reset
  local t0; t0=$(now_ms)
  wenv "$R" plan boxcheck just check >"$H/plan" 2>&1; local rc=$?
  local el=$(($(now_ms) - t0)) got; got=$(sed -n 's/^spill: //p' "$H/plan")
  local acted; acted=$(grep -v -e '^ask$' -e '^path$' -e '^answers$' "$H/calls" 2>/dev/null | tr '\n' ';')
  if [ -n "$acted" ]; then bad "S: $name: the plan acted: $acted"
  elif [ "$got" = "$want" ] && [ "$rc" = 0 ] && [ "$el" -le $((limit * 1000)) ] && [ "$(tail -1 "$H/plan")" = "exit: 0" ]; then
    ok "S: $name: in $((el / 1000)).$((el % 1000 / 100)) s"
  else bad "S: $name: rc $rc in $el ms"; echo "  want: $want"; echo "  got:  $got"; sed 's/^/    /' "$H/plan"; fi
}
DESK=free UP=1 spill "desktop route, AWS up" 5 "aws answers within its 2-s bound; nix may build some of this run there"
DESK=free UP= spill "desktop route, AWS down" 5 "aws fails within its 2-s bound (no output); nix gets an error from it, not a hang"
DESK=free UP=1 HANG=1 spill "desktop route, AWS wedged" 5 "aws did not answer within 2 s; nix may hand it derivations and hang on them (ROUTEPIN)"
UP=1 DESK="busy session 3" spill "aws route: the desktop is the one probed" 5 "desktop answers within its 10-s bound; nix may build some of this run there"
UP= HANG=

if [ -s "$H/ssh.calls" ]; then
  echo "FAIL: a real ssh was reached (an unstubbed default): $(head -3 "$H/ssh.calls" | tr '\n' ';')"; failed=1
fi
echo "$cases case(s)"
exit $failed
