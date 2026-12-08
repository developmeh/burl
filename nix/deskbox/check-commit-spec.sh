#!/usr/bin/env bash
# check-commit-spec.sh JUSTFILE CHECK_COUNTS: plan 281 slices 1 and 2 --
# `just check` names the tree it verified and where each row came from,
# and `just check-commit [ref]` verifies a commit, never the working tree.
# Run by checks.burl-check-commit.
#
# Against the real recipes, in a throwaway git repo holding this justfile,
# check-counts.sh and a two-check components table, with a stub `nix` on
# PATH: no nix runs. The stub records every call's directory, arguments and
# routing environment, answers the evals, dry runs, flake check and logs
# the recipes ask for, and, for the Ctrl-C case, holds the flake check
# until it is released.
set -uo pipefail
justfile="$1"
counts="$2"

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
export HOME="$T/home" TMPDIR="$T/tmp"
mkdir -p "$HOME" "$TMPDIR" "$T/bin"
export GIT_AUTHOR_NAME=spec GIT_AUTHOR_EMAIL=spec@example.invalid
export GIT_COMMITTER_NAME=spec GIT_COMMITTER_EMAIL=spec@example.invalid
export STUB_RECORD="$T/record" STUB_SEEN="$T/seen" STUB_BUILDS="$T/builds"

fail() { echo "FAIL: $*"; echo "--- last output ---"; cat "$T/out" 2>/dev/null; exit 1; }
ok() { echo "ok: $*"; }

# The stub's interpreter by path: the nix sandbox has no /usr/bin/env.
printf '#!%s\n' "$(command -v bash)" >"$T/bin/nix"
cat >>"$T/bin/nix" <<'STUB'
printf '%s\t%s\tKIND=%s\tREMOTE=%s\tCONF=%s\n' "$PWD" "$*" \
  "${BURL_BUILD_KIND-}" "${NIX_REMOTE-}" "${NIX_CONFIG-}" >>"$STUB_RECORD"
