#!/usr/bin/env bash
# box-mutant.sh [--control] CHECK... -- SITE
# box-mutant.sh [--control] CHECK... -- --patch FILE
#
# `just box-mutant`: build the named checks on the build box against this
# checkout with one mutant applied, and say whether the mutant was killed
# and by which examples (plan 281, BOXOFFLOAD). The mutant is a SITE as
# mutation/run.sh takes it, `path:line:OPERATOR:token`, which `sites.awk`
# emits and `mutate.awk` applies; or a patch FILE, as `git diff` writes
# one. CHECK is a flake check's name, e.g. `burl-backend-spec`, or a
# PlantUML check's, e.g. `plantuml-judge-selftest` (those live under
# `legacyPackages.<system>.plantumlChecks`, not `checks`).
#
# This checkout is never written. The mutant is applied in a temporary
# detached worktree of HEAD, into which this checkout's uncommitted
# changes to tracked files are first copied and committed, so the mutant
# sits on the tree the caller has. That commit is on no branch. The
# temporary worktree is removed on every way out, and this checkout's
# `git status --porcelain` and tracked contents are compared before and
# after: a difference fails the run (exit 3).
#
# The build goes through ~/.claude/burl-buildslot.sh as a boxbuild: one
# of the box's slots, `--max-jobs 0`, and a box that cannot be woken is
# refused (exit 2). A mutant can loop, and on the box a looping build
# holds a slot every lane's check shares and memory they all draw on: a
# looping mutant once grew to 28 GB and reaped a check beside it
# (2026-10). So the build also gets nix's `--timeout` (BOX_MUTANT_TIMEOUT,
# default 1800 s) and `--max-silent-time` (BOX_MUTANT_SILENT, default
# 600 s). They bound the time, not the memory: a loop that allocates fast
# can still exhaust the box's memory before either fires. A per-build
# memory cap on the box is a separate item on plan 281's backlog.
# On the desk-pinned route those flags, and `--keep-going`, never reach
# the daemon (an ssh-ng store forwards no client setting), so the same
# bounds are also held here, around the client, and the checks are built
# in rounds until each has a verdict (plan 281, SSHNG-MUTANT).
#
# The verdict, one line per check, then one overall:
#   KILLED    the check failed; the examples Crystal named as failing are
#             listed, or "no example named" when the failure names none
#             (a compile error, or a check that is not a spec suite)
#   SURVIVED  the check passed with the mutant in it
#   NOT-APPLIED  the mutant did not land as given; nothing was built
# A kill is then checked against the unmutated tree, this checkout as nix
# sees it: a kill counts only if that tree passes the check. A pass in the
# store answers that for free. `--control` builds the unmutated check when
# the store has no answer; without it, such a kill is UNCONFIRMED.
# Exit 0 when every check killed it and each kill is confirmed, 1 when any
# survived, 2 for a refusal, a build that ran to no verdict, or a check the
# unmutated tree fails too, 3 when this checkout changed, 4 when a kill is
# unconfirmed.
set -uo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
here="$repo/mutation"
die() { echo "box-mutant: $*" >&2; exit 2; }
slot=${BURL_BUILDSLOT:-$HOME/.claude/burl-buildslot.sh}
# shellcheck source=box-fetch.sh
. "$repo/nix/boxrun/box-fetch.sh" || exit 2
[ -x "$slot" ] || die "the build-slot wrapper $slot is missing; it is what sends this to the box"
usage="usage: just box-mutant [--control] CHECK... -- path:line:OPERATOR:token | --patch FILE"

control=0
if [ "${1:-}" = --control ]; then control=1; shift; fi
checks=()
while [ $# -gt 0 ] && [ "$1" != -- ]; do
  case " ${checks[*]} " in *" $1 "*) ;; *) checks+=("$1") ;; esac
  shift
done
[ "${1:-}" = -- ] || die "$usage"
shift
[ "${#checks[@]}" -gt 0 ] || die "name at least one check, e.g. burl-backend-spec; $usage"
for c in "${checks[@]}"; do
  case $c in '' | *[!A-Za-z0-9._-]*) die "\"$c\" is not a check name" ;; esac
