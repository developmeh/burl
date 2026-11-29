#!/usr/bin/env bash
# crystal-cache-hook-spec.sh HOOK JUSTFILE: the cases for
# nix/crystal-cache-hook.sh, the dev shells' CRYSTAL_CACHE_DIR (plan 281,
# 121). Each case sources HOOK in a fresh bash in a fixture worktree and
# compares what it exported. The value must be the one `just` exports from
# JUSTFILE in the same worktree, because `just spec` and a hand-typed
# `crystal spec` are meant to share one cache and `just tmp-sweep` reads
# the cache's name back as its worktree's path.
set -uo pipefail
hook=$(cd "$(dirname "$1")" && pwd)/$(basename "$1") justfile=$2
fails=0
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
ok() { echo "ok: $1"; }
no() { echo "FAIL: $1"; fails=$((fails + 1)); }

# What HOOK exports, run from directory $1 with the environment given
# after it; "<unset>" when it exports nothing.
hook_in() {
  local dir=$1
  shift
  (cd "$dir" && env -i HOME="$t/home" PATH="$PATH" "$@" bash -c '. "$1"; printf "%s\n" "${CRYSTAL_CACHE_DIR-<unset>}"' _ "$hook")
}

mkdir -p "$t/home" "$t/wt/backend/spec" "$t/linked/ui" "$t/plain/sub"
git init -q "$t/wt"
cp "$justfile" "$t/wt/justfile"
# A linked worktree's .git is a file, not a directory.
echo "gitdir: $t/wt/.git/worktrees/linked" > "$t/linked/.git"

want=$(cd "$t/wt/backend" && env -i HOME="$t/home" PATH="$PATH" just --evaluate CRYSTAL_CACHE_DIR)
got=$(hook_in "$t/wt/backend/spec")
if [ -n "$want" ] && [ "$got" = "$want" ]; then
  ok "from a subdirectory, the cache just exports ($got)"
else no "from a subdirectory: hook gave '$got', just gives '$want'"; fi

got=$(hook_in "$t/wt")
[ "$got" = "$want" ] && ok "from the worktree's root, the same" || no "from the root: '$got', want '$want'"

want=$(cd "$t/wt" && env -i HOME="$t/home" XDG_CACHE_HOME="$t/xdg" PATH="$PATH" just --evaluate CRYSTAL_CACHE_DIR)
got=$(hook_in "$t/wt/backend" XDG_CACHE_HOME="$t/xdg")
[ "$got" = "$want" ] && ok "XDG_CACHE_HOME moves it as it moves just's" || no "XDG_CACHE_HOME: '$got', want '$want'"

got=$(hook_in "$t/linked/ui")
want="$t/home/.cache/burl-crystal/$(printf '%s' "$t/linked" | tr / %)"
[ "$got" = "$want" ] && ok "a linked worktree, whose .git is a file" || no "linked worktree: '$got', want '$want'"

got=$(hook_in "$t/wt/backend" CRYSTAL_CACHE_DIR=/somewhere/else)
[ "$got" = /somewhere/else ] && ok "a CRYSTAL_CACHE_DIR already set is kept" || no "a set value was replaced by '$got'"

# Outside any worktree. The fixture sits under $TMPDIR, so this only
# means something if nothing above it holds a .git.
d=$t/plain/sub
while [ "$d" != / ] && [ ! -e "$d/.git" ]; do d=$(dirname "$d"); done
if [ "$d" != / ]; then
  no "the fixture's temp directory is inside a git worktree ($d), so the outside case cannot run"
else
  got=$(hook_in "$t/plain/sub")
  [ "$got" = "<unset>" ] && ok "outside a worktree, nothing is set" || no "outside a worktree it set '$got'"
fi

got=$(cd "$t/wt/backend" && env -i HOME="$t/home" PATH="$PATH" bash -c '. "$1"; first=$CRYSTAL_CACHE_DIR; cd /; . "$1"; [ -n "$first" ] && [ "$CRYSTAL_CACHE_DIR" = "$first" ] && echo same' _ "$hook")
[ "$got" = same ] && ok "sourced again, as the default shell does once per component, it changes nothing" || no "a second source changed the value"

if [ "$fails" = 0 ]; then echo "crystal-cache-hook-spec: every case holds"; else echo "crystal-cache-hook-spec: $fails case(s) failed"; exit 1; fi