case "$1" in
  --version) echo "nix (stub) 0" ;;
  eval)
    case "$*" in
      *builtins.currentSystem*) printf 'x86_64-linux' ;;
      *--apply*drvPath*)
        printf 'burl-a-spec\t/nix/store/aaaa-burl-a-spec.drv\nburl-b-spec\t/nix/store/bbbb-burl-b-spec.drv' ;;
      *--apply*) printf 'burl-a-spec\nburl-b-spec' ;;
      *) echo "stub nix: unexpected eval: $*" >&2; exit 1 ;;
    esac ;;
  build)
    # Every dry run: nothing to build.
    case "$*" in *--dry-run*) exit 0 ;; esac
    # CHECKALL: a store that stops at the first failure, --keep-going or
    # not, as an ssh-ng store does (measured 2026-12-05 on the desk).
    # STUB_FAILING is the checks that fail; each build names the first of
    # its targets that does, in nix's words, and builds nothing more.
    # STUB_MUTE: a build that fails and names nothing.
    printf '%s\n' "$*" >>"$STUB_BUILDS"
    [ -n "${STUB_MUTE:-}" ] && { echo "error: the stub fails and names nothing"; exit 1; }
    for a in "$@"; do
      n="${a##*.}"
      case " ${STUB_FAILING:-} " in
        *" $n "*)
          case "$n" in burl-a-spec) d=aaaa ;; *) d=bbbb ;; esac
          echo "error: Cannot build '/nix/store/$d-$n.drv'."
          echo "       Reason: builder failed with exit code 1."
          exit 1 ;;
      esac
    done ;;
  flake)
    cat src.txt >>"$STUB_SEEN"
    if [ -n "${STUB_FAILING:-}" ]; then
      n="${STUB_FAILING%% *}"
      case "$n" in burl-a-spec) d=aaaa ;; *) d=bbbb ;; esac
      echo "error: failed to build attribute 'checks.x86_64-linux.$n', build of '/nix/store/$d-$n.drv^*' failed: Cannot build '/nix/store/$d-$n.drv'."
      exit 1
    fi
    # STUB_RED: a red run whose two failing checks have a quote in their
    # names, in the words nix 2.34.8 used for a build failure and an
    # evaluation failure (measured 2026-11-29 on a probe flake).
    if [ -n "${STUB_RED:-}" ]; then
      echo "error: failed to build attribute 'checks.x86_64-linux.it's-red', build of '/nix/store/gsb3myc7n4x3mvf89ws7z7iyda1f8bzv-itsred.drv^*' failed: Cannot build '/nix/store/gsb3myc7n4x3mvf89ws7z7iyda1f8bzv-itsred.drv'."
      echo "       … while checking the derivation 'checks.x86_64-linux.it's-eval'"
      exit 1
    fi
    [ -n "${STUB_BUILT:-}" ] && echo "building '/nix/store/aaaa-burl-a-spec.drv'..."
    # --print-build-logs: nix prefixes each line of a build's log with the
    # derivation's name.
    [ -n "${STUB_BUILT:-}" ] && echo "burl-a-spec> 5 examples, 0 failures, 0 errors, 0 pending"
    if [ -n "${STUB_HANG:-}" ]; then
      : >"$STUB_HANG.started"
      # A bash that only catches SIGINT absorbs one landing between two
      # sleeps and loops on (measured: 3 hangs in about 200 loaded runs),
      # so the signals the cases send end the stub explicitly.
      # STUB_ABSORB_INT swaps the INT handler for one that swallows the
      # signal and carries on: the lost SIGINT, made certain instead of
      # one in seventy (the mutant case at the end of this file).
      if [ -n "${STUB_ABSORB_INT:-}" ]; then trap ':' INT; else trap 'exit 130' INT; fi
      trap 'exit 143' TERM HUP
      while [ ! -e "$STUB_HANG" ]; do sleep 0.1; done
    fi ;;
  log)
    # STUB_LOGFAIL: the log of a check is nowhere in the store nix reads, as
    # on the desk-pinned route (an ssh-ng store has no log operation).
    [ -n "${STUB_LOGFAIL:-}" ] && exit 1
    # STUB_LOGGATE: a file; the read of the second check's log waits for it.
    if [ -n "${STUB_LOGGATE:-}" ] && [ "${*: -1}" = ".#checks.x86_64-linux.burl-b-spec" ]; then
      for _ in $(seq 200); do [ -e "$STUB_LOGGATE" ] && break; sleep 0.1; done
    fi
    echo "3 examples, 0 failures, 0 errors, 0 pending" ;;
  config)
    # SSHNG-LIMITS: STUB_STORE is the store nix is pinned to, as burl-route's
    # NIX_CONFIG `store =` makes it; nix's own default is auto.
    case "$*" in
      "config show store") echo "${STUB_STORE:-auto}" ;;
      *) echo "stub nix: unexpected: $*" >&2; exit 1 ;;
    esac ;;
  *) echo "stub nix: unexpected: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$T/bin/nix"
# An ssh that records its arguments and answers the builder key's `limits`
# as STUB_SSH says: ok (the verb), old (a burl-boxd from before it, which
# refuses), or down (no connection).
printf '#!%s\n' "$(command -v bash)" >"$T/bin/ssh"
cat >>"$T/bin/ssh" <<'STUB'
printf '%s\n' "$*" >>"$STUB_RECORD.ssh"
case "${STUB_SSH:-down}" in
  ok) echo "max-jobs 8 cores 0" ;;
  old) echo "burl-deskbox: this key runs only nix-daemon --stdio, ask or hold, not: ${*: -1}" >&2; exit 2 ;;
  *) echo "ssh: connect to host deskbox port 22: Connection refused" >&2; exit 255 ;;
esac
STUB
chmod +x "$T/bin/ssh"
# A git that can be told to take SLOW_WT_REMOVE seconds over `worktree remove`,
# the first step of the recipe's cleanup, so a second signal can be made to
# land inside the cleanup instead of by luck. Everything else runs as git does.
real_git="$(command -v git)"
printf '#!%s\n' "$(command -v bash)" >"$T/bin/git"
cat >>"$T/bin/git" <<STUB
if [ -n "\${SLOW_WT_REMOVE:-}" ] && [ "\$1 \$2" = "worktree remove" ]; then sleep "\$SLOW_WT_REMOVE"; fi
exec $real_git "\$@"
STUB
chmod +x "$T/bin/git"
export PATH="$T/bin:$PATH"

