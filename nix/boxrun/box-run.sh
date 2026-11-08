#!/usr/bin/env bash
# box-run.sh judge [--rerun] SRC OLD NEW [LIST] | spec [--rerun] TREE FILE...
#
# `just box-judge` and `just box-spec`: build `plantumlJudge` or
# `boxSpecRun` (nix/boxrun/flake-module.nix says what each runs) and print
# the result. When the build box is up, the build goes there
# (`--max-jobs 0`); otherwise it is built here, through the heavy-job pool.
#
# OLD, NEW and TREE are each a commit of this repository, or a checkout
# directory, which stands for its HEAD. A verdict names a tree a person can
# rebuild, so a directory with uncommitted changes to tracked files is
# refused; untracked files are named, because a commit's build cannot see
# them. The derivations themselves, and judge.sh, come from the checkout
# this script is in, uncommitted edits included.
#
# The judge's verdicts name each source by its path relative to SRC, not
# by the path a local judge.sh run is given. Compare them by that name.
# SRC is copied into the store whole, every file under it and not only the
# *.puml, so point it at a directory of sources, not a scratchpad.
#
# The result's store path, printed last, has no GC root: the next garbage
# collection may delete it. Copy what you need out of it.
#
# A run with the same inputs as one already in the store is not run again:
# its stored result is printed, and that is so for a failure too. To run a
# flaky spec or judge again, pass `--rerun`; run.nix says how it works.
set -uo pipefail
kind=${1:-}
shift || true
repo=$(cd "$(dirname "$0")/../.." && pwd)
die() { echo "box-$kind: $*" >&2; exit 2; }
# What is still held on the way out: the session that keeps the box awake
# (below), the judge's LIST copy, the build's error log.
hold=""
list=""
errlog=""
cleanup() {
  if [ -n "$hold" ]; then kill "$hold" 2> /dev/null; fi
  if [ -n "$list" ]; then rm -f "$list"; fi
  if [ -n "$errlog" ]; then rm -f "$errlog"; fi
}
trap cleanup EXIT
rerun=""
if [ "${1:-}" = --rerun ]; then rerun=$(date +%s%N); shift; fi

# A flake URL for the tree REF names, pinned to a commit.
tree_url() {
  local ref=$1 dir rev untracked
  if [ -d "$ref" ]; then
    dir=$(cd "$ref" && git rev-parse --show-toplevel 2> /dev/null) || die "$ref is not a git checkout"
    if [ -n "$(git -C "$dir" status --porcelain --untracked-files=no)" ]; then
      die "$ref has uncommitted changes to tracked files; commit them, or name a commit"
    fi
    untracked=$(git -C "$dir" ls-files --others --exclude-standard)
    if [ -n "$untracked" ]; then
      echo "box-$kind: $ref is built at its HEAD, without these untracked files:" >&2
      sed 's/^/  /' <<< "$untracked" >&2
    fi
    rev=$(git -C "$dir" rev-parse HEAD)
  else
    dir=$repo
    rev=$(git -C "$repo" rev-parse --verify --quiet "$ref^{commit}") || die "$ref is neither a directory nor a commit of $repo"
  fi
  echo "git+file://$dir?rev=$rev"
}

# The box takes builds when nix has a builder configured and the box
# answers. With no box at all (no builder configured, or `just box down`,
# which removes ~/.ssh/buildbox.addr) the build is done here. A box that
# exists but does not answer is refused at once rather than built against:
# with `--max-jobs 0`, nothing could build here either. Since the idle
# auto-down (nix/buildbox/idle.sh) that is the usual state of a box nobody
# has used for 30 minutes, and a stopped box keeps its address file, so
# the file says only that a box exists; whether it answers is asked.
builders=$(nix config show builders 2> /dev/null)
case $builders in @*) builders=$(grep -v '^[[:space:]]*#' "${builders#@}" 2> /dev/null) ;; esac
if [ -n "${builders//[[:space:]]/}" ] && [ -f "$HOME/.ssh/buildbox.addr" ]; then
  # An SSH session held from before the ping until the build ends. The box
  # stops itself after 30 minutes with no build and no SSH session, and
  # between the ping and the build's first connection lies the whole
  # evaluation: a box at 29:59 could stop in it, and nix would then fail
  # with "local builds are disabled" rather than this script's hint
  # (burl-support-3). A session open the whole time counts as busy, so
  # the box stays up until the build is done.
  #
  # It must also end when this script does, however it ends. An `ssh -N`
  # outlived a SIGKILL (an OOM kill, a reaped check): reparented and
  # alive, it kept the box busy, and the box never stopped (burl-support-3).
  # So the session's stdin is a pipe held open only by this script, on fd
  # 4, and the box runs `cat` on it: when this script dies by any means,
  # the kernel closes the pipe, `cat` reads end of file, and the session
  # ends. Every child this script starts from here on must be run with
  # `4>&-`, as the ping, the build and the tee below are: a child holding
  # fd 4 keeps the pipe open past this script's death, and the box awake
  # for the child's own lifetime (measured, burl-support-3's stand-in). A
  # build left running by a killed script keeps the box busy through its
  # own connection, and only that long. On a normal exit the session is
  # also killed by its pid.
  exec 4> >(exec ssh -T -o BatchMode=yes -o ConnectTimeout=10 buildbox 'cat > /dev/null' > /dev/null 2>&1)
  hold=$!
  if ! timeout 20 nix store ping --store ssh-ng://buildbox > /dev/null 2>&1 4>&-; then
    die "the build box does not answer (nix store ping --store ssh-ng://buildbox failed within 20 s); it may be stopped. Start it with \`just box up\`, then run this again"
  fi
  where="the build box"; build=(nix build --max-jobs 0)
