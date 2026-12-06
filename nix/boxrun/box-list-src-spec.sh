#!/usr/bin/env bash
# box-list-src-spec.sh BOX_RUN_SH BOX_FETCH_SH: `just box-judge SRC OLD NEW LIST` and
# `just box-oracle-cmp SRC A B LIST` refuse, by name and before any build, a
# LIST entry that lies outside SRC however it is written, and pass every
# other entry on relative to SRC (plan 281 BOXJAVA, leftover 2: a relative
# `../x.puml` passed the under-SRC check and read ERR in the sandbox,
# where only SRC is copied).
#
# Nothing is built and no box is asked. A builder is made to look free
# (a burl-route stub that routes to the desktop, and a build-slot stub
# that runs the build it is handed) because both arms are refused without
# one; `nix` is a stub, HOME is scratch, and the stub build keeps the LIST
# box-run.sh handed it, which box-run.sh itself deletes on the way out.
set -uo pipefail
box_run=$1 fetch=$2
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export HOME=$T/home
mkdir -p "$HOME"
export GIT_AUTHOR_NAME=spec GIT_AUTHOR_EMAIL=spec@example.invalid
export GIT_COMMITTER_NAME=spec GIT_COMMITTER_EMAIL=spec@example.invalid

# box-run.sh finds its repository from its own path; the judge reads the
# picture-oracle pin for its banner, and OLD and NEW are its commits.
repo=$T/repo
mkdir -p "$repo/nix/boxrun" "$repo/plantuml"
cp "$box_run" "$repo/nix/boxrun/box-run.sh"
cp "$fetch" "$repo/nix/boxrun/box-fetch.sh"
echo "1.2026.8 stub" > "$repo/plantuml/picture-oracle.pin"
git -C "$repo" init -q && git -C "$repo" add -A && git -C "$repo" commit -qm base
rev=$(git -C "$repo" rev-parse HEAD)

# SRC, with one source in it and one beside it.
src=$T/corpus/src
mkdir -p "$src/sub"
echo '@startuml' > "$src/a.puml"
echo '@startuml' > "$src/sub/b.puml"
echo '@startuml' > "$T/corpus/x.puml"

mkdir -p "$T/bin"
{ echo "#!$(command -v bash)"; cat << 'EOF'; } > "$T/bin/nix"
if [ "$1" = build ]; then
  out=$STUB_OUT
  mkdir -p "$out"
  : > "$out/stderr"
  echo 0 > "$out/rc"
  printf '%s\n' "$*" > "$out/args"
  while [ $# -gt 0 ]; do
    if [ "$1" = --argstr ] && [ "$2" = list ]; then cp "$3" "$out/list"; fi
    shift
  done
  echo "$out"
  exit 0
fi
exit 1
EOF
# The router routes every boxbuild to the desktop; the slot runs what it
# is handed, so the build reaches the nix stub.
{ echo "#!$(command -v bash)"; printf "%s\n" "printf '%s\\n' 'route: desktop pool=deskcheck lock=deskcheck1' 'exit: 0'"; } > "$T/route"
{ echo "#!$(command -v bash)"; echo 'exec "$@"'; } > "$T/slot"
chmod +x "$T/bin/nix" "$T/route" "$T/slot"
export PATH=$T/bin:$PATH BURL_ROUTE=$T/route BURL_BUILDSLOT=$T/slot

ok=0 failed=0
pass() { echo "ok: $1"; ok=$((ok + 1)); }
fail() { echo "not ok: $1"; sed 's/^/    /' "$T/err" >&2; failed=$((failed + 1)); }

# run ARM NAME LINE...: the LIST is LINE..., one per line. Sets rc, and
# built=1 when the stub build was reached.
run() {
  local arm=$1
  export STUB_OUT=$T/out-$arm-$2
  rm -rf "$STUB_OUT"
  shift 2
  printf '%s\n' "$@" > "$T/list"
  case $arm in
    judge) bash "$repo/nix/boxrun/box-run.sh" judge "$src" "$rev" "$rev" "$T/list" ;;
    oraclecmp) bash "$repo/nix/boxrun/box-run.sh" oraclecmp "$src" 1.2026.8 1.2026.9 "$T/list" ;;
  esac > "$T/stdout" 2> "$T/err"
  rc=$?
  built=0
  [ -f "$STUB_OUT/args" ] && built=1
}

for arm in judge oraclecmp; do
  run "$arm" relative a.puml ../x.puml
  if [ "$rc" = 2 ] && [ "$built" = 0 ] && grep -qF "LIST names ../x.puml, which is not under SRC $src" "$T/err"; then
    pass "$arm: a relative ../x.puml is refused by name before any build"
  else
    fail "$arm: a relative ../x.puml (rc $rc, built $built)"
  fi

  run "$arm" dotdot "$src/../x.puml"
  if [ "$rc" = 2 ] && [ "$built" = 0 ] && grep -qF "LIST names $src/../x.puml, which is not under SRC" "$T/err"; then
    pass "$arm: an absolute path that leaves SRC through .. is refused by name"
  else
    fail "$arm: an absolute path through .. (rc $rc, built $built)"
  fi

  run "$arm" outside "$T/corpus/x.puml"
  if [ "$rc" = 2 ] && [ "$built" = 0 ] && grep -qF "LIST names $T/corpus/x.puml, which is not under SRC" "$T/err"; then
    pass "$arm: an absolute path outside SRC is still refused by name"
  else
    fail "$arm: an absolute path outside SRC (rc $rc, built $built)"
  fi

  # Every way of naming a source under SRC goes to the build, relative to
  # SRC; a `..` that stays inside SRC is resolved, not refused.
  run "$arm" inside a.puml "$src/sub/b.puml" sub/../a.puml "$src/sub/../sub/b.puml"
  want=$(printf '%s\n' a.puml sub/b.puml a.puml sub/b.puml)
  if [ "$rc" = 0 ] && [ "$built" = 1 ] && [ "$(cat "$STUB_OUT/list")" = "$want" ]; then
    pass "$arm: sources under SRC go to the build, each relative to SRC"
  else
    fail "$arm: sources under SRC (rc $rc, built $built, list: $(tr '\n' ' ' < "$STUB_OUT/list" 2> /dev/null))"
  fi
done

echo "$ok ok, $failed not ok"
[ "$failed" = 0 ] && [ "$ok" = 8 ]