repo="$T/repo"
mkdir -p "$repo/nix/deskbox"
cp "$justfile" "$repo/justfile"
# The nix sandbox has no /usr/bin/env, which the recipes' shebangs name;
# there they run under this bash instead. The recipes are otherwise as written.
if [ ! -x /usr/bin/env ]; then
  sed -i "s|^    #!/usr/bin/env bash\$|    #!$(command -v bash)|" "$repo/justfile"
fi
cp "$counts" "$repo/nix/deskbox/check-counts.sh"
printf '# components: backend plantuml\nburl-a-spec\tbackend\nburl-b-spec\tbackend\n' >"$repo/nix/check-components.tsv"
echo committed >"$repo/src.txt"
git -C "$repo" init -q -b master
git -C "$repo" add -A
git -C "$repo" commit -qm base
head="$(git -C "$repo" rev-parse --short HEAD)"

run() { (cd "$repo" && just "$@") >"$T/out" 2>&1; }
porcelain() { git -C "$repo" status --porcelain; }
worktrees() { git -C "$repo" worktree list --porcelain | grep -c '^worktree '; }

# --- slice 1 -----------------------------------------------------------

# AC1, AC4: a clean tree, named.
before="$(porcelain)"; : >"$STUB_RECORD"
BURL_BUILD_KIND=boxcheck NIX_CONFIG="builders = stub" run check || fail "S1 AC1: just check exited $?"
grep -qF "nix flake check: exit 0 -- HEAD $head, clean" "$T/out" || fail "S1 AC1: the verdict does not name HEAD $head, clean"
[ "$(porcelain)" = "$before" ] || fail "S1 AC4: git status changed"
ok "S1 AC1/AC4: a clean tree's verdict names HEAD $head and clean, and the tree is untouched"
cp "$STUB_RECORD" "$T/record.check"
total_check="$(grep -oE 'total: [0-9]+ examples, [0-9]+ failures' "$T/out")"

# AC2, AC4: a dirty tree, checked as it is and said so.
echo "edited, unstaged" >>"$repo/src.txt"
before="$(porcelain)"
run check || fail "S1 AC2: just check exited $?"
grep -qF "nix flake check: exit 0 -- HEAD $head, dirty (1 tracked file modified): this verdict describes the working tree, not HEAD" "$T/out" \
  || fail "S1 AC2: the verdict does not say dirty, the count, and that it describes the working tree"
[ "$(porcelain)" = "$before" ] || fail "S1 AC4: git status changed on a dirty tree"
ok "S1 AC2/AC4: a dirty tree's verdict says dirty (1 tracked file modified) and what it describes, and the tree is untouched"
git -C "$repo" checkout -q -- src.txt

# AC3: each row says where it came from, read off nix's `building` lines.
STUB_BUILT=1 run check || fail "S1 AC3: just check exited $?"
grep -qE '^  burl-a-spec .*\[built in this run\]$' "$T/out" || fail "S1 AC3: the check nix built is not marked built in this run"
grep -qE '^  burl-b-spec .*\[from the store\]$' "$T/out" || fail "S1 AC3: the check nix did not build is not marked from the store"
run check || fail "S1 AC3: second run exited $?"
[ "$(grep -c '\[from the store\]$' "$T/out")" = 2 ] || fail "S1 AC3: a run that built nothing does not mark every row from the store"
grep -q 'built in this run' "$T/out" && fail "S1 AC3: a run that built nothing marks a row built in this run"
ok "S1 AC3: the row nix built says built in this run, the other from the store, and a run that built nothing says from the store for both"

