#!/usr/bin/env bash
# Usage: bash nix/builders/mutants.sh <repo-root> <wrapper> <builders.toml> <socket-maker> [control|<rule>]
#
# Shows that each rule is held by a test (plan 1352, slices S1 and S2):
# for every line of mutants.txt, mutate a copy of the source at that rule,
# then run `go test` and the harness for that side against it: parity.sh
# and wake-parity.sh for burl-route's routing and its run (wake-parity.sh
# holds the spill: probe), wake-parity.sh alone for its wake (internal/wake), and
# boxd-parity.sh for burl-boxd. A mutant must land
# (exactly its marked line changes), must compile, and must turn
# something red. A rule tagged "parity" or "boxd" has a bash counterpart,
# so that harness itself must go red. First an unmutated copy runs as the
# control, through every harness: all green, or the runner proves
# nothing about the mutants. A mutant stops at its first red that counts
# (MUTANT-SPEED; attempt() says how), so a kill costs one red, not every
# harness run to the end.
#
# With a fifth argument it runs one piece only: `control` the control,
# or a rule's name that mutant alone (no control). The nix check runs
# each piece as its own derivation, side by side, and an aggregate
# requires them all (MUTANTSPLIT); with none, it runs everything here,
# one after another.
#
# Only what the harnesses read is copied: nix/builders, plus deskbox.sh,
# stat.sh, idle.sh and their specs, which boxd-parity.sh runs against burl-boxd.
# `go` must be on PATH, with its modules reachable (GOFLAGS=-mod=vendor
# and a vendor/ in nix/builders in the nix check; a module cache by hand).
set -uo pipefail
ROOT=$(cd "${1:?repo-root}" && pwd); W=${2:?wrapper}; MKSOCK=${4:?socket-maker}
CFG=$(cd "$(dirname "${3:?builders.toml}")" && pwd)/$(basename "$3")
ONLY=${5:-}
T=$(mktemp -d); trap 'chmod -R u+w "$T"; rm -rf "$T"' EXIT
failed=0; n=0

stage() { # <dir>: the files the harnesses read, at their repo paths
  mkdir -p "$1/nix/deskbox" "$1/nix/buildbox"
  cp -r "$ROOT/nix/builders" "$1/nix/builders"
  cp "$ROOT/nix/deskbox/deskbox.sh" "$ROOT/nix/deskbox/deskbox-spec.sh" "$1/nix/deskbox/"
  cp "$ROOT/nix/buildbox/stat.sh" "$ROOT/nix/buildbox/stat-spec.sh" "$ROOT/nix/buildbox/idle.sh" "$ROOT/nix/buildbox/idle-spec.sh" "$1/nix/buildbox/"
  chmod -R u+w "$1"
}

# wake-parity.sh's parts B and S time real waits against wall-clock
# limits, which load alone can break; the mutants run side by side. A
# red there counts only beside another: it sets h_timing, not h_red.
#
# A mutant stops at the first red that counts (MUTANT-SPEED): one red is
# all its verdict needs. A rule with no bash counterpart is killed by a
# red go test, and runs no harness at all. Otherwise its side's harnesses
# run in turn, each told to stop at its first FAIL (STOP_AT_FAIL=1), and
# the next runs only while none has gone red. A timing-only red is not
# one: the next harness still runs. The control (side "both") runs
# everything, to the end, and a mutant that survives has run everything
# too. Each harness runs only where it can see the mutant: parity.sh and
# wake-parity.sh for burl-route, wake-parity.sh alone for internal/wake,
# boxd-parity.sh alone for burl-boxd (which imports internal/boxd only).
attempt() { # <dir> <side: route|wake|boxd|both> [needs] -> go_red, h_red, h_timing, go_names, h_names; 1 if it does not compile
  local d=$1 side=$2 needs=${3:-} m=$1/nix/builders stop=1
  [ "$side" = both ] && stop=
  (cd "$m" && go build -o "$d/burl-route.bin" ./cmd/burl-route && go build -o "$d/burl-boxd.bin" ./cmd/burl-boxd) >"$T/build.log" 2>&1 || return 1
  go_red=0; h_red=0; h_timing=0; h_names=""
  # A mutant can make a test wait forever (draindeadline: a drain that never
  # reaches its deadline), and go test then waits out its own 10 min
  # default. A healthy package here finishes in seconds, so 2 min is the
  # bound: a hang past it fails as a timeout, which is red all the same.
  (cd "$m" && go test -count=1 -timeout 2m ./...) >"$T/go.log" 2>&1 || go_red=1
  go_names=$(grep -o -- '--- FAIL: [^ ]*' "$T/go.log" | sed 's/--- FAIL: //' | sort -u | tr '\n' ' ')
  if [ -n "$stop" ] && [ "$go_red" = 1 ] && [ -z "$needs" ]; then
    h_names="not run (go test red, and the rule has no bash counterpart)"
    return 0
  fi
  if [ "$side" = route ] || [ "$side" = both ]; then
    STOP_AT_FAIL=$stop bash "$m/parity.sh" "$W" "$d/burl-route.bin" "$CFG" >"$T/h.log" 2>&1 || h_red=1
    h_names+=$(sed -n 's/^FAIL: \([^:]*\).*/\1/p' "$T/h.log" | tr '\n' ';')
  fi
  if { [ "$side" = route ] || [ "$side" = wake ] || [ "$side" = both ]; } && { [ -z "$stop" ] || [ "$h_red" = 0 ]; }; then
    if ! STOP_AT_FAIL=$stop bash "$m/wake-parity.sh" "$W" "$d/burl-route.bin" "$CFG" >"$T/h.log" 2>&1; then
      # No FAIL line at all (it died) is a red, not a timing one.
      fails=$(grep '^FAIL: ' "$T/h.log")
      if [ -z "$fails" ] || grep -qvE '^FAIL: (B|S): ' <<<"$fails"; then h_red=1; else h_timing=1; fi
    fi
    h_names+=$(sed -n 's/^FAIL: \(.\{0,60\}\).*/\1/p' "$T/h.log" | tr '\n' ';')
  fi
  if [ "$side" = boxd ] || [ "$side" = both ]; then
    (cd "$d" && STOP_AT_FAIL=$stop bash nix/builders/boxd-parity.sh "$d/burl-boxd.bin" "$MKSOCK") >"$T/h.log" 2>&1 || h_red=1
    h_names+=$(sed -n 's/^FAIL: \(.\{0,60\}\).*/\1/p' "$T/h.log" | tr '\n' ';')
  fi
  return 0
}