else
  where="this machine"; build=(nix build)
  if [ -x "$HOME/.claude/burl-heavyslot.sh" ]; then build=("$HOME/.claude/burl-heavyslot.sh" "${build[@]}"); fi
fi

args=(--argstr tool "git+file://$repo")
if [ -n "$rerun" ]; then args+=(--argstr rerun "$rerun"); fi
case $kind in
  judge)
    [ $# = 3 ] || [ $# = 4 ] || die "usage: just box-judge [--rerun] SRC OLD NEW [LIST]"
    [ -d "$1" ] || die "SRC $1 is not a directory"
    src=$(cd "$1" && pwd)
    old=$(tree_url "$2") || exit 2
    new=$(tree_url "$3") || exit 2
    args+=(--argstr kind judge --argstr src "$src" --argstr old "$old" --argstr new "$new")
    # LIST may name sources by absolute path, as a local judge.sh run's
    # does; each must lie under SRC, and is passed on relative to it.
    if [ -n "${4:-}" ]; then
      [ -r "$4" ] || die "LIST $4 cannot be read"
      list=$(mktemp) || exit 1
      while read -r p _ || [ -n "$p" ]; do
        case $p in
          "$src"/*) echo "${p#"$src"/}" ;;
          /*) die "LIST names $p, which is not under SRC $src" ;;
          *) echo "$p" ;;
        esac
      done < "$4" > "$list" || exit 2
      args+=(--argstr list "$list")
    fi
    echo "box-judge: on $where; src $src; old $old; new $new" >&2
    ;;
  spec)
    [ $# -ge 2 ] || die "usage: just box-spec [--rerun] TREE FILE..."
    tree=$(tree_url "$1") || exit 2
    shift
    rev=${tree##*rev=}
    for f in "$@"; do
      git -C "$repo" cat-file -e "$rev:$f" 2> /dev/null || die "$f is not a file of $rev (name it from the repository root, e.g. backend/spec/x_spec.cr)"
    done
    args+=(--argstr kind spec --argstr tree "$tree" --argstr files "$*")
    echo "box-spec: on $where; tree $tree" >&2
    ;;
  *) die "usage: box-run.sh judge [--rerun] SRC OLD NEW [LIST] | spec [--rerun] TREE FILE..." ;;
esac

# The build's stderr is shown as it comes and kept, so that a box that
# went away anyway (the session above lost, the box stopped from outside)
# is named, not left to nix's own wording.
errlog=$(mktemp) || exit 1
exec 3> >(tee "$errlog" >&2 4>&-)
tee_pid=$!
rc=0
out=$(exec 4>&-; "${build[@]}" --impure --no-link --print-out-paths -f "$repo/nix/boxrun/run.nix" "${args[@]}" 2>&3) || rc=$?
exec 3>&-
wait "$tee_pid"
if [ "$rc" -ne 0 ]; then
  if [ "$where" = "the build box" ] && grep -qE 'local builds are disabled|Unable to start any build' "$errlog"; then
    echo "box-$kind: the build box stopped taking builds during this one; start it with \`just box up\`, then run this again" >&2
  fi
  exit 1
fi
if [ "$kind" = judge ]; then
  cat "$out/stderr" >&2
  if [ -f "$out/verdicts" ]; then cat "$out/verdicts"; fi
else
  cat "$out/log"
fi
echo "box-$kind: $out" >&2
exit "$(cat "$out/rc")"