# Plan 281, SSHNG-LIMITS: an ssh-ng store forwards no client setting, so on
# the desk-pinned route --max-jobs and --cores never reach the daemon. The
# limits line says so and names what the builder builds with, asked of its
# key's `limits`, or says why it could not; elsewhere it is as it was.
limits_line() { grep '^limits: ' "$T/out"; }
rm -f "$STUB_RECORD.ssh"
run check || fail "SSHNG-LIMITS: just check exited $? on the local route"
[ "$(limits_line)" = "limits: --max-jobs 4" ] || fail "SSHNG-LIMITS: the local route's limits line changed: $(limits_line)"
[ -e "$STUB_RECORD.ssh" ] && fail "SSHNG-LIMITS: the local route ran ssh"
ok "SSHNG-LIMITS: off ssh-ng, the limits line is as it was, and nothing asks a builder"

pinned="ssh-ng://samuraipanzer@deskbox?ssh-key=/keys/desk"
STUB_STORE="$pinned" STUB_SSH=ok run check || fail "SSHNG-LIMITS: just check exited $? on the pinned route"
[ "$(limits_line)" = "limits: deskbox's own nix.conf, max-jobs 8 cores 0 (an ssh-ng store takes no client setting, so --max-jobs 4 does not reach it)" ] \
  || fail "SSHNG-LIMITS: the pinned route's limits line: $(limits_line)"
grep -qE -- '-i /keys/desk .*samuraipanzer@deskbox limits$' "$STUB_RECORD.ssh" || fail "SSHNG-LIMITS: ssh was not asked limits as the store's user and key: $(cat "$STUB_RECORD.ssh")"
grep -qF 'BatchMode=yes' "$STUB_RECORD.ssh" || fail "SSHNG-LIMITS: the ask can prompt (no BatchMode)"
ok "SSHNG-LIMITS: on ssh-ng, the limits line names the builder's own max-jobs and cores and says the flags do not reach it"

BURL_CHECK_JOBS= STUB_STORE="$pinned" STUB_SSH=ok run check || fail "SSHNG-LIMITS: just check exited $? with no flags"
[ "$(limits_line)" = "limits: deskbox's own nix.conf, max-jobs 8 cores 0 (an ssh-ng store takes no client setting)" ] \
  || fail "SSHNG-LIMITS: with no flags, the line: $(limits_line)"
ok "SSHNG-LIMITS: with no flags set, the pinned line names no flags"

STUB_STORE="$pinned" STUB_SSH=old run check || fail "SSHNG-LIMITS: just check exited $? against an old burl-boxd"
[ "$(limits_line)" = "limits: deskbox's own nix.conf, unread: its burl-boxd has no limits verb (nix/deskbox/install.sh boxd installs one) (an ssh-ng store takes no client setting, so --max-jobs 4 does not reach it)" ] \
  || fail "SSHNG-LIMITS: against an old burl-boxd, the line: $(limits_line)"
ok "SSHNG-LIMITS: a builder from before the verb is unread, with the step that fixes it"

STUB_STORE="$pinned" STUB_SSH=down run check || fail "SSHNG-LIMITS: just check exited $? with the builder unreachable"
[ "$(limits_line)" = "limits: deskbox's own nix.conf, unread: ssh exited 255: ssh: connect to host deskbox port 22: Connection refused (an ssh-ng store takes no client setting, so --max-jobs 4 does not reach it)" ] \
  || fail "SSHNG-LIMITS: unreachable, the line: $(limits_line)"
grep -qF "nix flake check: exit 0 -- HEAD $head, clean" "$T/out" || fail "SSHNG-LIMITS: an unread limits line stopped the check"
ok "SSHNG-LIMITS: an unreachable builder is unread with ssh's reason, and the check carries on"

