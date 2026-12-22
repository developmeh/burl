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
# One crystal cache for every gate run below, so the entry cases compile
# from warm after the first. It is this script's own directory, used by
# nothing else, and goes with it.
export MUT_SELFTEST_CRYSTAL_CACHE="$tmp/crystal-cache"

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
#
# The baseline and every arm have a deadline, because a gate can loop
# rather than fail: if mk_find ignores `want`, mk_count never stops.
# Without a deadline that is a check that never ends, not a red one, in
# a mutated tree or an unmutated one. 600 s is twenty times the whole
# gate's 26 s (measured 2026-10-16 at load ~10).
MUT_ARM_DEADLINE="${MUT_ARM_DEADLINE:-600}"
base_out="$(timeout "$MUT_ARM_DEADLINE" bash "$g/mutation/selftest-gate.sh" 2>&1)"; base_rc=$?
base_ok="$(printf '%s' "$base_out" | grep -c '^ok')"
if [ "$base_rc" -ne 0 ] || [ "$base_ok" -lt 8 ]; then
  echo "gate mutations: REFUSING -- the unmutated selftest exits $base_rc with $base_ok ok line(s)." >&2
  echo "  Every mutation below would report VACUOUS whether or not its guard is intact." >&2
  printf '%s\n' "$base_out" | sed 's/^/    /' >&2
  exit 2
fi
echo "baseline: $base_ok guard case(s) green before any mutation"

fail=0
# ## Reading a gate run: every label is read whole and compared whole
#
# The gate ends each label with a TAB on its `ok` and `FAIL` lines. A
# label is the text between the prefix and that TAB, with the padding
# trimmed, and expectations are compared with it as fixed strings, whole.
# The first version matched `^FAIL  <expected>` as a regex prefix, and
# burl-support2 (reading 4b2da977) measured four ways a wrong expectation
# read ok: a prefix of a longer red label, a duplicate set entry, an
# empty one, and a regex metacharacter. The stub cases below are those
# four, plus an unknown label and an untabbed FAIL line.
labels_of() {  # labels_of <ok|FAIL> <gate output>: one label per line
  printf '%s\n' "$2" | awk -F'\t' -v k="$1" \
    'index($0, k " ") == 1 && NF > 1 { l = substr($1, length(k) + 1); sub(/^ +/, "", l); sub(/ +$/, "", l); print l }'
}

# judge <gate output> <case|case|...> <known labels, one per line>
# Prints one verdict word, then a detail. Pure: it runs nothing.
judge() {
  local out="$1" set="$2" known="$3" c red green entries n_red n_want missing="" unreached=""
  # On the raw string: $(...) strips trailing newlines, so a trailing `|`
  # would vanish from the split list before any check of it could run.
  case "$set" in '' | '|'* | *'|' | *'||'*) echo "REFUSED an empty entry in the set"; return ;; esac
  entries="$(printf '%s\n' "$set" | tr '|' '\n')"
  if [ -n "$(printf '%s\n' "$entries" | sort | uniq -d)" ]; then echo "REFUSED a duplicate entry: $(printf '%s\n' "$entries" | sort | uniq -d | head -1)"; return; fi
  while IFS= read -r c; do
    printf '%s\n' "$known" | grep -qxF -- "$c" || { echo "REFUSED no case is labelled \"$c\""; return; }
  done <<< "$entries"
  # A FAIL line with no TAB cannot be read whole, and dropping it would
  # hide a red case, so it stops the judgement instead.
  if printf '%s\n' "$out" | grep '^FAIL ' | grep -qv "$(printf '\t')"; then
    echo "UNREADABLE a FAIL line carries no TAB after its label"; return
  fi
  red="$(labels_of FAIL "$out")"; green="$(labels_of ok "$out")"
  # Green only where its ok line was printed. A gate that ended before the
  # case prints neither line, and that says nothing about the guard.
  while IFS= read -r c; do
    if printf '%s\n' "$red" | grep -qxF -- "$c"; then continue; fi
    if printf '%s\n' "$green" | grep -qxF -- "$c"; then missing="$missing \"$c\""; else unreached="$unreached \"$c\""; fi
  done <<< "$entries"
  if [ -n "$unreached" ]; then echo "UNREACHED these printed no line:$unreached"; return; fi
  if [ -n "$missing" ]; then echo "VACUOUS these stayed green:$missing"; return; fi
  n_red="$(printf '%s\n' "$red" | grep -c .)"; n_want="$(printf '%s\n' "$entries" | grep -c .)"
  if [ "$n_red" = "$n_want" ]; then echo "OK $n_want"; else echo "BROAD $n_red red, expected $n_want"; fi
}

