#!/usr/bin/env bash
# Usage: bash nix/builders/mutants.sh <repo-root> <wrapper> <builders.toml> <socket-maker>
#
# Shows that each rule is held by a test (plan 1352, slices S1 and S2):
# for every line of mutants.txt, mutate a copy of the source at that rule,
# then run `go test` and the harness for that side against it: parity.sh
# for burl-route, boxd-parity.sh for burl-boxd. A mutant must land
# (exactly its marked line changes), must compile, and must turn
# something red. A rule tagged "parity" or "boxd" has a bash counterpart,
# so that harness itself must go red. First an unmutated copy runs as the
# control, through both harnesses: all green, or the runner proves
# nothing about the mutants.
#
# Only what the harnesses read is copied: nix/builders, plus deskbox.sh,
# stat.sh and their specs, which boxd-parity.sh runs against burl-boxd.
# `go` must be on PATH, with its modules reachable (GOFLAGS=-mod=vendor
# and a vendor/ in nix/builders in the nix check; a module cache by hand).
set -uo pipefail
ROOT=$(cd "${1:?repo-root}" && pwd); W=${2:?wrapper}; MKSOCK=${4:?socket-maker}
CFG=$(cd "$(dirname "${3:?builders.toml}")" && pwd)/$(basename "$3")
T=$(mktemp -d); trap 'chmod -R u+w "$T"; rm -rf "$T"' EXIT
failed=0; n=0

stage() { # <dir>: the files the harnesses read, at their repo paths
  mkdir -p "$1/nix/deskbox" "$1/nix/buildbox"
  cp -r "$ROOT/nix/builders" "$1/nix/builders"
  cp "$ROOT/nix/deskbox/deskbox.sh" "$ROOT/nix/deskbox/deskbox-spec.sh" "$1/nix/deskbox/"
  cp "$ROOT/nix/buildbox/stat.sh" "$ROOT/nix/buildbox/stat-spec.sh" "$1/nix/buildbox/"
  chmod -R u+w "$1"
}

attempt() { # <dir> <side: route|boxd|both> -> go_red, h_red, go_names, h_names; 1 if it does not compile
  local d=$1 side=$2 m=$1/nix/builders
  (cd "$m" && go build -o "$d/burl-route.bin" ./cmd/burl-route && go build -o "$d/burl-boxd.bin" ./cmd/burl-boxd) >"$T/build.log" 2>&1 || return 1
  go_red=0; h_red=0; h_names=""
  (cd "$m" && go test -count=1 ./...) >"$T/go.log" 2>&1 || go_red=1
  go_names=$(grep -o -- '--- FAIL: [^ ]*' "$T/go.log" | sed 's/--- FAIL: //' | sort -u | tr '\n' ' ')
  if [ "$side" != boxd ]; then
    bash "$m/parity.sh" "$W" "$d/burl-route.bin" "$CFG" >"$T/h.log" 2>&1 || h_red=1
    h_names+=$(sed -n 's/^FAIL: \([^:]*\).*/\1/p' "$T/h.log" | tr '\n' ';')
  fi
  if [ "$side" != route ]; then
    (cd "$d" && bash nix/builders/boxd-parity.sh "$d/burl-boxd.bin" "$MKSOCK") >"$T/h.log" 2>&1 || h_red=1
    h_names+=$(sed -n 's/^FAIL: \(.\{0,60\}\).*/\1/p' "$T/h.log" | tr '\n' ';')
  fi
  return 0
}

stage "$T/control"
if ! attempt "$T/control" both || [ "$go_red" = 1 ] || [ "$h_red" = 1 ]; then
  echo "FAIL: control: the unmutated source is not green (go_red=${go_red:-?} harness_red=${h_red:-?}: ${h_names:-})"
  cat "$T/build.log" "$T/go.log" "$T/h.log" 2>/dev/null | tail -40
  exit 1
fi
echo "ok: control: the unmutated source passes go test, parity.sh and boxd-parity.sh"

while IFS=$'\t' read -r rule file expr needs; do
  case $rule in '' | '#'*) continue ;; esac
  n=$((n + 1))
  d=$T/m-$rule; stage "$d"
  f=$d/nix/builders/$file
  RULE=$rule perl -pi -e 'if (/\/\/ rule:\Q$ENV{RULE}\E$/) { '"$expr"' }' "$f"
  changed=$(diff "$ROOT/nix/builders/$file" "$f" | grep -c '^>' || true)
  if [ "$changed" != 1 ]; then echo "FAIL: $rule: the mutant did not land ($changed line(s) changed)"; failed=1; rm -rf "$d"; continue; fi
  case $file in *boxd*) side=boxd ;; *) side=route ;; esac
  if ! attempt "$d" "$side"; then echo "FAIL: $rule: the mutant does not compile"; sed 's/^/    /' "$T/build.log"; failed=1; rm -rf "$d"; continue; fi
  if [ "$go_red" = 0 ] && [ "$h_red" = 0 ]; then
    echo "FAIL: $rule: SURVIVED: go test and the $side harness both green"; failed=1
  elif { [ "$needs" = parity ] || [ "$needs" = boxd ]; } && [ "$h_red" = 0 ]; then
    echo "FAIL: $rule: go test red ($go_names) but the $side harness stayed green, and the rule has a bash counterpart"; failed=1
  else
    echo "ok: $rule: red; go test: ${go_names:-green}; $side harness: ${h_names:-green}"
  fi
  rm -rf "$d"
done <"$ROOT/nix/builders/mutants.txt"
echo "$n mutant(s)"
exit $failed
