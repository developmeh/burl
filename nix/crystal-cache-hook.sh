# Every dev shell's shellHook (plan 281, 121): a shell entered in a burl
# worktree gets the per-worktree Crystal cache that the justfile exports
# as CRYSTAL_CACHE_DIR, so a `crystal spec` typed by hand in two worktrees
# at once cannot delete the other's crystal-run-spec.tmp (#541). The
# worktree is the nearest directory at or above $PWD that holds a .git,
# which is where its justfile sits. A CRYSTAL_CACHE_DIR already set is
# left alone, and outside a worktree nothing is set, so Crystal keeps its
# own default. The default shell merges this hook once per component
# shell; the check on an empty value makes every run after the first a
# no-op.
if [ -z "${CRYSTAL_CACHE_DIR:-}" ]; then
  burl_cache_root=$PWD
  while [ "$burl_cache_root" != / ] && [ ! -e "$burl_cache_root/.git" ]; do
    burl_cache_root=$(dirname "$burl_cache_root")
  done
  if [ -e "$burl_cache_root/.git" ]; then
    CRYSTAL_CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/burl-crystal/$(printf '%s' "$burl_cache_root" | tr / %)"
    export CRYSTAL_CACHE_DIR
  fi
  unset burl_cache_root
fi