# Plan 281, COUNTS-EVAL: `just check <component>` reads every built check's
# derivation in one eval per attribute set (drvs_of), never one per check:
# on the desk-pinned route each nix call is an ssh connection, and 44 of
# them in a row, printing nothing, had the stall watchdog kill a real
# `just check ui` 20 min into its counts (2026-12-08).
: >"$STUB_RECORD"
run check backend || fail "COUNTS-EVAL: just check backend exited $?"
per=$(grep -cE $'\teval --raw \\.#checks\\.x86_64-linux\\.[^ \t]+\\.drvPath\t' "$STUB_RECORD")
[ "$per" = 0 ] || fail "COUNTS-EVAL: $per per-check drvPath eval(s); the counts read every built check's in one"
grep -qE '^  burl-a-spec ' "$T/out" && grep -qE '^  burl-b-spec ' "$T/out" || fail "COUNTS-EVAL: the counts table lost a row"
ok "COUNTS-EVAL: a component check reads its checks' derivations in one eval, and every row is counted"

# Plan 281, DESKCOUNTS: where nothing in the store reads a log (the pinned
# route), the check nix built in this run is still counted, from the run's own
# log, and the one it did not build is named unreadable rather than read
# from the wrong store. Every `nix log` is told this machine's store.
: >"$STUB_RECORD"
STUB_BUILT=1 STUB_LOGFAIL=1 run check || fail "DESKCOUNTS: just check exited $?"
grep -qE '^  burl-a-spec  +5 examples, 0 failures.*\[built in this run\]$' "$T/out" || fail "DESKCOUNTS: the check built in this run is not counted from the run's log"
grep -qE '^  burl-b-spec  +no build log in this store' "$T/out" || fail "DESKCOUNTS: the cached check is not named unreadable"
grep -q INCOMPLETE "$T/out" || fail "DESKCOUNTS: the total is not marked INCOMPLETE"
grep -P '\tlog\b' "$STUB_RECORD" | grep -vqF 'log --store auto' && fail "DESKCOUNTS: a nix log read was not told --store auto"
grep -qF 'log --store auto' "$STUB_RECORD" || fail "DESKCOUNTS: no nix log read at all, so the control above proves nothing"
ok "DESKCOUNTS: a check built in this run is counted from its log where the store has none, and a cached one is named unreadable"

# Plan 281, DESKCOUNTS: the counts reach the log row by row. The step is
# watched for writes to its log, so a table printed only when it is done
# reads as a hang. The stub holds the second check's log until released; the
# first row must be in the output by then.
rm -f "$T/logrelease"
(cd "$repo" && STUB_LOGGATE="$T/logrelease" just check) >"$T/out" 2>&1 &
jpid=$!
seen=0
for _ in $(seq 100); do grep -qE '^  burl-a-spec  +3 examples' "$T/out" && { seen=1; break; }; sleep 0.1; done
alive=0; [ -e "/proc/$jpid" ] && alive=1
: >"$T/logrelease"; wait "$jpid"
[ "$seen" = 1 ] && [ "$alive" = 1 ] || fail "DESKCOUNTS: the first row was not in the log while the second check's log was still being read (seen=$seen alive=$alive)"
ok "DESKCOUNTS: a row reaches the log while the next check's log is still being read"

# --- slice 2 -----------------------------------------------------------

# The hazard, and AC1: a dirty working tree is not what check-commit
# verifies. The stub reads src.txt where nix runs.
echo "edited, unstaged" >>"$repo/src.txt"
before="$(porcelain)"; wt_before="$(worktrees)"; : >"$STUB_SEEN"; : >"$STUB_RECORD"
BURL_BUILD_KIND=boxcheck NIX_CONFIG="builders = stub" run check-commit || fail "S2 AC1: just check-commit exited $?"
[ "$(cat "$STUB_SEEN")" = committed ] || fail "S2 AC1: nix saw the working tree's edit: $(cat "$STUB_SEEN")"
grep -qF "nix flake check: exit 0 -- HEAD $head, clean" "$T/out" || fail "S2 AC1: the verdict does not name HEAD $head, clean"
[ "$(porcelain)" = "$before" ] || fail "S2 AC3: git status changed"
[ "$(worktrees)" = "$wt_before" ] || fail "S2 AC3: a worktree was left behind"
ok "S2 AC1: with an unstaged edit, check-commit checks HEAD $head clean, and nix never saw the edit"
total_commit="$(grep -oE 'total: [0-9]+ examples, [0-9]+ failures' "$T/out")"