if [ -z "$ONLY" ] || [ "$ONLY" = control ]; then
  stage "$T/control"
  if ! attempt "$T/control" both || [ "$go_red" = 1 ] || [ "$h_red" = 1 ] || [ "$h_timing" = 1 ]; then
    echo "FAIL: control: the unmutated source is not green (go_red=${go_red:-?} harness_red=${h_red:-?} timing_red=${h_timing:-?}: ${h_names:-})"
    cat "$T/build.log" "$T/go.log" "$T/h.log" 2>/dev/null | tail -40
    exit 1
  fi
  echo "ok: control: the unmutated source passes go test, parity.sh, wake-parity.sh and boxd-parity.sh"
  [ "$ONLY" = control ] && exit 0
fi

while IFS=$'\t' read -r rule file expr needs; do
  case $rule in '' | '#'*) continue ;; esac
  [ -n "$ONLY" ] && [ "$rule" != "$ONLY" ] && continue
  n=$((n + 1))
  d=$T/m-$rule; stage "$d"
  f=$d/nix/builders/$file
  RULE=$rule perl -pi -e 'if (/\/\/ rule:\Q$ENV{RULE}\E$/) { '"$expr"' }' "$f"
  changed=$(diff "$ROOT/nix/builders/$file" "$f" | grep -c '^>' || true)
  if [ "$changed" != 1 ]; then echo "FAIL: $rule: the mutant did not land ($changed line(s) changed)"; failed=1; rm -rf "$d"; continue; fi
  case $file in *boxd*) side=boxd ;; internal/wake/*) side=wake ;; *) side=route ;; esac
  if ! attempt "$d" "$side" "$needs"; then echo "FAIL: $rule: the mutant does not compile"; sed 's/^/    /' "$T/build.log"; failed=1; rm -rf "$d"; continue; fi
  if [ "$go_red" = 0 ] && [ "$h_red" = 0 ] && [ "$h_timing" = 1 ]; then
    echo "FAIL: $rule: red only on wake-parity's timing parts ($h_names), which load alone can break"; failed=1
  elif [ "$go_red" = 0 ] && [ "$h_red" = 0 ]; then
    echo "FAIL: $rule: SURVIVED: go test and the $side harness both green"; failed=1
  elif { [ "$needs" = parity ] || [ "$needs" = boxd ]; } && [ "$h_red" = 0 ]; then
    echo "FAIL: $rule: go test red ($go_names) but the $side harness stayed green, and the rule has a bash counterpart"; failed=1
  else
    echo "ok: $rule: red; go test: ${go_names:-green}; $side harness: ${h_names:-green}"
  fi
  rm -rf "$d"
done <"$ROOT/nix/builders/mutants.txt"
if [ -n "$ONLY" ] && [ "$n" = 0 ]; then echo "FAIL: $ONLY: not a rule in mutants.txt"; exit 1; fi
echo "$n mutant(s)"
exit $failed
