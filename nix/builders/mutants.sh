#!/usr/bin/env bash
# Usage: bash nix/builders/mutants.sh <src> <wrapper> <builders.toml>
#
# Shows that each routing rule is held by a test (plan 1352, slice S1):
# for every line of mutants.txt, mutate a copy of <src> at that rule,
# then run `go test` and the parity harness against it. A mutant must
# land (exactly its marked line changes), must compile, and must turn
# something red; a rule marked "parity" must turn the parity harness red
# itself, since it has a bash counterpart the harness compares against.
# First an unmutated copy runs as the control: both green, or the runner
# proves nothing about the mutants.
#
# `go` must be on PATH, with its modules reachable (GOFLAGS=-mod=vendor
# and a vendor/ in <src> in the nix check; a module cache by hand).
set -uo pipefail
SRC=$(cd "${1:?src}" && pwd); W=${2:?wrapper}; CFG=$(cd "$(dirname "${3:?builders.toml}")" && pwd)/$(basename "$3")
T=$(mktemp -d); trap 'chmod -R u+w "$T"; rm -rf "$T"' EXIT
failed=0; n=0

attempt() { # <dir> -> sets go_red, parity_red, go_names, parity_names; 1 if it does not compile
  local d=$1
  (cd "$d" && go build -o "$d/burl-route.bin" ./cmd/burl-route) >"$T/build.log" 2>&1 || return 1
  go_red=0; parity_red=0
  (cd "$d" && go test -count=1 ./...) >"$T/go.log" 2>&1 || go_red=1
  go_names=$(grep -o -- '--- FAIL: [^ ]*' "$T/go.log" | sed 's/--- FAIL: //' | sort -u | tr '\n' ' ')
  bash "$SRC/parity.sh" "$W" "$d/burl-route.bin" "$CFG" >"$T/parity.log" 2>&1 || parity_red=1
  parity_names=$(sed -n 's/^FAIL: \([^:]*\).*/\1/p' "$T/parity.log" | tr '\n' ';')
  return 0
}

cp -r "$SRC" "$T/control"; chmod -R u+w "$T/control"
if ! attempt "$T/control" || [ "$go_red" = 1 ] || [ "$parity_red" = 1 ]; then
  echo "FAIL: control: the unmutated source is not green (go_red=${go_red:-?} parity_red=${parity_red:-?})"
  cat "$T/build.log" "$T/go.log" "$T/parity.log" 2>/dev/null | tail -40
  exit 1
fi
echo "ok: control: the unmutated source passes go test and the parity harness"

while IFS=$'\t' read -r rule file expr needs; do
  case $rule in '' | '#'*) continue ;; esac
  n=$((n + 1))
  d=$T/m-$rule; cp -r "$SRC" "$d"; chmod -R u+w "$d"
  RULE=$rule perl -pi -e 'if (/\/\/ rule:\Q$ENV{RULE}\E$/) { '"$expr"' }' "$d/$file"
  changed=$(diff "$SRC/$file" "$d/$file" | grep -c '^>' || true)
  if [ "$changed" != 1 ]; then echo "FAIL: $rule: the mutant did not land ($changed line(s) changed)"; failed=1; continue; fi
  if ! attempt "$d"; then echo "FAIL: $rule: the mutant does not compile"; sed 's/^/    /' "$T/build.log"; failed=1; continue; fi
  if [ "$go_red" = 0 ] && [ "$parity_red" = 0 ]; then
    echo "FAIL: $rule: SURVIVED: go test and the parity harness both green"; failed=1
  elif [ "$needs" = parity ] && [ "$parity_red" = 0 ]; then
    echo "FAIL: $rule: go test red ($go_names) but the parity harness stayed green, and the rule has a bash counterpart"; failed=1
  else
    echo "ok: $rule: red; go test: ${go_names:-green}; parity: ${parity_names:-green}"
  fi
done <"$SRC/mutants.txt"
echo "$n mutant(s)"
exit $failed
