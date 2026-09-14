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
# ## Why a COPY and not a worktree
#
# It edits the guards, so it must not do that in anybody's tree: a script
# that died between the edit and the restore would leave a mutated guard
# behind, which is the unrestored-tree failure `docs/design/0005` §7 is
# built around and which this lane has already produced once.
#
# The first version made a `git worktree` of HEAD. That tied it to being
# inside burl's repo -- and `lib.fileset.toSource` hands a nix sandbox a
# directory with no `.git`, so the check could not have run it. A plain
# copy isolates just as well, needs no repo, and cannot leave anything
# behind because the whole directory goes.
#
# It also means the mutations run against the WORKING TREE rather than
# HEAD, which is what somebody iterating actually wants -- the old
# behaviour silently tested the committed guards while you edited
# uncommitted ones.
src="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"; g="$tmp/gate"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$g" && cp -r "$src" "$g/mutation"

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


# ## Two arms, because a REMOVAL test passes a TAUTOLOGICAL guard
#
# Deleting a guard proves its case is not vacuous and that the branch
# exists. It does not prove the COMPARISON means anything: a guard whose
# condition compares a thing to itself is always false, never refuses,
# and passes a removal test exactly as a working guard does.
#
# So each guard with a comparison gets both arms and both must take the
# same case red. **Where a guard is an existence check the two mutations
# coincide** -- there is no comparison to make tautological -- and that is
# said here rather than silently skipped, so a missing arm and an
# inapplicable one are not the same absence.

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


# --- tautology arm -----------------------------------------------------
echo
echo "tautology arm -- comparison left in place, comparing a thing to itself:"
try 'commit equality (taut)'   'writer: wrong commit'      mutation/survivors.sh 's|!= "\$(git -C "\$W" rev-parse HEAD)"|!= "$(git -C "$W" rev-parse "$AT")"|'
try 'chain: judged (taut)'     'chain: an unenumerated'    mutation/chain.awk    's|if (bysub != byadd) {|if (bysub != bysub) {|'
try 'chain: killer (taut)'     'chain: a kill with no'     mutation/chain.awk    's|if (nokiller > 0) {|if (nokiller > nokiller) {|'
try 'fresh: zero rows (taut)'  'fresh: zero survivors'     mutation/ratchet.sh   's|if \[ "\$rows" = "0" \]; then|if [ "$rows" != "$rows" ]; then|'
try 'fresh: commit (taut)'     'fresh: recorded elsewhere' mutation/ratchet.sh   's|if \[ "\$rec" != "\$want" \]; then|if [ "$rec" != "$rec" ]; then|'
try 'fresh: opset (taut)'      'fresh: other operator set' mutation/ratchet.sh   's|if \[ "\$opset" != "\$now" \]; then|if [ "$opset" != "$opset" ]; then|'
try 'audit: undecided (taut)'  'audit: unruled survivors'  mutation/ratchet.sh   's|if \[ "\$undecided" -gt 0 \]; then|if [ "$undecided" -gt "$undecided" ]; then|'
echo
echo "no tautology arm -- these are EXISTENCE checks, so removal is the only mutation:"
echo "    results-missing check, token_present (drift), fresh: file exists"
[ "$fail" = "0" ] && echo "gate mutations: every guard is the only thing holding its case, both arms." \
                  || { echo "gate mutations: FAILURES above." >&2; exit 1; }
