#!/usr/bin/env bash
# box-run.sh judge [--rerun] [--oracle V] SRC OLD NEW [LIST] | control [--rerun] OLD NEW LIST
#            | spec [--rerun] TREE FILE...
#
# `just box-judge` and `just box-spec`: build `plantumlJudge` or
# `boxSpecRun` (nix/boxrun/flake-module.nix says what each runs) and print
# the result. When the build box is up, the build goes there
# (`--max-jobs 0`). With no box at all, a spec run is built here, through
# the heavy-job pool, and a judge run is refused (exit 2): its JVMs belong
# on the box, and the refusal names the command that runs it here.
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
# (below), the judge's LIST copy, a control's staged sources, the build's
# error log.
hold=""
list=""
stage=""
errlog=""
cleanup() {
  if [ -n "$hold" ]; then kill "$hold" 2> /dev/null; fi
  if [ -n "$list" ]; then rm -f "$list"; fi
  if [ -n "$stage" ]; then rm -rf "$stage"; fi
  if [ -n "$errlog" ]; then rm -f "$errlog"; fi
}
trap cleanup EXIT
rerun=""
if [ "${1:-}" = --rerun ]; then rerun=$(date +%s%N); shift; fi
# A txt-diff, corpus or oracle-cmp run always runs. Each is stored whatever it
# found, and an oracle JVM can fail for a reason of its own (an
# `oracle-error`), so a stored result would hand that failure back on
# every later run of the same tree (burl-support's break pass on
# box-goldens found the same shape there).
case $kind in txtdiff | corpus | oraclecmp) if [ -z "$rerun" ]; then rerun=$(date +%s%N); fi ;; esac

# A txt-diff or corpus run builds this checkout as nix sees it, which
# leaves out untracked files: a new corpus source or a tool edit in an
# untracked file would be missing from the run without a word. So they
# are refused by name, as `just box-goldens` and `just box-mutant` refuse
# them (burl-support's break pass on 2d797f7e).
case $kind in
  txtdiff | corpus)
    untracked=$(git -C "$repo" ls-files --others --exclude-standard)
    if [ -n "$untracked" ]; then
      echo "box-$kind: refusing: nix cannot see these untracked files, so the run would go without them. Track them (git add), or remove them:" >&2
      sed 's/^/  /' <<< "$untracked" >&2
      exit 2
    fi
    ;;
esac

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