# Same routing as `just check`: every nix call the same, with the same
# routing environment, but for the directory it ran in.
cut -f2- "$T/record.check" >"$T/calls.check"
cut -f2- "$STUB_RECORD" >"$T/calls.commit"
diff "$T/calls.check" "$T/calls.commit" >/dev/null || fail "routing: check-commit's nix calls differ from check's: $(diff "$T/calls.check" "$T/calls.commit")"
grep -q "^$repo	" "$STUB_RECORD" && fail "routing: a check-commit nix call ran in the caller's tree"
ok "routing: check-commit makes the same nix calls as check, with BURL_BUILD_KIND and NIX_CONFIG passed through, in its own tree"

# AC4: the same total as `just check` on the same commit.
[ -n "$total_check" ] && [ "$total_check" = "$total_commit" ] || fail "S2 AC4: totals differ: '$total_check' vs '$total_commit'"
ok "S2 AC4: the counts total matches just check's on the same commit ($total_commit)"
git -C "$repo" checkout -q -- src.txt

# AC2: a merge commit, named by its sha.
git -C "$repo" checkout -qb side
echo side >"$repo/side.txt"; git -C "$repo" add side.txt; git -C "$repo" commit -qm side
git -C "$repo" checkout -q master
git -C "$repo" merge -q --no-ff -m merge side
merge="$(git -C "$repo" rev-parse --short HEAD)"
git -C "$repo" reset -q --hard "$head"
run check-commit "$merge" || fail "S2 AC2: just check-commit $merge exited $?"
grep -qF "nix flake check: exit 0 -- HEAD $merge, clean" "$T/out" || fail "S2 AC2: the verdict does not name the merge $merge"
grep -qF "checking commit $merge" "$T/out" || fail "S2 AC2: the header does not name the merge $merge"
ok "S2 AC2: check-commit of a merge commit names it ($merge)"

# wait_bounded PID SECS: `wait` with a deadline. A run that outlives it has
# its whole group killed, so a hang reads as a failure here instead of a spec
# that never ends (measured: 3 hangs in about 200 loaded runs, killed by
# hand). Returns 1 when the deadline fired; the exit status is in $rc.
wait_bounded() {
  local p="$1" secs="$2" i
  for ((i = 0; i < secs * 10; i++)); do
    kill -0 "$p" 2>/dev/null || { wait "$p"; rc=$?; return 0; }
    sleep 0.1
  done
  kill -KILL -- "-$p" 2>/dev/null
  wait "$p" 2>/dev/null
  rc=$?
  return 1
}

# AC3: no leftover after a Ctrl-C mid-run. The run is held inside nix,
# then the whole process group gets SIGINT, as a terminal sends it.
before="$(porcelain)"; wt_before="$(worktrees)"
# Job control on, so the run is its own process group with SIGINT at its
# default: a non-interactive shell starts a background job with SIGINT
# ignored, which no child can trap, and the Ctrl-C would never land.
set -m
(cd "$repo" && STUB_HANG="$T/go" exec just check-commit) >"$T/out" 2>&1 &
pid=$!
set +m
for _ in $(seq 1 300); do [ -e "$T/go.started" ] && break; sleep 0.1; done
[ -e "$T/go.started" ] || fail "S2 AC3: the run never reached nix (the fixture did not fire)"
[ "$(worktrees)" -gt "$wt_before" ] || fail "S2 AC3: no worktree existed mid-run (the fixture did not fire)"
kill -INT -- "-$pid"
wait_bounded "$pid" 30 || fail "S2 AC3: the run was still going 30 s after Ctrl-C (a lost SIGINT hangs it)"
group_drained() { for _ in $(seq 1 100); do kill -0 -- "-$1" 2>/dev/null || return 0; sleep 0.1; done; return 1; }
# `just` can exit on the signal before the recipe's shell has finished
# cleaning up, and the cleanup now outlives it (it ignores a repeat signal),
# so what is left behind is read only once nothing of the run is alive.
group_drained "$pid" || fail "S2 AC3: the run's processes were still alive 10 s after Ctrl-C"
: >"$T/go"
[ "$rc" -ne 0 ] || fail "S2 AC3: an interrupted run exited 0"
[ "$(worktrees)" = "$wt_before" ] || fail "S2 AC3: a worktree was left behind after Ctrl-C"
ls "$TMPDIR" | grep -q '^burl-check-commit-' && fail "S2 AC3: the temporary directory was left after Ctrl-C"
[ "$(porcelain)" = "$before" ] || fail "S2 AC3: git status changed after Ctrl-C"
ok "S2 AC3: a Ctrl-C mid-run leaves no worktree and no temporary directory, and git status is unchanged (exit $rc)"


