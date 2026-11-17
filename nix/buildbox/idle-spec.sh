#!/usr/bin/env bash
# idle-spec.sh IDLE_SH: the build box's idle auto-down, run off the box
# with a fake clock (checks.burl-buildbox-idle). Every probe but one, the
# power-off and sshd are stubbed, so it decides what idle.sh would do and
# does none of it. Each run is `bash -e`, as NixOS runs a `script`.
# Exits 1 if any case goes wrong, naming it.
set -uo pipefail
idle_sh="$1"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
state="$work/last-busy"
off="$work/powered-off"
sshd="$work/sshd"
t0=1700000000
failed=0
printf '#!/bin/sh\necho stop >>"%s"\n' "$sshd" >"$work/sshd-stop"
printf '#!/bin/sh\necho start >>"%s"\n' "$sshd" >"$work/sshd-start"
chmod +x "$work/sshd-stop" "$work/sshd-start"

# run AT DIRS SSH [DIRS_FINAL SSH_FINAL]: idle.sh once at time AT. An
# empty DIRS makes idle.sh count $work/builds for real.
run() {
  local before rc
  before=$(wc -l <"$work/log" 2>/dev/null || echo 0)
  env BOX_NOW="$1" BUSY_DIRS="$2" BUSY_SSH="$3" \
    BUSY_DIRS_FINAL="${4-0}" BUSY_SSH_FINAL="${5-0}" \
    BUILDS_DIR="$work/builds" IDLE_STATE="$state" \
    POWEROFF="${POWEROFF_STUB:-touch $off}" \
    SSHD_STOP="$work/sshd-stop" SSHD_START="$work/sshd-start" \
    UPTIME="$work/uptime" BUILDBOX_IDLE_MINUTES=30 \
    KWIKE_POST="${KWIKE_POST_STUB-$work/post-stub}" KWIKE_SOCKET="${KWIKE_SOCKET_STUB:-$work/no-kwike.sock}" \
    bash -e "$idle_sh" >>"$work/log" 2>&1
  rc=$?
  # IDLE_SPEC_TRANSCRIPT: append each run's arguments, exit status, the
  # lines it logged, and what it left (last-busy, sshd calls, the post and
  # power-off order, whether it powered off), with the scratch dir written
  # as WORK, so nix/builders/boxd-parity.sh can compare idle.sh with
  # burl-boxd byte for byte (plan 1352, S3). curl's own diagnostics are
  # left out: burl-boxd posts natively, and its failure line is the same.
  if [ -n "${IDLE_SPEC_TRANSCRIPT:-}" ]; then
    {
      echo "== run $* rc=$rc"
      tail -n +"$((before + 1))" "$work/log" | grep -v '^curl: ' | sed "s|$work|WORK|g"
      echo "-- last-busy"; cat "$state" 2>/dev/null
      echo "-- sshd"; cat "$sshd" 2>/dev/null
      echo "-- order"; cat "$work/order" 2>/dev/null
      echo "-- off $([ -e "$off" ] && echo yes || echo no)"
    } >>"$IDLE_SPEC_TRANSCRIPT"
  fi
  return $rc
}
fresh() { rm -rf "$state" "$off" "$sshd" "$work/builds" "$work/order"; }
# The buildbox.stopping post, stubbed: it and the power-off append to
# $work/order, so a case can read which came first. KWIKE_POST_STUB set
# to empty runs idle.sh's own curl post instead.
printf '#!/bin/sh\n{ printf "post "; cat; echo; } >>"%s"\n' "$work/order" >"$work/post-stub"
printf '#!/bin/sh\necho poweroff >>"%s"\ntouch "%s"\n' "$work/order" "$off" >"$work/poweroff-stub"
chmod +x "$work/post-stub" "$work/poweroff-stub"
sshd_calls() { [ -e "$sshd" ] && tr '\n' ' ' <"$sshd" | sed 's/ $//' || echo none; }
ok() { echo "ok: $1"; }
bad() { echo "FAIL: $1: $2"; failed=1; }
expect() { # case-name on|kept [state-value]
  local got=kept
  [ -e "$off" ] && got=on
  if [ "$got" != "$2" ]; then
    bad "$1" "expected $([ "$2" = on ] && echo 'power-off' || echo 'kept'), got $([ "$got" = on ] && echo 'power-off' || echo 'kept')"
  elif [ -n "${3:-}" ] && [ "$(cat "$state")" != "$3" ]; then
    bad "$1" "last-busy is $(cat "$state"), expected $3"
  else
    ok "$1"
  fi
}

fresh; run $t0 0 0
expect "a box just booted (no state) counts as busy" kept $t0

fresh; echo $t0 >"$state"; run $((t0 + 1799)) 0 0
expect "idle 29:59 is kept" kept $t0

fresh; echo $t0 >"$state"; run $((t0 + 1800)) 0 0
expect "idle the whole 30:00 powers off" on