done
site="" patchfile=""
if [ "${1:-}" = --patch ]; then
  [ $# = 2 ] || die "$usage"
  [ -r "$2" ] && [ -s "$2" ] || die "patch $2 cannot be read, or is empty"
  patchfile=$(cd "$(dirname "$2")" && pwd)/$(basename "$2")
  what="patch $2"
else
  [ $# = 1 ] || die "one mutant per run; $usage"
  site=$1
  IFS=: read -r f ln op tok <<< "$site"
  [ -n "$f" ] && [ -n "$op" ] && [ -n "$tok" ] || die "site \"$site\" is not path:line:OPERATOR:token"
  case $ln in '' | *[!0-9]*) die "site \"$site\": line \"$ln\" is not a number" ;; esac
  git -C "$repo" cat-file -e "HEAD:$f" 2> /dev/null || die "$f is not a tracked file at HEAD (name it from the repository root)"
  what="site $site"
fi

cd "$repo" || exit 2
untracked=$(git ls-files --others --exclude-standard)
if [ -n "$untracked" ]; then
  echo "box-mutant: refusing: nix cannot see these untracked files, so the checks would run without them." >&2
  echo "Track them (git add), or remove them:" >&2
  sed 's/^/  /' <<< "$untracked" >&2
  exit 2
fi

# What this checkout is before, to compare after.
state() { git status --porcelain; git ls-files -s; git diff HEAD | sha256sum; }
before=$(state)

# A run killed with SIGKILL runs no trap, and leaves its temporary
# worktree on disk and registered (burl-support's break pass on
# 1fb73378). Each run records its pid beside its worktree, so a later run
# removes any whose run is gone, and says so.
git worktree list --porcelain | sed -n 's/^worktree //p' | grep '/burl-box-mutant-[^/]*/tree$' |
  while read -r old; do
    owner=$(cat "${old%/tree}/pid" 2> /dev/null)
    if [ -n "$owner" ] && kill -0 "$owner" 2> /dev/null; then continue; fi
    git worktree remove --force "$old" > /dev/null 2>&1
    rm -rf "${old%/tree}"
    echo "box-mutant: removed $old, left by a run that is gone (pid ${owner:-unknown})" >&2
  done
git worktree prune > /dev/null 2>&1

tmp=$(mktemp -d -t burl-box-mutant-XXXXXXXX) || exit 2
echo $$ > "$tmp/pid"
w="$tmp/tree"
caller="$tmp/caller.diff"
cleanup() {
  git -C "$repo" worktree remove --force "$w" > /dev/null 2>&1
  git -C "$repo" worktree prune > /dev/null 2>&1
  rm -rf "$tmp"
}
trap cleanup EXIT

git diff --binary HEAD > "$caller" || die "could not read this checkout's diff"
git worktree add --quiet --detach "$w" HEAD 2> "$tmp/wt.err" || { cat "$tmp/wt.err" >&2; die "could not make the temporary worktree"; }
if [ -s "$caller" ]; then
  git -C "$w" apply --binary --index "$caller" || die "this checkout's uncommitted changes did not apply to HEAD"
  git -C "$w" -c user.name=box-mutant -c user.email=box-mutant@localhost \
    commit --quiet --no-verify -m "box-mutant: the caller's uncommitted changes" || die "could not commit the caller's changes"
  echo "box-mutant: the mutant sits on HEAD plus this checkout's uncommitted changes ($(git diff --stat HEAD | tail -1 | sed 's/^ *//'))"
fi

if [ -n "$site" ]; then
  # shellcheck source=../../mutation/lib.sh
  . "$here/lib.sh"
  awk -v OP="$op" -v TOK="$tok" -v LN="$ln" -f "$here/mask.awk" -f "$here/mutate.awk" "$w/$f" \
    > "$tmp/mut" 2> "$tmp/muterr"
  cat "$tmp/mut" > "$w/$f"
  landed=$(mut_assert_landed "$w" "$f" "$op" "$tmp/muterr" "$ln")
  if [ "$landed" != yes ]; then
    echo "box-mutant: NOT-APPLIED $what ($landed); nothing was built"
    sed 's/^/  /' "$tmp/muterr" >&2
    exit 2
  fi
else
  # A patch has landed when it applies whole and changes something. It is
  # applied against the caller's tree, so a patch written against HEAD
  # alone may not apply, which is refused rather than half applied.
  if ! git -C "$w" apply --check "$patchfile" 2> "$tmp/muterr"; then
    echo "box-mutant: NOT-APPLIED $what (it does not apply to this checkout's tree); nothing was built"
    sed 's/^/  /' "$tmp/muterr" >&2
    exit 2
  fi
  git -C "$w" apply "$patchfile" || die "$what passed --check and then did not apply"
  if git -C "$w" diff --quiet; then
    echo "box-mutant: NOT-APPLIED $what (it changes nothing); nothing was built"
    exit 2
  fi
fi
echo "box-mutant: mutant, $what:"
git -C "$w" diff -U0 | sed -n 's/^\([-+][^-+]\)/  \1/p'
git -C "$w" add -A

# A check's attribute path. PlantUML's checks are
# `legacyPackages.<system>.plantumlChecks`, outside `checks`, so `nix flake
# check` leaves them out (plantuml/flake-module.nix); until plan 1354's
# backlog fix a mutant could not be run against one here. The names come
# from the flake, as nix/check-components reads them, never from a list.
# A flake check wins over a PlantUML check of the same name; no such pair
# exists today. plantumlChecks is evaluated only when a name asked for is
# not a flake check, so an evaluation error there cannot stop a run aimed
# at `checks` alone, and nix's own error is shown when a listing fails
# (burl-support's S1 and S2 on c221e219).
names_of() { # attribute: its names, space-separated with a space at each end
  local out
  out=$(nix eval --json "$repo#$1" --apply builtins.attrNames 2> "$tmp/eval.err") || { sed 's/^/  /' "$tmp/eval.err" >&2; return 1; }
  printf ' %s ' "$(tr -d '[]"' <<< "$out" | tr ',' ' ')"
}
flake_checks=$(names_of checks.x86_64-linux) || die "could not list the flake's checks (its nix eval error is above)"
plantuml_checks=" "
for c in "${checks[@]}"; do
  case $flake_checks in *" $c "*) continue ;; esac
  plantuml_checks=$(names_of legacyPackages.x86_64-linux.plantumlChecks) || die "could not list the flake's PlantUML checks (its nix eval error is above)"
  break