# The judge's own cases, before it judges anything: each one is a way a
# wrong expectation once read ok, or a control that must still pass.
stub_known="$(printf '%s\n' 'A one' 'A one after' 'B two' 'C three' 'A.one' 'AXone')"
stub_line() { printf 'FAIL  %-34s\tsomething\n' "$1"; }
stub_ok() { printf 'ok    %-34s\taccepts\n' "$1"; }
judge_case() {  # judge_case <name> <expected verdict word> <gate output> <set>
  local v; v="$(judge "$3" "$4" "$stub_known")"
  if [ "${v%% *}" = "$2" ]; then printf 'ok      judge: %-30s %s\n' "$1" "$v"
  else printf 'FAILED  judge: %-30s expected %s, got: %s\n' "$1" "$2" "$v"; fail=1; fi
}
judge_case 'exact set'          OK         "$(stub_line 'A one'; stub_line 'B two')"                      'A one|B two'
judge_case 'one extra red'      BROAD      "$(stub_line 'A one'; stub_line 'B two'; stub_line 'C three')" 'A one|B two'
judge_case 'a prefix only'      VACUOUS    "$(stub_ok 'A one'; stub_line 'A one after'; stub_line 'B two')" 'A one|B two'
judge_case 'a duplicate entry'  REFUSED    "$(stub_line 'A one'; stub_line 'C three')"                    'A one|A one'
judge_case 'an empty entry'     REFUSED    "$(stub_line 'A one'; stub_line 'C three'; stub_line 'B two')" 'A one||'
judge_case 'a trailing bar'     REFUSED    "$(stub_line 'A one'; stub_line 'C three')"                    'A one|'
judge_case 'a regex name'       VACUOUS    "$(stub_ok 'A.one'; stub_line 'AXone')"                        'A.one'
judge_case 'a case not reached' UNREACHED "$(stub_ok 'A one'; echo 'selftest: REFUSING -- no repo')"   'B two'
judge_case 'one of two reached' UNREACHED "$(stub_ok 'A one')"                                       'A one|B two'
judge_case 'an unknown name'    REFUSED    "$(stub_line 'A one')"                                         'Z nine'
judge_case 'an untabbed FAIL'   UNREADABLE "$(stub_line 'A one'; echo 'FAIL  B two no tab')"              'A one'
[ "$fail" = "0" ] || { echo "gate mutations: REFUSING -- the judge's own cases failed, so no arm below can be read." >&2; exit 2; }

# Every expectation below must be a label the unmutated gate printed.
base_labels="$(labels_of ok "$base_out")"

# rc in $arm_rc, or UNEDITED where the edit changed nothing: the gate would
# run whole, and its green would be read as a guard nothing tests. cmp
# exits 1 for a difference only; a copy that failed makes it exit 2.
run_arm() {  # run_arm <file> <sed-expr>: the gate's output with one guard mutated
  local file="$g/$1" expr="$2"
  cp "$file" "$file.bak" && sed -i "$expr" "$file"
  cmp -s "$file.bak" "$file"
  if [ $? -ne 1 ]; then arm_out=""; arm_rc=UNEDITED; rm -f "$file.bak"; return; fi
  arm_out="$(timeout "$MUT_ARM_DEADLINE" bash "$g/mutation/selftest-gate.sh" 2>&1)"; arm_rc=$?
  cp "$file.bak" "$file"; rm -f "$file.bak"
}
report() {  # report <label> <verdict line>
  local label="$1" v="$2"
  case "${v%% *}" in
    OK) printf 'ok      %-30s exactly its %s case(s) go red\n' "$label" "${v#OK }" ;;
    *) printf '%-7s %-30s %s\n' "${v%% *}" "$label" "${v#* }"; fail=1 ;;
  esac
}
try() {  # try <label> <expected-case> <file> <sed-expr>
  run_arm "$3" "$4"
  if [ "$arm_rc" = "124" ]; then
    printf 'HUNG    %-30s the suite did not finish in %ss\n' "$1" "$MUT_ARM_DEADLINE"; fail=1; return
  fi
  if [ "$arm_rc" = UNEDITED ]; then
    printf 'UNEDITED %-29s its edit changed nothing in %s\n' "$1" "$3"; fail=1; return
  fi
  local v; v="$(judge "$arm_out" "$2" "$base_labels")"
  report "$1" "$v"
  case "$v" in UNREACHED*)
    printf '        the gate exited %s; its last lines:\n' "$arm_rc"
    printf '%s\n' "$arm_out" | tail -10 | sed 's/^/        | /' ;;
  esac
}
# The control for UNEDITED, and it runs no gate.
run_arm mutation/lib.sh 's|no line of lib.sh says this|x|'
[ "$arm_rc" = UNEDITED ] || { echo "gate mutations: REFUSING -- an edit that changed nothing was not noticed." >&2; exit 2; }