fresh; echo $t0 >"$state"; run $((t0 + 1799)) 1 0; run $((t0 + 1800)) 0 0
expect "a build at 29:59 keeps the box at 30:00" kept $((t0 + 1799))
run $((t0 + 1799 + 1799)) 0 0
expect "and still at 59:58" kept $((t0 + 1799))
run $((t0 + 1799 + 1800)) 0 0
expect "and powers off once 30:00 has passed since that build" on

fresh; echo $t0 >"$state"; run $((t0 + 900)) 0 1
expect "an ssh session alone counts as busy" kept $((t0 + 900))

fresh; echo $t0 >"$state"; run $((t0 + 1800)) 0 0 1 0
expect "a build dir at the final check keeps the box" kept $((t0 + 1800))

fresh; echo $t0 >"$state"; run $((t0 + 1800)) 0 0 0 1
expect "an ssh session at the final check keeps the box" kept $((t0 + 1800))

# The build-dir probe for real, under `bash -e`: a missing directory is no
# builds, not an exit.
fresh; echo $t0 >"$state"; run $((t0 + 1800)) "" 0 "" 0
expect "the real probe, /nix/var/nix/builds missing: powers off" on
fresh; mkdir -p "$work/builds"; echo $t0 >"$state"; run $((t0 + 1800)) "" 0 "" 0
expect "the real probe, the directory empty: powers off" on
fresh; mkdir -p "$work/builds/b1"; echo $t0 >"$state"; run $((t0 + 1800)) "" 0 "" 0
expect "the real probe, a build in it: kept" kept $((t0 + 1800))

# sshd is stopped before the final check, so nothing new connects between
# it and the power-off, and started again when the box is kept.
fresh; echo $t0 >"$state"; run $((t0 + 1800)) 0 0
if [ "$(sshd_calls)" = stop ]; then ok "idle: sshd stopped before the power-off, not started"; else bad "idle: sshd" "calls were: $(sshd_calls)"; fi
fresh; echo $t0 >"$state"; run $((t0 + 1800)) 0 0 0 1
if [ "$(sshd_calls)" = "stop start" ]; then ok "busy at the final check: sshd stopped, then started again"; else bad "busy at the final check: sshd" "calls were: $(sshd_calls)"; fi
fresh; echo $t0 >"$state"; run $((t0 + 900)) 0 0
if [ "$(sshd_calls)" = none ]; then ok "inside the window: sshd untouched"; else bad "inside the window: sshd" "calls were: $(sshd_calls)"; fi
fresh; echo $t0 >"$state"; POWEROFF_STUB=false run $((t0 + 1800)) 0 0
if [ "$(sshd_calls)" = "stop start" ]; then ok "a power-off that fails starts sshd again"; else bad "a failed power-off: sshd" "calls were: $(sshd_calls)"; fi

# The clock is uptime, read from the uptime file when BOX_NOW is unset.
fresh; echo 0 >"$state"; echo "1799.99 5000.00" >"$work/uptime"; run "" 0 0
expect "uptime 1799.99 s after a busy reading at 0: kept" kept 0
echo "1800.01 5000.00" >"$work/uptime"; run "" 0 0
expect "uptime 1800.01 s: powers off" on

# The exit status says what the tick did (plan 1352, S4c), which the box's
# idle unit reads: 0, checked; 1, the power-off failed (never tried twice
# in a tick); 3, no decision, and the unit runs its fallback.
fresh; echo $t0 >"$state"; POWEROFF_STUB=false run $((t0 + 1800)) 0 0; rc=$?
if [ "$rc" = 1 ]; then ok "a power-off that fails exits 1"; else bad "a failed power-off's exit" "rc $rc"; fi
for u in missing empty; do
  fresh; echo 0 >"$state"; rm -f "$work/uptime"; [ $u = empty ] && : >"$work/uptime"
  run "" 0 0; rc=$?
  if [ "$rc" = 3 ] && [ "$(cat "$state")" = 0 ] && [ ! -e "$off" ] && [ "$(sshd_calls)" = none ] && tail -1 "$work/log" | grep -q 'cannot read the uptime file .*, so no decision'; then
    ok "an uptime file that is $u: exit 3, no decision, nothing touched"
  else
    bad "an uptime file that is $u" "rc $rc, last-busy $(cat "$state"), off $([ -e "$off" ] && echo yes || echo no), log: $(tail -1 "$work/log")"
  fi
done
echo "1800.01 5000.00" >"$work/uptime"

# buildbox.stopping (plan 1272, slice 3): posted after the final check
# and before the power-off, only on the way down, and never in its way.
fresh; echo $t0 >"$state"; POWEROFF_STUB="$work/poweroff-stub" run $((t0 + 1800)) 0 0
want="post {\"type\":\"buildbox.stopping\",\"payload\":{\"idle_s\":1800,\"limit_minutes\":30,\"uptime_s\":$((t0 + 1800))}}
poweroff"
if [ "$(cat "$work/order" 2>/dev/null)" = "$want" ]; then ok "powering off: buildbox.stopping is posted first, with idle, limit and uptime"; else bad "the stopping post" "order was: $(cat "$work/order" 2>/dev/null)"; fi
fresh; echo $t0 >"$state"; run $((t0 + 1800)) 0 0 0 1
if [ ! -e "$work/order" ]; then ok "kept at the final check: nothing posted"; else bad "kept at the final check" "posted: $(cat "$work/order")"; fi
fresh; echo $t0 >"$state"; run $((t0 + 900)) 0 0
if [ ! -e "$work/order" ]; then ok "inside the window: nothing posted"; else bad "inside the window" "posted: $(cat "$work/order")"; fi
fresh; echo $t0 >"$state"; KWIKE_POST_STUB=false run $((t0 + 1800)) 0 0
expect "a post that fails: powers off anyway" on
if tail -1 "$work/log" | grep -q 'could not post buildbox.stopping'; then ok "and says it could not post"; else bad "a failed post's message" "$(tail -1 "$work/log")"; fi