# The same for SIGTERM, which a killed session or a timeout sends. A second
# SIGTERM can follow the first by milliseconds (the run's own signal handling
# may forward one, and a supervisor may repeat it) and land while the recipe
# is cleaning up, so each round is also run with a second SIGTERM GAP seconds
# after the first. It repeats the rounds because the second signal lands in
# the cleanup only some of the time.
term_round() {
  local label="$1" gap="$2"
  before="$(porcelain)"; wt_before="$(worktrees)"; rm -f "$T/go" "$T/go.started"
  set -m
  (cd "$repo" && STUB_HANG="$T/go" exec just check-commit) >"$T/out" 2>&1 &
  pid=$!
  set +m
  for _ in $(seq 1 300); do [ -e "$T/go.started" ] && break; sleep 0.1; done
  [ -e "$T/go.started" ] || fail "S2 AC3 ($label): the run never reached nix (the fixture did not fire)"
  kill -TERM -- "-$pid"
  if [ -n "$gap" ]; then sleep "$gap"; kill -TERM -- "-$pid" 2>/dev/null; fi
  wait_bounded "$pid" 30 || fail "S2 AC3 ($label): the run was still going 30 s after SIGTERM"
  group_drained "$pid" || fail "S2 AC3 ($label): the run's processes were still alive 10 s after SIGTERM"
  : >"$T/go"
  [ "$rc" -ne 0 ] || fail "S2 AC3 ($label): a terminated run exited 0"
  [ "$(worktrees)" = "$wt_before" ] || fail "S2 AC3 ($label): a worktree was left behind after SIGTERM"
  ls "$TMPDIR" | grep -q '^burl-check-commit-' && fail "S2 AC3 ($label): the temporary directory was left after SIGTERM"
  [ "$(porcelain)" = "$before" ] || fail "S2 AC3 ($label): git status changed after SIGTERM"
}
term_round "TERM" ""
ok "S2 AC3: a SIGTERM mid-run leaves no worktree and no temporary directory either (exit $rc)"
for gap in 0.01 0.03 0.05; do
  for round in 1 2 3 4 5 6 7 8; do term_round "double TERM, ${gap}s apart, round $round" "$gap"; done
done
ok "S2 AC3: a second SIGTERM 10, 30 and 50 ms after the first, 8 rounds each, leaves nothing either"
# The same with the cleanup held open: `worktree remove` takes 0.4 s, and the
# second SIGTERM arrives 0.1 s after the first, inside it, every time.
export SLOW_WT_REMOVE=0.4
term_round "double TERM inside a slow cleanup" "0.1"
unset SLOW_WT_REMOVE
ok "S2 AC3: a second SIGTERM that lands inside the cleanup leaves nothing either"
# The mutant for the stub's SIGINT handling. The stub used to hold in a loop of
# sleeps with no handler that ended it, and a SIGINT landing between two
# sleeps was absorbed (3 hangs in about 200 loaded runs, not reproducible on
# demand). STUB_ABSORB_INT makes the stub absorb every SIGINT, which is that
# loss every time. Nothing the run does can end such a stub, so the deadline
# above must be what fires: a spec without wait_bounded would sit here
# forever. The Ctrl-C case above, green on the same stub with its handler, is
# the control: the same signal ends that run well inside the deadline.
before="$(porcelain)"; wt_before="$(worktrees)"; rm -f "$T/go" "$T/go.started"
set -m
(cd "$repo" && STUB_ABSORB_INT=1 STUB_HANG="$T/go" exec just check-commit) >"$T/out" 2>&1 &
pid=$!
set +m
for _ in $(seq 1 300); do [ -e "$T/go.started" ] && break; sleep 0.1; done
[ -e "$T/go.started" ] || fail "S2 AC3 mutant: the run never reached nix (the fixture did not fire)"
kill -INT -- "-$pid"
if wait_bounded "$pid" 3; then
  fail "S2 AC3 mutant: a stub that absorbs SIGINT still let the run end in 3 s (exit $rc), so the mutant did not bite"