done
attr_of() {
  case $flake_checks in *" $1 "*) echo "checks.x86_64-linux.$1"; return ;; esac
  case $plantuml_checks in *" $1 "*) echo "legacyPackages.x86_64-linux.plantumlChecks.$1"; return ;; esac
  echo "checks.x86_64-linux.$1"   # neither: the build below then fails as "no check NAME"
}

# A check whose output is already in the store is not built again: nix
# keeps no failures, so it can only be one that passed on this exact
# tree before. It is named as such, so a SURVIVED that ran nothing is
# not read as a fresh pass.
declare -A stored=() drv=()
for c in "${checks[@]}"; do
  if box_path_info "$w#$(attr_of "$c")"; then stored[$c]=1; fi
  drv[$c]=$(nix path-info --derivation "$w#$(attr_of "$c")" 2> /dev/null) || die "no check $c"
done

# Where the build runs (plan 281, SSHNG-MUTANT). On the desk-pinned route
# it runs in the desktop's own store over ssh-ng, which forwards no client
# setting (nix 2.34.8's SSHStore::setOptions is empty): `--keep-going`,
# `--timeout` and `--max-silent-time` below never reach that daemon. So
# the time bounds are held here as well, and checks are built in rounds.
pins=$(box_stores "${BURL_NEEDS-}")
if [ -n "$pins" ]; then
  echo "box-mutant: route: pinned to $(tr '\n' ' ' <<< "$pins" | sed 's/ $//') (no client setting reaches it; the bounds and rounds here stand in)"
else
  echo "box-mutant: route: not pinned (nix's own --keep-going and time bounds apply)"
fi

