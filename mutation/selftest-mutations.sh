#!/usr/bin/env bash
# Mutation-test the gate's own guards (#532).
#
#   mutation/selftest-mutations.sh
#
# `selftest-gate.sh` shows every guard refusing. This shows every guard is the
# ONLY thing standing between the suite and a silent pass: neuter one,
# and exactly one named case must go red.
#
# ## Why this and not just the selftest
#
# The gate is made entirely of refusals, so a case that would pass with
# its guard deleted is indistinguishable from a case that works. This
# project's own rule is that an assertion which cannot fail should not be
# written, and the only way to know is to remove the thing it asserts.
#
# It is also the tool's own thesis pointed at the tool: *coverage says a
# line ran, mutation says it was asserted.*
#
# ## Why a dedicated worktree
#
# It edits the guards. Doing that in place would clobber uncommitted work
# and, worse, would be invisible if the script died between the edit and
# the restore -- the exact unrestored-tree failure `docs/design/0005` §7
# is built around. A throwaway checkout of HEAD cannot leave a mess in
# anybody's tree, and `git worktree remove --force` on the way out is
# unconditional.
set -uo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; g="$tmp/gate"
trap 'git -C "$repo" worktree remove --force "$g" >/dev/null 2>&1; rm -rf "$tmp"' EXIT
git -C "$repo" worktree add --detach -q "$g" HEAD || { echo "could not make a scratch worktree" >&2; exit 2; }

# Baseline first: the unmutated suite must be GREEN and must actually run.
#
# Without this, `VACUOUS` is reported for a suite that never executed -- a
# missing selftest, a lost mode bit, a renamed file -- because "the
# expected case did not go red" is true when nothing went anywhere. Met on
# this script's first day: renaming `selftest.sh` to `selftest-gate.sh`
# made all ten read VACUOUS while every guard was intact.
#
# It is the same rule the gate enforces on a mutation run: a green suite
# and a suite that did not run produce the same artefact, so count what
# was recorded rather than reading an absence.
base_out="$(bash "$g/mutation/selftest-gate.sh" 2>&1)"; base_rc=$?
base_ok="$(printf '%s' "$base_out" | grep -c '^ok')"
if [ "$base_rc" -ne 0 ] || [ "$base_ok" -lt 8 ]; then
  echo "gate mutations: REFUSING -- the unmutated selftest exits $base_rc with $base_ok ok line(s)." >&2
  echo "  Every mutation below would report VACUOUS whether or not its guard is intact." >&2
  printf '%s\n' "$base_out" | sed 's/^/    /' >&2
  exit 2
fi
echo "baseline: $base_ok guard case(s) green before any mutation"

fail=0
try() {  # try <label> <expected-case> <file> <sed-expr>
  local label="$1" expect="$2" file="$g/$3" expr="$4" out n
  cp "$file" "$file.bak"; sed -i "$expr" "$file"
  out="$(bash "$g/mutation/selftest-gate.sh" 2>&1)"
  cp "$file.bak" "$file"; rm -f "$file.bak"
  if ! printf '%s' "$out" | grep -q "^FAIL  $expect"; then
    printf 'VACUOUS %-30s guard removed, suite stayed green\n' "$label"; fail=1; return
  fi
  n="$(printf '%s' "$out" | grep -c '^FAIL')"
  if [ "$n" = "1" ]; then printf 'ok      %-30s only "%s" goes red\n' "$label" "$expect"
  else printf 'BROAD   %-30s %s cases red, expected 1\n' "$label" "$n"; fail=1; fi
}

try 'results-missing check' 'writer: empty results'     mutation/survivors.sh 's|^\[ -s "\$R" \] .*|:|'
try 'commit equality'       'writer: wrong commit'      mutation/survivors.sh 's|^if \[ "\$(git -C "\$W" rev-parse "\$AT")" .*|if false; then|'
try 'token_present (drift)' 'writer: a drifted site'    mutation/survivors.sh 's|^      if ! token_present .*|      if false; then|'
try 'chain: judged x-check' 'chain: an unenumerated'    mutation/chain.awk    's|^    if (bysub != byadd) {|    if (0) {|'
try 'chain: killer present' 'chain: a kill with no'     mutation/chain.awk    's|^    if (nokiller > 0) {|    if (0) {|'
try 'fresh: file exists'    'fresh: no survivors file'  mutation/ratchet.sh   's|^  if \[ ! -s "\$S" \]; then|  if false; then|'
try 'fresh: zero survivors' 'fresh: zero survivors'     mutation/ratchet.sh   's|^  if \[ "\$rows" = "0" \]; then|  if false; then|'
try 'fresh: commit match'   'fresh: recorded elsewhere' mutation/ratchet.sh   's|^  if \[ "\$rec" != "\$want" \]; then|  if false; then|'
try 'fresh: operator set'   'fresh: other operator set' mutation/ratchet.sh   's|^  if \[ "\$opset" != "\$now" \]; then|  if false; then|'
try 'audit: unruled'        'audit: unruled survivors'  mutation/ratchet.sh   's|^  if \[ "\$undecided" -gt 0 \]; then|  if false; then|'

[ "$fail" = "0" ] && echo "gate mutations: every guard is the only thing holding its case." \
                  || { echo "gate mutations: FAILURES above." >&2; exit 1; }