fi
: >"$T/go"
group_drained "$pid" || fail "S2 AC3 mutant: the run's processes were still alive 10 s after the deadline kill"
ok "S2 AC3 mutant: a stub that absorbs SIGINT hangs the Ctrl-C case, and the 3 s deadline catches it (killed, exit $rc)"

# Plan 281, CHECKQUOTE (burl-ff's checkname pass, 2026-10-14): a red run
# names each failing check whole, even with a quote in its name. The old
# pattern stopped at the quote and printed `checks.x86_64-linux.it`.
rc=0; STUB_RED=1 run check || rc=$?
[ "$rc" -ne 0 ] || fail "CHECKQUOTE: a red flake check exited 0"
grep -qxF "    checks.x86_64-linux.it's-red" "$T/out" || fail "CHECKQUOTE: the build failure is not named whole"
grep -qxF "    checks.x86_64-linux.it's-eval" "$T/out" || fail "CHECKQUOTE: the evaluation failure is not named whole"
ok "CHECKQUOTE: a check with a quote in its name is named whole, for a build failure and an evaluation failure"

# Plan 281, CHECKALL: on a store that stops at the first failure, the flake
# check names one; every other check is built again in rounds, and the list
# says it is complete only when each has a verdict.
: >"$STUB_BUILDS"
rc=0; STUB_FAILING="burl-a-spec" run check || rc=$?
[ "$rc" -ne 0 ] || fail "CHECKALL: a red flake check exited 0"
grep -qF 'checks.x86_64-linux.burl-b-spec' "$STUB_BUILDS" || fail "CHECKALL: the check the flake check left unbuilt was not built again"
grep -qF 'checks.x86_64-linux.burl-a-spec' "$STUB_BUILDS" && fail "CHECKALL: the check already named failed was built again"
grep -qxF "    checks.x86_64-linux.burl-a-spec" "$T/out" || fail "CHECKALL: the flake check's own failure is not named"
grep -qF "every other check built and passed, so this list is complete" "$T/out" || fail "CHECKALL: a list with every verdict in is not called complete"
ok "CHECKALL: the check a first failure left unbuilt is built again and passes, and the list is called complete"

rc=0; STUB_FAILING="burl-a-spec burl-b-spec" run check || rc=$?
[ "$rc" -ne 0 ] || fail "CHECKALL: a red flake check exited 0"
grep -qxF "    checks.x86_64-linux.burl-a-spec" "$T/out" || fail "CHECKALL: the first failure is not named"
grep -qxF "    checks.x86_64-linux.burl-b-spec" "$T/out" || fail "CHECKALL: the failure found by building again is not named"
grep -qF "so this list is complete" "$T/out" || fail "CHECKALL: two failures, both named, not called complete"
ok "CHECKALL: a second failure the first one hid is named, and the list is called complete"

rc=0; STUB_FAILING="burl-a-spec" STUB_MUTE=1 run check || rc=$?
[ "$rc" -ne 0 ] || fail "CHECKALL: a red flake check exited 0"
grep -qF "this list is NOT complete: 1 check(s) have no verdict" "$T/out" || fail "CHECKALL: a round that named nothing did not say the list is incomplete"
grep -qxF "    burl-b-spec" "$T/out" || fail "CHECKALL: the check with no verdict is not named"
grep -qF "so this list is complete" "$T/out" && fail "CHECKALL: an incomplete list was called complete"
ok "CHECKALL: when building again names nothing, the list says it is not complete and names the check with no verdict"
echo "check-commit-spec: every case holds"