# bounded LOG ATTR...: the build, under BOX_MUTANT_TIMEOUT and
# BOX_MUTANT_SILENT held here: `timeout` around the whole client, and a
# watch on the log that stops it once nothing new has been written for
# BOX_MUTANT_SILENT seconds. Stopping the client stops the build in the
# desktop's store too: measured 2026-12-07, a stamped sleep derivation the
# desk's stat listed at t+33 s was gone at t+105 s after its client was
# killed at t+75 s. Sets `stopped` to why it was stopped, or leaves it empty.
lim=${BOX_MUTANT_TIMEOUT:-1800} quiet=${BOX_MUTANT_SILENT:-600}
bounded() {
  local out=$1 pid size=-1 now still=0
  shift
  stopped=""
  timeout --kill-after=30 "$lim" env BURL_BUILD_KIND=boxbuild "$slot" nix build --no-link --keep-going \
    --timeout "$lim" --max-silent-time "$quiet" "$@" > "$out" 2>&1 &
  pid=$!
  while kill -0 "$pid" 2> /dev/null; do
    sleep 1
    now=$(stat -c %s "$out" 2> /dev/null || echo 0)
    if [ "$now" = "$size" ]; then still=$((still + 1)); else still=0 size=$now; fi
    if [ "$still" -ge "$quiet" ]; then
      stopped="silent for $quiet s"
      kill -TERM "$pid" 2> /dev/null
      break
    fi
  done
  wait "$pid"
  local rc=$?
  if [ -z "$stopped" ] && { [ "$rc" = 124 ] || [ "$rc" = 137 ]; }; then stopped="timed out after $lim s"; fi
  return "$rc"
}

# A check has its verdict once the log names its derivation failing, or
# its output is in a store.
verdict_in() { # LOG CHECK
  { grep -qF "'${drv[$2]}'" "$1" && grep -qE "(Cannot build|builder for) '${drv[$2]}'" "$1"; } || box_path_info "$w#$(attr_of "$2")"
}

# Rounds: a store that stops at the first failure, as an ssh-ng one does
# whatever --keep-going says, leaves every check after it unbuilt. So each
# round builds again only the checks with no verdict yet; one that names
# nothing new stops the run. Where --keep-going works, one round does.
log="$tmp/build.log"
: > "$log"
pending=("${checks[@]}")
round=0
while :; do
  round=$((round + 1))
  attrs=()
  for c in "${pending[@]}"; do attrs+=("$w#$(attr_of "$c")"); done
  rc=0
  bounded "$tmp/round$round.log" "${attrs[@]}" || rc=$?
  cat "$tmp/round$round.log" >> "$log"
  if [ -n "$stopped" ]; then
    cat "$log" >&2
    die "the build did not run to a verdict: $stopped, here; this is not a kill"
  fi
  case $rc in
    0 | 1 | 100 | 101) ;;
    *) cat "$log" >&2; die "the build exited $rc, which is not a check result (read its output above)" ;;
  esac
  if grep -qE 'local builds are disabled|Unable to start any build|timed out after|silent for|daemon disconnected' "$tmp/round$round.log"; then
    cat "$log" >&2
    die "the build did not run to a verdict (box gone, or a timeout); this is not a kill"
  fi
  left=()
  for c in "${pending[@]}"; do verdict_in "$log" "$c" || left+=("$c"); done
  [ "${#left[@]}" -gt 0 ] || break
  if [ "${#left[@]}" = "${#pending[@]}" ]; then
    cat "$log" >&2
    die "round $round gave no new verdict; still none for: ${left[*]}"
  fi
  echo "box-mutant: round $round: ${#left[@]} check(s) not built yet (${left[*]}); building them again"
  pending=("${left[@]}")
done

# A derivation's log: the one a store keeps, or, where no store keeps one
# (the build ran in the desktop's own store, which `nix log` cannot read),
# the tail nix quoted in this build's output. An empty log counts as none.
drv_log() {
  local text
  text=$(box_log "$1") || text=
  if [ -n "$text" ]; then printf '%s\n' "$text"; else nix_tail "$log" "$1"; fi
}

