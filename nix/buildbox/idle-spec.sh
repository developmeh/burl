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
  env BOX_NOW="$1" BUSY_DIRS="$2" BUSY_SSH="$3" \
    BUSY_DIRS_FINAL="${4-0}" BUSY_SSH_FINAL="${5-0}" \
    BUILDS_DIR="$work/builds" IDLE_STATE="$state" \
    POWEROFF="${POWEROFF_STUB:-touch $off}" \
    SSHD_STOP="$work/sshd-stop" SSHD_START="$work/sshd-start" \
    UPTIME="$work/uptime" BUILDBOX_IDLE_MINUTES=30 \
    bash -e "$idle_sh" >>"$work/log" 2>&1
}
fresh() { rm -rf "$state" "$off" "$sshd" "$work/builds"; }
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

# main.tf passes the script through templatefile and a Nix string.
# shellcheck disable=SC2016 # the dollar-brace is the literal searched for
if grep -qF '${' "$idle_sh" || grep -qF "''" "$idle_sh"; then
  bad "idle.sh's text" "it holds a dollar-brace or two single quotes, which templatefile or Nix would read"
else
  ok "idle.sh holds no dollar-brace and no doubled single quote"
fi

exit "$failed"