# A judge's or oracle-cmp's LIST entry P, as a path relative to SRC
# (which the caller has set), or refused by name. P may be absolute, as a
# local judge.sh run's list is, or relative to SRC. Only SRC is copied into
# the store, so a source outside it reads ERR in the sandbox. A `..` can
# leave SRC whichever way P is written (`../x.puml`, `$src/../x.puml`), so
# P is resolved first, by its text alone (`realpath -m -s`), and then
# checked: a symlink under SRC is left alone, since the store copies it as
# a link (plan 281 BOXJAVA, leftover 2).
under_src() {
  local abs
  case $1 in /*) abs=$1 ;; *) abs=$src/$1 ;; esac
  abs=$(realpath -m -s -- "$abs") || die "LIST names $1, which cannot be resolved"
  case $abs in
    "$src"/*) echo "${abs#"$src"/}" ;;
    *) die "LIST names $1, which is not under SRC $src" ;;
  esac
}

# The box takes builds when nix has a builder configured and the box
# answers. With no box at all (no builder configured, or `just box down`,
# which removes ~/.ssh/buildbox.addr) the build is done here. A box that
# exists but does not answer is refused at once rather than built against:
# with `--max-jobs 0`, nothing could build here either. Since the idle
# auto-down (nix/buildbox/idle.sh) that is the usual state of a box nobody
# has used for 30 minutes, and a box that ended itself keeps its address
# file, so the file says only that a box existed; whether it answers is
# asked.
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
elif [ "$kind" != spec ]; then
  # Every kind but `spec` runs JVMs, and those belong on the box (a
  # control runs shards only, but it is the laptop load the box is for:
  # plan 281 BOXCONTROL). With no
  # box, the run is refused and the laptop command named, never run here
  # instead (plan 281 BOXOFFLOAD, burl-coordinator's ruling on its AC 3).
  case $kind in
    judge) local_cmd="~/.claude/burl-heavyslot.sh plantuml/tools/svg-judge/judge.sh LIST OUTDIR OLD NEW" ;;
    control) local_cmd="plantuml/tools/svg-judge/control.sh LIST OLD_SHARD NEW_SHARD OUT" ;;
    oraclecmp) local_cmd="plantuml/tools/oracle-cmp/oracle-cmp.sh LIST OUTDIR JAR_A JAR_B (each JVM goes through heavyslot; JARs are paths to plantuml jars)" ;;
    txtdiff) local_cmd="plantuml/tools/txt-diff/run.sh CONSTRUCT [SEED] [COUNT] (each JVM goes through heavyslot)" ;;
    corpus) local_cmd="plantuml/tools/corpus/oracle.sh (each JVM goes through heavyslot)" ;;
    pixeldiff) local_cmd="~/.claude/burl-heavyslot.sh bash ui/spec/render/pixel-diff-dirs.sh A_DIR B_DIR [FUZZ]" ;;
    *) local_cmd="the tool by hand" ;;
  esac
  die "no build box is configured (no builder in nix's config, or no ~/.ssh/buildbox.addr since \`just box down\`), and a $kind run is not built here. Start one with \`just box up\`, or run it on this machine: $local_cmd"
else
  where="this machine"; build=(nix build)
  if [ -x "$HOME/.claude/burl-heavyslot.sh" ]; then build=("$HOME/.claude/burl-heavyslot.sh" "${build[@]}"); fi
fi

args=(--argstr tool "git+file://$repo")
if [ -n "$rerun" ]; then args+=(--argstr rerun "$rerun"); fi
case $kind in
  judge)
    # `--oracle V` judges against picture jar V (plantuml/flake-module.nix,
    # pictureJars) instead of the gates' target, the version
    # plantuml/picture-oracle.pin names.
    if [ "${1:-}" = --oracle ]; then
      [ -n "${2:-}" ] || die "--oracle names a version, like 1.2026.8"
      args+=(--argstr oracle "$2"); oracle=$2; shift 2
    fi
    [ $# = 3 ] || [ $# = 4 ] || die "usage: just box-judge [--rerun] [--oracle V] SRC OLD NEW [LIST]"
    [ -d "$1" ] || die "SRC $1 is not a directory"
    src=$(cd "$1" && pwd)
    old=$(tree_url "$2") || exit 2
    new=$(tree_url "$3") || exit 2
    args+=(--argstr kind judge --argstr src "$src" --argstr old "$old" --argstr new "$new")
    # LIST may name sources by absolute path, as a local judge.sh run's
    # does; each must lie under SRC, and is passed on relative to it
    # (`under_src`). A blank line passes, as it always has.
    if [ -n "${4:-}" ]; then
      [ -r "$4" ] || die "LIST $4 cannot be read"
      list=$(mktemp) || exit 1
      while read -r p _ || [ -n "$p" ]; do
        if [ -z "$p" ]; then echo; else under_src "$p"; fi
      done < "$4" > "$list" || exit 2
      args+=(--argstr list "$list")
    fi
    echo "box-judge: on $where; src $src; old $old; new $new; oracle ${oracle:-$(cut -d" " -f1 "$repo/plantuml/picture-oracle.pin"), the pinned target}" >&2
    ;;
  control)
    # A control's meaning is its list, so there is no default one
    # (burl-coordinator, plan 281 BOXCONTROL).
    [ $# = 3 ] || die "usage: just box-control [--rerun] OLD NEW LIST: name a list; a control's meaning is its list"
    old=$(tree_url "$1") || exit 2
    new=$(tree_url "$2") || exit 2
    [ -r "$3" ] || die "LIST $3 cannot be read"
    # control.sh names each source as LIST does, by absolute path. Each is
    # staged under that same path and the verdicts printed with it, so a
    # box run's lines read as a laptop control.sh run's on LIST, byte for
    # byte. A source that is missing stays missing, and reads ERR there as
    # it would here. Only absolute paths, because a relative one would be
    # named differently on each side; blank lines pass, as control.sh
    # skips them.
    stage=$(mktemp -d) || exit 1
    list=$(mktemp) || exit 1
    while IFS= read -r p || [ -n "$p" ]; do
      case $p in
        "") echo ;;
        /*)
          if [ -f "$p" ]; then cp --parents -- "$p" "$stage/" || die "could not stage $p"; fi
          echo "${p#/}"
          ;;
        *) die "LIST names \"$p\", which is not an absolute path; control.sh's verdicts name sources as LIST does, so name each by its absolute path" ;;
      esac
    done < "$3" > "$list" || exit 2
    # A list of blank lines only is no control (and `split` refuses a list
    # under 8 bytes: burl-support's break pass on ce237806).
    grep -q . "$list" || die "LIST $3 names no source"
    args+=(--argstr kind control --argstr src "$stage" --argstr list "$list" --argstr old "$old" --argstr new "$new")
    echo "box-control: on $where; old $old; new $new; $(grep -c . "$list") sources" >&2
    ;;
  oraclecmp)
    [ $# = 4 ] || die "usage: just box-oracle-cmp SRC VERSION_A VERSION_B LIST"
    [ -d "$1" ] || die "SRC $1 is not a directory"
    src=$(cd "$1" && pwd)
    # A jar is named by its picture-oracle version, which a person can
    # rebuild; plantuml/flake-module.nix's `pictureJars` says which exist,
    # and an unknown one is an evaluation error naming them.
    case $2$3 in *[!0-9.]*) die "VERSION_A and VERSION_B are picture-oracle versions, like 1.2026.8" ;; esac
    [ "$2" != "$3" ] || die "VERSION_A and VERSION_B are both $2; a jar compared with itself reads EQ on every source, which says nothing about a version"
    [ -r "$4" ] || die "LIST $4 cannot be read"
    list=$(mktemp) || exit 1
    while IFS= read -r p || [ -n "$p" ]; do
      [ -n "${p//[[:space:]]/}" ] || continue
      under_src "$p"
    done < "$4" > "$list" || exit 2
    args+=(--argstr kind oraclecmp --argstr src "$src" --argstr list "$list" --argstr a "$2" --argstr b "$3")
    echo "box-oracle-cmp: on $where; src $src; $2 against $3" >&2
    ;;
  spec)
    [ $# -ge 2 ] || die "usage: just box-spec [--rerun] TREE FILE..."
    tree=$(tree_url "$1") || exit 2
    shift
    rev=${tree##*rev=}
    # The files are looked up in TREE's own repository, the one `tree_url`
    # named: `git+file://<dir>?rev=<rev>`. Looked up in this script's
    # repository, a commit that exists only in a separate clone was
    # refused as "not a file of" it (plan 281, burl-a8). A worktree of
    # this repository shares its objects, and a commit ref names this
    # repository, so both read as before.
    tree_dir=${tree#git+file://}
    tree_dir=${tree_dir%%\?rev=*}
    for f in "$@"; do
      git -C "$tree_dir" cat-file -e "$rev:$f" 2> /dev/null || die "$f is not a file of $rev (name it from the repository root, e.g. backend/spec/x_spec.cr)"
    done
    args+=(--argstr kind spec --argstr tree "$tree" --argstr files "$*")
    echo "box-spec: on $where; tree $tree" >&2
    ;;
  txtdiff)
    # As plantuml/tools/txt-diff/run.sh takes them, less its workdir.
    usage="usage: just box-txt-diff CONSTRUCT [SEED] [COUNT] | --dir DIR"
    if [ "${1:-}" = --dir ]; then
      [ $# = 2 ] && [ -d "$2" ] || die "$usage"
      args+=(--argstr kind txtdiff --argstr src "$(cd "$2" && pwd)")
      echo "box-txt-diff: on $where; the .puml in $2" >&2
    else
      [ $# -ge 1 ] && [ $# -le 3 ] || die "$usage"
      case ${2:-1}${3:-100} in *[!0-9]*) die "SEED and COUNT are numbers; $usage" ;; esac
      args+=(--argstr kind txtdiff --argstr construct "$1" --argstr seed "${2:-1}" --argstr count "${3:-100}")
      echo "box-txt-diff: on $where; construct $1, seed ${2:-1}, count ${3:-100}" >&2
    fi
    ;;
  pixeldiff)
    # run.nix takes the two directories as `src` and `list`, and the fuzz
    # as `construct`: its argument names, reused rather than widened.
    [ $# = 2 ] || [ $# = 3 ] || die "usage: just box-pixel-diff A_DIR B_DIR [FUZZ]"
    [ -d "$1" ] && [ -d "$2" ] || die "A_DIR and B_DIR must be directories"
    # The store copies a symlink as a symlink, and one that points outside
    # its directory dangles in the build, where a run here would follow it
    # (burl-support's break pass on 82f0b00f). So links are refused.
    links=$(find "$1" "$2" -maxdepth 1 -name '*.png' -type l)
    if [ -n "$links" ]; then
      die "these PNGs are symlinks, which the box cannot follow; copy the directories with \`cp -rL\` first: $(tr '\n' ' ' <<< "$links")"
    fi
    case ${3:-0} in *[!0-9.%]*) die "FUZZ is a number or a percentage, like 0 or 1%" ;; esac
    args+=(--argstr kind pixeldiff --argstr src "$(cd "$1" && pwd)" --argstr list "$(cd "$2" && pwd)" --argstr construct "${3:-0}")
    echo "box-pixel-diff: on $where; $1 against $2 at fuzz ${3:-0}" >&2
    ;;
  corpus)
    [ $# = 0 ] || die "usage: just box-corpus-oracle"
    args+=(--argstr kind corpus)
    echo "box-corpus-oracle: on $where" >&2
    ;;
  *) die "usage: box-run.sh judge [--rerun] SRC OLD NEW [LIST] | control [--rerun] OLD NEW LIST | spec [--rerun] TREE FILE... | txtdiff ... | corpus | oraclecmp SRC VERSION_A VERSION_B LIST" ;;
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
elif [ "$kind" = control ]; then
  # As a laptop control.sh run prints: the tally, then any FAILED line.
  # The verdicts (OUT) are $out/verdicts.
  cat "$out/tally"
  cat "$out/stderr" >&2
  echo "box-control: verdicts (control.sh's OUT) are $out/verdicts" >&2
elif [ "$kind" = oraclecmp ]; then
  cat "$out/stderr" >&2
  if [ -f "$out/verdicts" ]; then cat "$out/verdicts"; fi
  if [ -f "$out/counts" ]; then cat "$out/counts"; fi
  echo "box-oracle-cmp: pages, keep/ (both sides of every DIFF and ERR), control/, diff/ and oracle.rc are in $out" >&2
elif [ "$kind" = pixeldiff ]; then
  cat "$out/stderr" >&2
  cat "$out/diffs"
else
  cat "$out/log"
fi
if [ "$kind" = txtdiff ]; then
  echo "box-txt-diff: classes.tsv and differences.txt are in $out" >&2
fi
# The manifest comes back into this checkout, as a run here would leave
# it, and only when its bytes changed.
if [ "$kind" = corpus ]; then
  manifest="$repo/plantuml/spec/fixtures/corpus/manifest.tsv"
  # A run that failed may have written part of a manifest (burl-support's
  # break pass on 2d797f7e), so only a clean one is copied.
  if [ "$(cat "$out/rc")" != 0 ]; then
    echo "box-corpus-oracle: the run failed (rc $(cat "$out/rc")); $manifest is left as it was" >&2
  elif [ ! -s "$out/manifest.tsv" ]; then
    echo "box-corpus-oracle: the run wrote no manifest; $manifest is left as it was" >&2
  elif cmp -s "$out/manifest.tsv" "$manifest"; then
    echo "box-corpus-oracle: the manifest is byte-identical to $manifest" >&2
  else
    install -m 0644 "$out/manifest.tsv" "$manifest" || exit 1
    echo "box-corpus-oracle: copied the new manifest to $manifest; read \`git diff\` on it" >&2
  fi
fi
echo "box-$kind: $out" >&2
exit "$(cat "$out/rc")"