survived=0
killed=()
for c in "${checks[@]}"; do
  d=${drv[$c]}
  if grep -qF "'$d'" "$log" && grep -qE "(Cannot build|builder for) '$d'" "$log"; then
    names=$(drv_log "$d" | sed -n 's/^.*\(crystal spec [^ ]*:[0-9][0-9]* # .*\)$/\1/p' | sort -u)
    if [ -n "$names" ]; then
      killed+=("$c")
      echo "KILLED   $c, by $(grep -c . <<< "$names") example(s):"
      sed 's/^/    /' <<< "$names"
    else
      # Often the check never ran: a dependency failed first, such as the
      # shared spec binary not compiling, and the check's own log is
      # empty. So the derivations that failed are named, with the first
      # error line each one's log holds.
      killed+=("$c")
      echo "KILLED   $c, no example named: it failed without a failing-example line. What failed:"
      # nix 2.34 prints `Cannot build '<drv>'.` and, on the next line,
      # `Reason: builder failed ...` for a derivation that failed itself,
      # or `Reason: N dependency failed.` for one that never started.
      awk "/Cannot build '/ { d = \$0; sub(/.*Cannot build '/, \"\", d); sub(/'.*/, \"\", d); next }
           d != \"\" && /Reason: builder failed/ { print d } { d = \"\" }" "$log" | sort -u |
        while read -r d; do
          echo "    $d"
          # Colour codes stripped first: Crystal writes `\e[33;1mError`.
          drv_log "$d" | sed 's/\x1b\[[0-9;]*m//g' | grep -m 1 -E '(^|[^A-Za-z])Error' | sed 's/^/      /'
          # A harness that is not a Crystal suite, as most PlantUML checks
          # are, names the arm that failed on a FAIL line and never writes
          # "Error": up to five of those too, so the reason is in this output
          # (burl-support's F1 on c221e219).
          drv_log "$d" | sed 's/\x1b\[[0-9;]*m//g' | grep -m 5 -wE 'FAIL' | sed 's/^/      /'
        done
      kept=$(mktemp -t burl-box-mutant-build-XXXXXXXX.log) && cp "$log" "$kept" && echo "    the build's output is kept at $kept"
    fi
  elif box_path_info "$w#$(attr_of "$c")"; then
    if [ -n "${stored[$c]:-}" ]; then
      echo "SURVIVED $c (from the store: this exact tree passed it before, and nothing was run now)"
    else
      echo "SURVIVED $c"
    fi
    survived=1
  else
    cat "$log" >&2
    die "$c neither failed nor built; read the output above"
  fi
done

# A kill is the mutant's only if the unmutated tree passes the same check:
# a flaky example, a build reaped for memory on the shared box, or a
# dependency that fails on this tree already all read exactly like one
# (burl-support's break pass on 1fb73378). The unmutated tree is this
# checkout as nix sees it, and a pass of it is a store path, so asking
# costs no build. With --control, a check not in the store is built for
# the answer, in another box slot; without it, the kill is unconfirmed.
unconfirmed=0 notkill=0
for c in "${killed[@]}"; do
  ref="$repo#$(attr_of "$c")"
  if box_path_info "$ref"; then
    echo "  control: the unmutated tree passes $c (in the store), so the kill is the mutant's"
  elif [ "$control" = 1 ]; then
    if BURL_BUILD_KIND=boxbuild "$slot" nix build --no-link \
      --timeout "${BOX_MUTANT_TIMEOUT:-1800}" --max-silent-time "${BOX_MUTANT_SILENT:-600}" \
      "$ref" > "$tmp/control.log" 2>&1; then
      echo "  control: the unmutated tree passes $c (built now), so the kill is the mutant's"
    else
      echo "  control: NOT A KILL: the unmutated tree fails $c too, so this says nothing about the mutant"
      sed 's/^/    /' "$tmp/control.log" | tail -15
      notkill=1
    fi
  else
    echo "  control: UNCONFIRMED: the unmutated tree's $c is not in the store, so a flake or an existing failure would read the same. Run again with --control to build it"
    unconfirmed=1
  fi
done

cd "$repo" || exit 2
after=$(state)
if [ "$before" != "$after" ]; then
  echo "box-mutant: this checkout changed during the run; it should not have" >&2
  diff <(printf '%s\n' "$before") <(printf '%s\n' "$after") >&2
  exit 3
fi
echo "box-mutant: this checkout is unchanged"
if [ "$survived" = 1 ]; then echo "box-mutant: SURVIVED"; exit 1; fi
if [ "$notkill" = 1 ]; then echo "box-mutant: NOT A KILL (the unmutated tree fails too)"; exit 2; fi
if [ "$unconfirmed" = 1 ]; then echo "box-mutant: KILLED, UNCONFIRMED (no control)"; exit 4; fi
echo "box-mutant: KILLED"
exit 0
