#!/usr/bin/env bash
# box-spec-tree-spec.sh BOX_RUN_SH BOX_FETCH_SH: `just box-spec TREE FILE...` takes TREE
# as a commit of this repository, a worktree of it, or a separate clone,
# and checks each FILE in TREE's own repository before anything builds
# (plan 281, burl-a8: a separate clone's commit was refused as "not a file
# of" it, the check having read box-run.sh's repository).
#
# Nothing is built and no builder is asked: `nix` is a stub that records
# the build it was asked for, and HOME is a scratch directory, so neither
# burl-route nor heavyslot exists and the spec run is built here.
set -uo pipefail
box_run=$1 fetch=$2
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export HOME=$T/home
mkdir -p "$HOME"
export GIT_AUTHOR_NAME=spec GIT_AUTHOR_EMAIL=spec@example.invalid
export GIT_COMMITTER_NAME=spec GIT_COMMITTER_EMAIL=spec@example.invalid
git config --global init.defaultBranch main
git config --global protocol.file.allow always

# box-run.sh finds its repository from its own path.
repo=$T/repo
mkdir -p "$repo/nix/boxrun" "$repo/backend/spec"
cp "$box_run" "$repo/nix/boxrun/box-run.sh"
cp "$fetch" "$repo/nix/boxrun/box-fetch.sh"
echo 'it "x" { }' > "$repo/backend/spec/base_spec.cr"
git -C "$repo" init -q && git -C "$repo" add -A && git -C "$repo" commit -qm base
git clone -q "$repo" "$T/clone"
echo 'it "y" { }' > "$T/clone/backend/spec/only_clone_spec.cr"
git -C "$T/clone" add -A && git -C "$T/clone" commit -qm clone
git -C "$repo" worktree add -q "$T/wt"

mkdir -p "$T/bin"
{ echo "#!$(command -v bash)"; cat << 'EOF'; } > "$T/bin/nix"
if [ "$1 $2" = "config show" ]; then exit 0; fi
if [ "$1" = build ]; then
  out=$STUB_OUT
  mkdir -p "$out"
  echo 0 > "$out/rc"
  echo "stub build" > "$out/log"
  printf '%s\n' "$*" > "$out/args"
  echo "$out"
  exit 0
fi
exit 1
EOF
chmod +x "$T/bin/nix"
export PATH=$T/bin:$PATH

ok=0 failed=0
pass() { echo "ok: $1"; ok=$((ok + 1)); }
fail() { echo "not ok: $1"; sed 's/^/    /' "$T/err" >&2; failed=$((failed + 1)); }

# run NAME TREE FILE...: box-run.sh's spec arm; sets rc, and built=1 when the
# stub build was reached.
run() {
  export STUB_OUT=$T/out-$1
  rm -rf "$STUB_OUT"
  shift
  bash "$repo/nix/boxrun/box-run.sh" spec "$@" > "$T/stdout" 2> "$T/err"
  rc=$?
  built=0
  [ -f "$STUB_OUT/args" ] && built=1
}

run clone "$T/clone" backend/spec/only_clone_spec.cr
if [ "$rc" = 0 ] && [ "$built" = 1 ] && grep -q "git+file://$T/clone?rev=" "$STUB_OUT/args"; then
  pass "a separate clone's commit, with a file only it has, goes to the build"
else
  fail "a separate clone's commit, with a file only it has (rc $rc, built $built)"
fi

run missing "$T/clone" backend/spec/nowhere_spec.cr
if [ "$rc" = 2 ] && [ "$built" = 0 ] && grep -q "backend/spec/nowhere_spec.cr is not a file of" "$T/err"; then
  pass "a file missing from TREE is refused before any build"
else
  fail "a file missing from TREE (rc $rc, built $built)"
fi

run elsewhere "$T/clone" backend/spec/base_spec.cr
if [ "$rc" = 0 ] && [ "$built" = 1 ]; then
  pass "a file the clone shares with this repository goes to the build"
else
  fail "a shared file in the clone (rc $rc, built $built)"
fi

run worktree "$T/wt" backend/spec/base_spec.cr
if [ "$rc" = 0 ] && [ "$built" = 1 ]; then
  pass "a worktree of this repository goes to the build"
else
  fail "a worktree (rc $rc, built $built)"
fi

run notinrepo "$T/wt" backend/spec/only_clone_spec.cr
if [ "$rc" = 2 ] && [ "$built" = 0 ]; then
  pass "a worktree does not see a file only the clone has"
else
  fail "a worktree and the clone's file (rc $rc, built $built)"
fi

run commit "$(git -C "$repo" rev-parse HEAD)" backend/spec/base_spec.cr
if [ "$rc" = 0 ] && [ "$built" = 1 ]; then
  pass "a commit of this repository goes to the build"
else
  fail "a commit ref (rc $rc, built $built)"
fi

echo "$ok ok, $failed not ok"
[ "$failed" = 0 ] && [ "$ok" = 6 ]