# A guard that is the only thing holding a NAMED SET of cases, each of
# which must go red, and nothing else. fresh's allowlist is the one: the
# replace and submodule flags decide what the diff SHOWS, and the
# allowlist is what refuses what it shows, so their cases go red with it
# as well as with their own flag. The set is written out rather than
# counted, so a fourth case going red is BROAD, not accepted.
try_set() {  # try_set <label> <case|case|...> <file> <sed-expr>
  try "$@"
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

try 'fixtures: upkeep off'  'fixtures: a commit packs nothing' mutation/selftest-gate.sh 's|^export GIT_CONFIG_COUNT=.*|:|'
try 'results-missing check' 'writer: empty results'     mutation/survivors.sh 's|^\[ -s "\$R" \] .*|:|'
try 'commit equality'       'writer: wrong commit'      mutation/survivors.sh 's|^if \[ "\$(git -C "\$W" rev-parse "\$AT")" .*|if false; then|'
try 'token_present (drift)' 'writer: a drifted site'    mutation/survivors.sh 's|^      if ! token_present .*|      if false; then|'
try 'chain: judged x-check' 'chain: an unenumerated verdict'    mutation/chain.awk    's|^    if (bysub != byadd) {|    if (0) {|'
try 'chain: killer present' 'chain: a kill with no killer'     mutation/chain.awk    's|^    if (nokiller > 0) {|    if (0) {|'
try 'fresh: file exists'    'fresh: no survivors file'  mutation/ratchet.sh   's|^  if \[ ! -s "\$S" \]; then|  if false; then|'
try 'fresh: zero survivors' 'fresh: zero survivors'     mutation/ratchet.sh   's|^  if \[ "\$rows" = "0" \]; then|  if false; then|'
try 'fresh: ancestry'       'fresh: recorded elsewhere' mutation/ratchet.sh   's|^  if ! git -C "\$W" merge-base --is-ancestor .*|  if false; then|'
try_set 'fresh: allowlist'  'fresh: a source change after|fresh: a replaced commit|fresh: a hidden submodule|tag: marker, then a source change|tag: a replaced commit' mutation/ratchet.sh   's|^  if \[ -n "\$extra" \]; then|  if false; then|'
try 'writer: population'    'writer: no population'     mutation/survivors.sh 's|^case "\$POP" in|case whole in|'
try 'compare: whole only'   'compare: a sample'         mutation/ratchet.sh   's|^    if \[ "\$(header population "\$f")" != "whole" \]; then|    if false; then|'
try 'compare: one pop line' 'compare: no population line'    mutation/ratchet.sh   's|^    if \[ "\$(headers population "\$f")" != "1" \]; then|    if false; then|'
try 'fresh: one commit line' 'fresh: two commit lines'  mutation/ratchet.sh   's|^  if \[ "\$(headers commit "\$S")" != "1" \]; then|  if false; then|'
try 'fresh: full sha'       'fresh: a symbolic commit'  mutation/ratchet.sh   's|^  if \[ "\$(git -C "\$W" rev-parse -q --verify "\$rec^{commit}" .*|  if false; then|'
try 'fresh: population'     'fresh: no population line' mutation/ratchet.sh   's|^  if \[ "\$(headers population "\$S")" != "1" \] .*|  if false; then|'
try 'fresh: no renames'     'fresh: a source renamed in'   mutation/ratchet.sh   's|diff --no-renames |diff |'
try_set 'fresh: no replace' 'fresh: a replaced commit|tag: a replaced commit' mutation/ratchet.sh   's|^  export GIT_NO_REPLACE_OBJECTS=1$|  :|'
try 'fresh: submodules'     'fresh: a hidden submodule' mutation/ratchet.sh   's|--ignore-submodules=none ||'
try 'fresh: no deletions'   'fresh: a source renamed in'   mutation/ratchet.sh   's|^  if \[ -n "\$gone" \]; then|  if false; then|'
try 'fresh: diff checked'   'fresh: a diff that fails'  mutation/ratchet.sh   's|^  if ! changed="\$(\(git -C "\$W" diff [^)]*\))"; then|  changed="$(\1)"; if false; then|'
try 'fresh: blank rows'     'fresh: zero survivors'     mutation/ratchet.sh   "s| -e '\\^\\\$' | |"
try 'fresh: operator set'   'fresh: other operator set' mutation/ratchet.sh   's|^  if \[ "\$opset" != "\$now" \]; then|  if false; then|'
try 'audit: unruled'        'audit: unruled survivors'  mutation/ratchet.sh   's|^  if \[ "\$undecided" -gt 0 \]; then|  if false; then|'
# `tag`, the unmeasured declaration (Paul, 2026-11-20). Each guard is the
# only thing holding its case. The allowlist it shares with fresh is
# release_only's, armed above with its case added to that set.
try 'tag: a marker at all'  'tag: no survivors, no marker'  mutation/ratchet.sh   's|^  if \[ "\$n" = "0" \]; then|  if false; then|'
try 'tag: one marker line'  'tag: two markers'          mutation/ratchet.sh   's|^  if \[ "\$n" != "1" \]; then|  if false; then|'
# Loosened rather than removed: dropping the whole test also drops
# BASH_REMATCH, and every declared case loses its sha with it.
try 'tag: exact marker'     'tag: marker, near miss'    mutation/ratchet.sh   "s|^  re='^Mutation: unmeasured -- |  re='^Mutation: unmeasured -+ |"
try 'tag: full sha'         'tag: marker, abbreviated'  mutation/ratchet.sh   's|^  if \[ "\$(git -C "\$W" rev-parse -q --verify "\$sha^{commit}" .*|  if false; then|'
try 'tag: committed'        'tag: marker, notes not committed' mutation/ratchet.sh 's|if ! notes="\$(git -C "\$W" show "HEAD:\$rp" 2>/dev/null)"|if ! notes="$(cat "$W/$rp" 2>/dev/null)"|'
try 'tag: as committed'     'tag: marker only in the working copy' mutation/ratchet.sh 's|^     \|\| ! git -C "\$W" diff --quiet HEAD -- "\$rp" 2>/dev/null; then|     \|\| false; then|'
try_set 'tag: same tree'    'tag: marker, then a source change|tag: a replaced commit' mutation/ratchet.sh 's|^  release_only "\$rp.s declared commit" .*|  :|'
# The runner's own guards (#532 slice 1, and the build entry).
try 'chain: CRASHED term'    'chain: CRASHED is its own term'  mutation/chain.awk  's| - v\["CRASHED"\]||'
try 'chain: whole killers'   'chain: a later failure is by assertion'     mutation/chain.awk  's|; for (i=11; i<NF; i++) k=k "\\t" \$i||'
try 'outcome: deadline'      'outcome: the deadline'      mutation/lib.sh     's|^  if \[ "\$rc" = "124" \]; then echo DID-NOT-FINISH; return 0; fi|  :|'
# The affine crash is one unconditional line since an exit of 0 with no JUnit
# became a crash too, so its two cases (exit 1, and exit 0) go red together.
try_set 'outcome: affine crash' 'outcome: an affine run that died|outcome: exit 0 and no JUnit' mutation/lib.sh    's|^    mut_crash_readings "\$jdir" "\$rc" "\$n" "-"; echo CRASHED; return 0$|    :|'
try 'outcome: baseline count' 'outcome: a full run at the baseline' mutation/lib.sh    's|^    if \[ "\$n" -eq "\$want" \]; then echo RAN; return 0; fi|    :|'
try 'outcome: full crash'    'outcome: a full run cut short'    mutation/lib.sh     's|^    if \[ "\$rc" != "0" \] && \[ "\$n" -lt "\$want" \]; then|    if false; then|'
try 'outcome: refusal'       'outcome: a full run short, exit 0' mutation/lib.sh     's|^  return 5$|  echo RAN; return 0|'
try 'stdin hash'             'writer: md5sum reads no stdin' mutation/lib.sh   's|^  \[ "\$got" = "\$2" \] && return 0 # rule:stdinhash$|  return 0|'
try 'writer: asks its md5sum'  'writer: md5sum reads no stdin' mutation/survivors.sh 's|^mut_require_stdin_hash md5sum .*|:|'
try 'entry: spec names only' 'entry: a non-spec file cannot break it'     mutation/lib.sh     "s#find spec -name '\\*_spec.cr'#find spec -name '*.cr'#"
try 'entry: hidden paths'    'entry: nothing crystal spec skips'     mutation/lib.sh     "s# -not -path '\\*/\\.\\*'##"
try 'entry: every spec'      'entry: every spec crystal compiles'  mutation/lib.sh     's#    | LC_ALL=C sort | sed #    | LC_ALL=C sort | sed 1d | sed #'
try 'entry: no specs'        'entry: a spec dir with no specs'  mutation/lib.sh     's|^  if \[ "\${n:-0}" -eq 0 \]; then|  if false; then|'
try 'readings: logged signal' 'outcome: the log names the signal' mutation/lib.sh    's|^  elif logged="\$(grep|  elif false \&\& logged="$(grep|'
# burl-ff F1: STILLBORN needs the compiler's line; quiet crashes in a row refuse.
try 'build: Error line'      'build: nix failing is refused'      mutation/lib.sh     "s|^  if grep -q '^Error:' \"\$log\" 2>/dev/null; then echo STILLBORN; return 0; fi|  echo STILLBORN; return 0|"
# lane-mutleak: the saved profile must exist, and be absolute.
try 'devenv: profile exists' 'devenv: no profile is refused'      mutation/lib.sh     's|^     \&\& \[ -e "\$profile" \]; then$|     ; then|'
try 'devenv: absolute path'  'devenv: the saved profile, absolute'  mutation/lib.sh     's|^  profile="\$(cd "\$(dirname "\$3")" \&\& pwd)/\$(basename "\$3")" \|\| return 13$|  profile="$3"|'
# burl-support's K1: a killed run's links go before the next run, the rest on exit.
try 'run: drop before'       'run: profiles dropped before and after'      mutation/run.sh     '/^mut_drop_dev_envs "\$DEV_ENV_DIR"$/d'
try 'run: drop on exit'      'run: profiles dropped before and after'      mutation/run.sh     's|^trap .mut_drop_dev_envs "\$DEV_ENV_DIR". EXIT$|:|'
# The run lock (plan 310): a lock that does not refuse, a lock let go
# once taken, and a lock taken after the first writes.
try 'lock: a held lock refuses' 'run: a busy worktree refuses untouched'    mutation/lib.sh     's#^  if ! flock -n "\$MUT_RUN_LOCK_FD"; then$#  if ! flock -n "$MUT_RUN_LOCK_FD" \&\& false; then#'
try 'lock: held for the run'    'run: the lock is held while it runs'   mutation/run.sh     's#^mut_lock_worktree_or_refuse "\$DEV_ENV_DIR" "\$W" || exit \$?$#&; flock -u "$MUT_RUN_LOCK_FD"#'
try 'lock: before any write'    'run: a busy worktree refuses untouched'    mutation/run.sh     '/^mut_lock_worktree_or_refuse /d; s#^mut_drop_dev_envs "\$DEV_ENV_DIR"$#mut_lock_worktree_or_refuse "$DEV_ENV_DIR" "$W" || exit $?\n&#'
# The stopped-run watch (plan 310): once per run, every way a run ends,
# an outage asked once and reset, and the writer's two checks.
try 'watch: asked once'         'watch: one question per stopped run'  mutation/run-watch.sh '/^\[ -e "\$key" \] && { say /d'
try 'watch: a run is its pgid'  'watch: one question per stopped run'  mutation/run-watch.sh 's#key_of "\$HOST:\$run:\$pgid"#key_of "$HOST:$run"#'
try 'watch: alive asks nothing' 'watch: a live run asks nothing'        mutation/run-watch.sh 's#^\[ "\$(field group)" = alive \] && {#false \&\& {#'
try 'watch: STOP is stopped'    'watch: one question per stopped run'  mutation/run-watch.sh '/^  \*" STOP: "\*) kind=stopped ;;$/d'
try 'watch: DONE is finished'   'watch: a finished run asks what next'    mutation/run-watch.sh '/^  \*" DONE: "\*) kind=finished ;;$/d'
try 'watch: N failures first'   'watch: unreachable asks after N'  mutation/run-watch.sh 's#^  \[ "\$n" -ge "\$TRIES" \] || exit 0$#  :#'
try 'watch: an outage asks once' 'watch: unreachable asks after N' mutation/run-watch.sh '/^  \[ -e "\$STATE\/asked-unreachable" \] && exit 0$/d'
try 'watch: a read ends it'     'watch: unreachable asks after N'  mutation/run-watch.sh 's#^rm -f "\$STATE/failures" "\$STATE/asked-unreachable"$#:#'
try 'watch: no group line'      'watch: a probe that reads nothing counts' mutation/run-watch.sh 's#^elif \[ -z "\$(field group)" \]; then#elif false; then#'
try 'watch: version checked'    'watch: an old burl-mcp is refused'   mutation/run-watch.sh 's#^  mcp_version_or_refuse || return \$?$#  :#'
try 'watch: version three numbers' 'watch: an old burl-mcp is refused' mutation/run-watch.sh 's#^  if ! printf .%s. "\$v"#  if false \&\& ! printf %s "$v"#'
try 'watch: write must succeed' 'watch: a failed write is retried'    mutation/run-watch.sh 's#grep -qv ."isError":true.#grep -q .#'
try 'watch: newest log, not dir' 'watch: the live run is the one picked'  mutation/run-watch.sh 's#ls -t \(.*\)/\*/supervisor\.log 2>/dev/null | head -n 1)"; r="\\\${r%/supervisor\.log}"#ls -td \1/*/ 2>/dev/null | head -n 1)"; r="\\${r%/}"#'
try 'lock: flock missing named' 'run: no flock is named'  mutation/lib.sh      's#^  command -v flock >/dev/null || {#  true || {#'
try 'readings: signature'    'readings: the signature is recorded' mutation/lib.sh     's|^  said="\$(grep -o -m1 -E "\$MUT_CRASH_SIGNATURES" "\$jdir/stdout.log" 2>/dev/null)"|  said="$(false)"|'
try_set 'streak: threshold' 'streak: three quiet crashes refuse|streak: three empty files refuse|streak: three missing files refuse' mutation/lib.sh     's|^  if \[ "\$MUT_CRASH_STREAK" -ge "\$MUT_CRASH_STREAK_MAX" \]; then|  if false; then|'
try 'streak: signal explains' 'streak: an explained crash resets it'      mutation/lib.sh     "s|^  grep -qs '^# crashed: exit .*|  :|"
try 'streak: signature explains' 'streak: an explained crash resets it'   mutation/lib.sh     's|^  grep -qsE "^# signature: .*|  :|'
try 'streak: testcases explain' 'streak: an explained crash resets it'    mutation/lib.sh     "s|^  grep -qs '^# testcases recorded .*|  :|"
# Each reading put back to its first shape, where "not found" explained.
unread='streak: three empty files refuse|streak: three missing files refuse'
try_set 'streak: unread, signal'    "$unread" mutation/lib.sh "s|^  grep -qs '^# crashed: exit .*|  grep -qs 'signal -\$' \"\$c\" \|\| return 0|"
try_set 'streak: unread, signature' "$unread" mutation/lib.sh 's|^  grep -qsE "^# signature: .*|  grep -qs "^# signature: none" "$c" \|\| return 0|'
try_set 'streak: unread, testcases' "$unread" mutation/lib.sh "s|^  grep -qs '^# testcases recorded .*|  grep -qs '^# testcases recorded 0,' \"\$c\" \|\| return 0|"
try 'streak: reset'          'streak: an explained crash resets it'       mutation/lib.sh     's|^    MUT_CRASH_STREAK=0$|    :|'
try 'entry: symlinked spec'  'entry: every spec crystal compiles'  mutation/lib.sh     "s|_spec.cr' -xtype f|_spec.cr' -type f|"
# lane-mutation-532b: rows that ran no spec, and the STILLBORN control.
try 'streak: no-spec rows'   'streak: a row that ran no spec leaves it'  mutation/lib.sh     's/^  case "\$verdict" in NOT-APPLIED|STILLBORN|NO-AFFINE|AFFINE-UNUSABLE) return 0 ;; esac$/  :/'
try 'stillborn: threshold'   'stillborn: the control runs at the fifth' mutation/lib.sh    's|^  if \[ "\$MUT_STILLBORN_STREAK" -ge "\$MUT_STILLBORN_STREAK_MAX" \]; then|  if false; then|'
try 'stillborn: control reset' 'stillborn: a passing control resets it'     mutation/lib.sh     's|^    MUT_STILLBORN_STREAK=0$|    :|'
try 'stillborn: built resets' 'stillborn: a mutant that built resets it'  mutation/lib.sh     's|^    \*) MUT_STILLBORN_STREAK=0 ;;$|    *) : ;;|'
try 'stillborn: NOT-APPLIED' 'stillborn: NOT-APPLIED leaves it'     mutation/lib.sh     '/^    NOT-APPLIED) return 0 ;;$/d'
try 'stillborn: control refuses' 'stillborn: an unbuildable tree refuses' mutation/lib.sh  's|^  return 11$|  return 0|'
# The redirect moved back around the call, which is master's shape.
try 'run: logged status'     'run: status to caller, output to log'      mutation/lib.sh     's#^    bash -c .echo 1000 > /proc/self/oom_score_adj 2>/dev/null; exec "\$@" > "\$0" 2>&1. "\$log" "\$@"$#    "$@" > "$log" 2>\&1#'
# lane-mutverdict: what lenovo-server's OOM-killed rows could not say.
try 'readings: driver signal' 'readings: the driver names a signal' mutation/lib.sh    's|^  elif sig="\$(mut_driver_signal "\$jdir/stdout.log")"; then$|  elif false; then|'
try 'driver: unknown is no signal' 'readings: an unknown cause, no signal' mutation/lib.sh 's|terminated abnormally\$|terminated abnormally|'
try 'readings: memory line'  'readings: the memory is recorded'    mutation/lib.sh     's|^  if \[ -s "\$1" \] && read -r peak|  if false \&\& read -r peak|'
# The kernel line's rules (burl-ff F2, note 382): each neutered alone.
try 'kernel: the window'     'kernel: a reused pid is not ours'    mutation/lib.sh     's#\$1 + 0 < s || ##'
try 'kernel: the pid rule'   'kernel: names our OOM kill'      mutation/lib.sh     's#index(pids, " " p " ")#0#'
try 'kernel: whole pids only' 'kernel: neighbours are not ours' mutation/lib.sh    's#index(pids, " " p " ")#index(pids, p)#'
try 'kernel: comm and adj'   'kernel: an unsampled victim is ours' mutation/lib.sh    's#(c ~ /^crystal-run-/ \&\& adj == "1000")#0#'
try 'kernel: unreadable'     'kernel: an unreadable log is said'  mutation/lib.sh     's#^  if ! journalctl -k -q --no-pager -n 1 >/dev/null 2>&1; then$#  if false; then#'
# One mutant per occurrence (lane-mutverdict, plan 310).
try 'sites: occurrence numbered' 'sites: each occurrence its own site' mutation/sites.awk  's|print path ":" lineno ":" op ":" tok (k ? "#" (k + 1) : "")|print path ":" lineno ":" op ":" tok|'
# mutate.awk asks mask.awk for the k-th occurrence. Neutered at the ask,
# not inside mk_find: there, returning on every occurrence also makes
# mk_count never stop, and the arm hangs instead of going red.
try 'mutate: k-th asked for' 'mutate: one tree per occurrence'       mutation/mutate.awk 's|  at = mk_find(m, \$0, tok, want)|  at = mk_find(m, $0, tok, 1)|'
try 'mutate: #k stripped'    'mutate: one tree per occurrence'       mutation/mutate.awk 's|want = substr(tok, RSTART + 1) + 0; tok = substr(tok, 1, RSTART - 1)|want = substr(tok, RSTART + 1) + 0|'
try 'writer: #k stripped'    'writer: two occurrences, two keys'    mutation/survivors.sh 's|local t tok="\${4%#\*}";|local t tok="$4";|'
try 'sites: repeats refused' 'sites: a repeated site refuses'     mutation/lib.sh     's|^  \[ -z "\$dups" \] \&\& return 0$|  return 0|'
# One definition of code (lane-mutmask): each mechanism of mask.awk,
# neutered alone, takes exactly its own fixture case red.
# Escapes and #{} are one mechanism shared by strings, percent and regex
# literals; each arm neuters it in one mode only, so exactly one case
# goes red, and the regex pair shows that mode really uses it.
try 'mask: string escapes'   'mask: escaped quotes in a string'  mutation/mask.awk   's#if (c == "\\\\") { out = out " "; if (i < n)#if (c == "\\\\" \&\& MK_mode != "str") { out = out " "; if (i < n)#'
try 'mask: regex escapes'    'mask: regex literals'       mutation/mask.awk   's#if (c == "\\\\") { out = out " "; if (i < n)#if (c == "\\\\" \&\& MK_mode != "rx") { out = out " "; if (i < n)#'
try 'mask: char escapes'     'mask: char literals with escapes'   mutation/mask.awk   's|if (substr(s, j, 1) == "\\\\") {|if (0) {|'
try 'mask: percent literals' 'mask: percent literals'     mutation/mask.awk   's|\&\& prev !~ /\[A-Za-z0-9_)|\&\& 0 \&\& prev !~ /[A-Za-z0-9_)|'
try 'mask: string interpolation' 'mask: interpolation is code' mutation/mask.awk   's|if (MK_interp && c == "#" && nx == "{") {|if (MK_mode != "str" \&\& MK_interp \&\& c == "#" \&\& nx == "{") {|'
try 'mask: regex interpolation' 'mask: regex literals'    mutation/mask.awk   's|if (MK_interp && c == "#" && nx == "{") {|if (MK_mode != "rx" \&\& MK_interp \&\& c == "#" \&\& nx == "{") {|'
try 'mask: strings span lines' 'mask: a string across lines'    mutation/mask.awk   's|^  if (MK_hpend) {|  if (MK_mode == "str") MK_mode = ""; if (MK_hpend) {|'
try 'mask: heredoc bodies'   'mask: a heredoc'            mutation/mask.awk   's|; MK_hpend = 1$|; MK_hpend = 0|'
try 'mask: the proc arrow'   'mask: arrow, inheritance, def <='   mutation/mask.awk   's|if (tok == ">" \&\& before == "-") continue|if (0) continue|'
try 'mask: inheritance'      'mask: arrow, inheritance, def <='   mutation/mask.awk   's|if (inh) { inh = 0; continue }|if (0) { inh = 0; continue }|'
try 'mask: def <= skipped'   'mask: arrow, inheritance, def <='   mutation/mask.awk   's|^  if (mk_line_skipped(raw)) return 0$|  if (0) return 0|'
try 'sites: reset per file'  'mask: state resets per file'     mutation/sites.awk  's|{ mk_reset(); prevpath = path }|{ prevpath = path }|'
# lane-mutpop: the code a Linux build compiles, and regex literals.
try 'mask: darwin gate'      'mask: darwin-gated macro branches'   mutation/mask.awk   's|if (t ~ /^if\[ \\t\]+flag\\?\\(:darwin\\)\$/) {|if (0) {|'
try 'mask: linux gate'       'mask: darwin-gated macro branches'   mutation/mask.awk   's|if (t ~ /^if\[ \\t\]+flag\\?\\(:linux\\)\$/)  {|if (0) {|'
try 'mask: nested macro end' 'mask: darwin-gated macro branches'   mutation/mask.awk   's#if (t ~ /^(if|unless|for|begin)(\[ \\t(\]|\$)/) { MK_mdepth++; return 0 }#if (0) { MK_mdepth++; return 0 }#'
try 'mask: else flips'       'mask: darwin-gated macro branches'   mutation/mask.awk   's|MK_dead = (MK_gate == 2) ? 0 : !MK_dead; return 1|MK_dead = MK_dead; return 1|'
try 'mask: regex start'      'mask: regex literals'       mutation/mask.awk   's|MK_mode = "rx"; MK_open = "/"; MK_close = "/"|MK_mode = ""; MK_open = "/"; MK_close = "/"|'
try 'mask: integer division' 'mask: regex literals'       mutation/mask.awk   's|if (nx == "/") { out = out "//"; i++; continue }|if (0) { out = out "//"; i++; continue }|'
try 'mask: regex ends at eol' 'mask: regex literals'      mutation/mask.awk   's|^  if (MK_mode == "rx") MK_mode = ""$|  if (0) MK_mode = ""|'
try 'mask: ?/! end a value'  'mask: regex literals'       mutation/mask.awk   's#if (p ~ /\[?!\]/ \&\& substr(pv, L - 1, 1) ~ /\[A-Za-z0-9_\]/) return 1#if (0) return 1#'
try 'mask: keyword, then regex' 'mask: regex literals'    mutation/mask.awk   '/^    if (w ~ /s#^    if (w ~ .*) return 0$#    if (0) return 0#'
# Each reserved word with a fixture line (12-19, 22-26), dropped alone,
# takes that line red; each word left out (27-39, 42), added alone,
# takes its control red; dropping the `^` makes `motif` and `undo`
# read as keywords.
try 'mask: then starts a value'  'mask: regex literals'    mutation/mask.awk   '/^    if (w ~ /s#|then|#|#'
try 'mask: else starts a value'  'mask: regex literals'    mutation/mask.awk   '/^    if (w ~ /s#|else|#|#'
try 'mask: do starts a value'    'mask: regex literals'    mutation/mask.awk   '/^    if (w ~ /s#|do|#|#'
try 'mask: next starts a value'  'mask: regex literals'    mutation/mask.awk   '/^    if (w ~ /s#|next|#|#'
try 'mask: break starts a value' 'mask: regex literals'    mutation/mask.awk   '/^    if (w ~ /s#|break|#|#'
try 'mask: begin starts a value' 'mask: regex literals'    mutation/mask.awk   '/^    if (w ~ /s#|begin|#|#'
try 'mask: in starts a value'    'mask: regex literals'    mutation/mask.awk   '/^    if (w ~ /s#|in|#|#'
try 'mask: ensure starts a value' 'mask: regex literals'    mutation/mask.awk   '/^    if (w ~ /s#|ensure|#|#'
try 'mask: case starts a value'  'mask: regex literals'    mutation/mask.awk   '/^    if (w ~ /s#|case|#|#'
try 'mask: rescue starts a value' 'mask: regex literals'    mutation/mask.awk   '/^    if (w ~ /s#|rescue|#|#'
try 'mask: with starts a value'  'mask: regex literals'    mutation/mask.awk   '/^    if (w ~ /s#|with)#)#'
try 'mask: private starts a value' 'mask: regex literals'    mutation/mask.awk   '/^    if (w ~ /s#|private|#|#'
try 'mask: protected starts a value' 'mask: regex literals'    mutation/mask.awk   '/^    if (w ~ /s#|protected|#|#'
try 'mask: self is not a keyword' 'mask: regex literals'    mutation/mask.awk   '/^    if (w ~ /s#|with)#|with|self)#'
try 'mask: super is not a keyword' 'mask: regex literals'    mutation/mask.awk   '/^    if (w ~ /s#|with)#|with|super)#'
try 'mask: of is not a keyword'  'mask: regex literals'    mutation/mask.awk   '/^    if (w ~ /s#|with)#|with|of)#'
try 'mask: type is not a keyword' 'mask: regex literals'    mutation/mask.awk   '/^    if (w ~ /s#|with)#|with|type)#'
try 'mask: for is not a keyword' 'mask: regex literals'    mutation/mask.awk   '/^    if (w ~ /s#|with)#|with|for)#'
try 'mask: union is not a keyword' 'mask: regex literals'    mutation/mask.awk   '/^    if (w ~ /s#|with)#|with|union)#'
try 'mask: verbatim is not a keyword' 'mask: regex literals'    mutation/mask.awk   '/^    if (w ~ /s#|with)#|with|verbatim)#'
try 'mask: uninitialized is not a keyword' 'mask: regex literals'    mutation/mask.awk   '/^    if (w ~ /s#|with)#|with|uninitialized)#'
try 'mask: def is not a keyword' 'mask: regex literals'    mutation/mask.awk   '/^    if (w ~ /s#|with)#|with|def)#'
try 'mask: macro is not a keyword' 'mask: regex literals'    mutation/mask.awk   '/^    if (w ~ /s#|with)#|with|macro)#'
try 'mask: nil is not a keyword' 'mask: regex literals'    mutation/mask.awk   '/^    if (w ~ /s#|with)#|with|nil)#'
try 'mask: true is not a keyword' 'mask: regex literals'    mutation/mask.awk   '/^    if (w ~ /s#|with)#|with|true)#'
try 'mask: false is not a keyword' 'mask: regex literals'    mutation/mask.awk   '/^    if (w ~ /s#|with)#|with|false)#'
try 'mask: end is not a keyword' 'mask: regex literals'    mutation/mask.awk   '/^    if (w ~ /s#|with)#|with|end)#'
# `yield` is division before a blank and a pattern otherwise (lines 40, 41).
try 'mask: yield / divides'      'mask: regex literals'    mutation/mask.awk   's#if (w == "yield") return (nx == "" || nx ~ /\[ \\t\]/)#if (w == "yield") return 0#'
try 'mask: yield /re/ is a pattern' 'mask: regex literals'  mutation/mask.awk   's#if (w == "yield") return (nx == "" || nx ~ /\[ \\t\]/)#if (w == "yield") return 1#'
try 'mask: keywords are whole'  'mask: regex literals'    mutation/mask.awk   '/^    if (w ~ /s#/^(abstract|#/(abstract|#'
try 'mask: .keyword is a name' 'mask: regex literals'     mutation/mask.awk   's#if (RSTART > 1 \&\& substr(pv, RSTART - 1, 1) ~ /\[.:@\]/) return 1#if (0) return 1#'


# --- tautology arm -----------------------------------------------------
echo
echo "tautology arm -- comparison left in place, comparing a thing to itself:"
try 'commit equality (taut)'   'writer: wrong commit'      mutation/survivors.sh 's|!= "\$(git -C "\$W" rev-parse HEAD)"|!= "$(git -C "$W" rev-parse "$AT")"|'
try 'chain: judged (taut)'     'chain: an unenumerated verdict'    mutation/chain.awk    's|if (bysub != byadd) {|if (bysub != bysub) {|'
try 'chain: killer (taut)'     'chain: a kill with no killer'     mutation/chain.awk    's|if (nokiller > 0) {|if (nokiller > nokiller) {|'
try 'fresh: zero rows (taut)'  'fresh: zero survivors'     mutation/ratchet.sh   's|if \[ "\$rows" = "0" \]; then|if [ "$rows" != "$rows" ]; then|'
try 'fresh: ancestry (taut)'   'fresh: recorded elsewhere' mutation/ratchet.sh   's|--is-ancestor "\$rec" "\$want"|--is-ancestor "$want" "$want"|'
try_set 'fresh: allowlist (taut)' 'fresh: a source change after|fresh: a replaced commit|fresh: a hidden submodule|tag: marker, then a source change|tag: a replaced commit' mutation/ratchet.sh   "s#grep -vxE 'mutation/survivors#grep -vxE '.*|mutation/survivors#"
try 'tag: a marker (taut)'     'tag: no survivors, no marker' mutation/ratchet.sh 's|if \[ "\$n" = "0" \]; then|if [ "$n" != "$n" ]; then|'
try 'tag: one marker (taut)'   'tag: two markers'          mutation/ratchet.sh   's|if \[ "\$n" != "1" \]; then|if [ "$n" != "$n" ]; then|'
try 'fresh: opset (taut)'      'fresh: other operator set' mutation/ratchet.sh   's|if \[ "\$opset" != "\$now" \]; then|if [ "$opset" != "$opset" ]; then|'
try 'audit: undecided (taut)'  'audit: unruled survivors'  mutation/ratchet.sh   's|if \[ "\$undecided" -gt 0 \]; then|if [ "$undecided" -gt "$undecided" ]; then|'
try 'stdin hash (taut)'      'writer: md5sum reads no stdin' mutation/lib.sh   's|\[ "\$got" = "\$2" \]|[ "$got" = "$got" ]|'
# The baseline count, compared with itself: every full run reads RAN, so
# both runs that fell short of it go red: the one that died of a signal, and
# the one that exited 0 (which is still refused).
try_set 'baseline count (taut)' 'outcome: a full run cut short|outcome: a full run short, exit 0' mutation/lib.sh       's|if \[ "\$n" -eq "\$want" \]; then echo RAN|if [ "$n" -eq "$n" ]; then echo RAN|'
try 'full crash (taut)'        'outcome: a full run cut short'   mutation/lib.sh       's|\[ "\$n" -lt "\$want" \]; then|[ "$n" -lt "$n" ]; then|'
try_set 'streak threshold (taut)' 'streak: three quiet crashes refuse|streak: three empty files refuse|streak: three missing files refuse' mutation/lib.sh       's|-ge "\$MUT_CRASH_STREAK_MAX" \]; then|-ge "$((MUT_CRASH_STREAK + 1))" ]; then|'
try 'stillborn threshold (taut)' 'stillborn: the control runs at the fifth' mutation/lib.sh   's|-ge "\$MUT_STILLBORN_STREAK_MAX" \]; then|-ge "$((MUT_STILLBORN_STREAK + 1))" ]; then|'
try 'watch: version (taut)'    'watch: an old burl-mcp is refused'   mutation/run-watch.sh 's#"\$MCP_MIN" "\$v" | sort -V#"$MCP_MIN" "$MCP_MIN" | sort -V#'
echo
echo "no tautology arm -- these are EXISTENCE checks, so removal is the only mutation:"
echo "    results-missing check, token_present (drift), fresh: file exists,"
echo "    writer: population, fresh: no renames, fresh: no deletions, fresh: no replace,"
echo "    fresh: submodules, tag: exact marker, tag: committed, tag: as committed,"
echo "    tag: same tree"
echo "no tautology arm, deliberately -- fresh: full sha, fresh: population, compare: whole only,"
echo "    fresh: one commit line, compare: one pop line and tag: full sha compare to a constant"
echo "    or to what the value resolves to, and their removal arms cover them"
echo "no arm at all -- release_only's rec = want test is a fast path: with it"
echo "    removed, an equal commit is its own ancestor with an empty diff, so it"
echo "    is an equivalent mutant. The two guards inside it carry the arms."
echo "no arm of its own -- run-watch.sh's ssh exit and remote 'error' checks are"
echo "    backed by its group-line check, so either removed alone still counts the probe."
[ "$fail" = "0" ] && echo "gate mutations: every guard is the only thing holding its case, both arms." \
                  || { echo "gate mutations: FAILURES above." >&2; exit 1; }