# idle.sh's own post, curl to the kwike socket: to no socket it fails at
# once and the box powers off; to a listener it sends the event as
# kwike's POST /events takes it; to one that never answers, curl gives up
# at 5 s and the box powers off.
cat >"$work/listen.py" <<'EOF'
import socket, sys, time
path, mode, out = sys.argv[1], sys.argv[2], sys.argv[3]
s = socket.socket(socket.AF_UNIX)
s.bind(path)
s.listen(1)
# Bounded, so a run that never posts (or stops mid-request) fails the
# case instead of hanging the harness: a mutant did, for hours.
s.settimeout(20)
c, _ = s.accept()
c.settimeout(20)
def more():
    b = c.recv(4096)
    if not b:
        sys.exit("the client closed before a whole request")
    return b
data = b""
while b"\r\n\r\n" not in data:
    data += more()
head, body = data.split(b"\r\n\r\n", 1)
length = [int(l.split(b":")[1]) for l in head.split(b"\r\n") if l.lower().startswith(b"content-length")][0]
while len(body) < length:
    body += more()
open(out, "wb").write(head + b"\n\n" + body)
if mode == "ok":
    c.sendall(b"HTTP/1.1 201 Created\r\nContent-Length: 2\r\n\r\n{}")
else:
    time.sleep(30)
c.close()
EOF
listen() { # mode: starts the listener on $work/k.sock, waits for it
  rm -f "$work/k.sock" "$work/req"
  python3 "$work/listen.py" "$work/k.sock" "$1" "$work/req" &
  listener=$!
  for _ in $(seq 50); do [ -S "$work/k.sock" ] && return 0; sleep 0.1; done
  return 1
}
fresh; echo $t0 >"$state"; t1=$SECONDS
KWIKE_POST_STUB="" KWIKE_SOCKET_STUB="$work/absent.sock" run $((t0 + 1800)) 0 0
took=$((SECONDS - t1))
expect "curl to no socket: powers off anyway" on
if [ "$took" -le 2 ]; then ok "and does not wait (${took}s)"; else bad "curl to no socket" "took ${took}s"; fi
# The failure is reported, not swallowed: curl's own failure must reach
# post_stopping's caller (burl-support-3's mutant s4, `curl … || true`,
# passed every arm above).
if tail -1 "$work/log" | grep -q 'could not post buildbox.stopping to kwike; powering off anyway'; then
  ok "and logs that it could not post"
else
  bad "curl to no socket: the log" "last line: $(tail -1 "$work/log")"
fi
fresh; echo $t0 >"$state"; listen ok
KWIKE_POST_STUB="" KWIKE_SOCKET_STUB="$work/k.sock" run $((t0 + 1800)) 0 0
wait "$listener" 2>/dev/null
expect "curl to a listener: powers off" on
if head -1 "$work/req" | grep -q '^POST /events HTTP' && grep -qi '^content-type: *application/json' "$work/req" \
  && [ "$(tail -1 "$work/req")" = "{\"type\":\"buildbox.stopping\",\"payload\":{\"idle_s\":1800,\"limit_minutes\":30,\"uptime_s\":$((t0 + 1800))}}" ]; then
  ok "and posted the event as POST /events, JSON"
else
  bad "the posted request" "$(tr '\n' '|' <"$work/req" 2>/dev/null)"
fi
fresh; echo $t0 >"$state"; listen hang; t1=$SECONDS
KWIKE_POST_STUB="" KWIKE_SOCKET_STUB="$work/k.sock" run $((t0 + 1800)) 0 0
took=$((SECONDS - t1))
kill "$listener" 2>/dev/null; wait "$listener" 2>/dev/null
expect "a kwike that never answers: powers off anyway" on
if [ "$took" -ge 4 ] && [ "$took" -le 7 ]; then ok "after curl's 5 s bound (${took}s)"; else bad "a kwike that never answers" "took ${took}s"; fi

# main.tf passes the script through templatefile and a Nix string.
# shellcheck disable=SC2016 # the dollar-brace is the literal searched for
if grep -qF '${' "$idle_sh" || grep -qF "''" "$idle_sh"; then
  bad "idle.sh's text" "it holds a dollar-brace or two single quotes, which templatefile or Nix would read"
else
  ok "idle.sh holds no dollar-brace and no doubled single quote"
fi

exit "$failed"
