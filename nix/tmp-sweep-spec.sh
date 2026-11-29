#!/usr/bin/env bash
# tmp-sweep-spec.sh TMP_SWEEP_SH: checks.burl-tmp-sweep. Runs the sweep on
# a fixture temp root and cache, with a fixed clock, and requires exactly
# the left-behind paths listed and every path still there afterwards.
set -uo pipefail
sweep="$1"
T="$(mktemp -d)"
holder=""
trap '[ -n "$holder" ] && kill "$holder" 2>/dev/null; rm -rf "$T"' EXIT
failed=0
ok() { echo "ok: $1"; }
bad() { echo "FAIL: $1"; failed=1; }

now=1800000000
old=$((now - 2 * 86400))
age() { find "$1" -exec touch -h -d "@$2" {} +; } # path epoch: the whole tree

root="$T/tmp" cache="$T/cache"
mkdir -p "$root" "$cache"
mkdir -p "$root/old" && echo x >"$root/old/f" && age "$root/old" $old
mkdir -p "$root/new" && echo x >"$root/new/f" && age "$root/new" $((now - 60))
mkdir -p "$root/stale-with-fresh-file" && echo x >"$root/stale-with-fresh-file/f" && age "$root/stale-with-fresh-file" $old
touch -d "@$((now - 60))" "$root/stale-with-fresh-file/f"
mkdir -p "$root/held" && age "$root/held" $old
mkdir -p "$root/.hidden-old" && age "$root/.hidden-old" $old
ln -s "$root/old" "$root/link-to-old"
# A cache whose worktree is gone, one whose worktree is here, and a gone
# one that was written a minute ago.
gone="$(echo "$T/no-such-worktree" | tr '/' '%')"
here="$(echo "$T" | tr '/' '%')"
recent="$(echo "$T/gone-but-busy" | tr '/' '%')"
mkdir -p "$cache/$gone" "$cache/$here" "$cache/$recent"
age "$cache/$gone" $old; age "$cache/$here" $old; age "$cache/$recent" $((now - 60))

(cd "$root/held" && exec sleep 300) &
holder=$!
for _ in $(seq 50); do [ "$(readlink "/proc/$holder/cwd")" = "$root/held" ] && break; sleep 0.1; done

run() { TMP_SWEEP_ROOT="$root" TMP_SWEEP_CACHE="$cache" TMP_SWEEP_NOW=$now bash "$sweep" >"$T/out" 2>&1; }
listed() { cut -f2 "$T/out" | grep -qxF "$1"; }

run; rc=$?
[ "$rc" = 0 ] && ok "exits 0" || bad "exit $rc"
listed "$root/old" && ok "a day-old dir nobody holds is listed" || bad "the old dir is not listed"
listed "$root/.hidden-old" && ok "a day-old dot-dir is listed" || bad "the old dot-dir is not listed"
listed "$root/new" && bad "a dir written a minute ago is listed" || ok "a fresh dir is not listed"
listed "$root/stale-with-fresh-file" && bad "an old dir with a fresh file inside is listed" || ok "an old dir with a fresh file inside is not listed"
listed "$root/held" && bad "a dir a live process has as its cwd is listed" || ok "a held dir is not listed"
listed "$root/link-to-old" && bad "a symlink is listed" || ok "a symlink is not listed"
listed "$cache/$gone" && ok "a cache whose worktree is gone is listed" || bad "the orphan cache is not listed"
listed "$cache/$here" && bad "a cache whose worktree exists is listed" || ok "a live worktree's cache is not listed"
listed "$cache/$recent" && bad "an orphan cache touched a minute ago is listed" || ok "a recently touched orphan cache is not listed"
grep -qx "total: 3 path(s), [0-9]* KB. Nothing was deleted." "$T/out" && ok "the total counts the three" || bad "total line: $(tail -1 "$T/out")"
for p in old new stale-with-fresh-file held .hidden-old link-to-old; do
  [ -e "$root/$p" ] || bad "$p was deleted"
done
[ -d "$cache/$gone" ] && ok "nothing was deleted" || bad "the orphan cache was deleted"

# The held case's control: the same dir, once its holder has exited.
kill "$holder"; wait "$holder" 2>/dev/null; holder=""
age "$root/held" $old
run
listed "$root/held" && ok "the same dir is listed once nothing holds it" || bad "the released dir is not listed"

# `just worktree-remove PATH` (CACHEGC): the real recipe, in a throwaway
# repo holding this justfile. A clean worktree goes with its cache; one
# with changes is refused by git and keeps both; PATH is read from where
# `just` was run.
if [ -n "${2:-}" ]; then
  export HOME="$T/home" XDG_CACHE_HOME="$T/xdg"
  export GIT_AUTHOR_NAME=spec GIT_AUTHOR_EMAIL=spec@example.invalid
  export GIT_COMMITTER_NAME=spec GIT_COMMITTER_EMAIL=spec@example.invalid
  mkdir -p "$HOME" "$T/repo"
  cp "$2" "$T/repo/justfile"
  # The nix sandbox has no /usr/bin/env, which the recipes' shebangs name.
  if [ ! -x /usr/bin/env ]; then
    sed -i "s|^    #!/usr/bin/env bash\$|    #!$(command -v bash)|" "$T/repo/justfile"
  fi
  git -C "$T/repo" init -q -b master && git -C "$T/repo" add -A && git -C "$T/repo" commit -qm base
  cachedir() { printf '%s/burl-crystal/%s' "$XDG_CACHE_HOME" "$(printf '%s' "$1" | tr '/' '%')"; }
  for w in clean dirty; do
    git -C "$T/repo" worktree add -q --detach "$T/wt-$w"
    mkdir -p "$(cachedir "$T/wt-$w")" && echo x >"$(cachedir "$T/wt-$w")/f"
  done
  echo edit >>"$T/wt-dirty/justfile"
  (cd "$T/repo" && just worktree-remove ../wt-clean) >"$T/wr.out" 2>&1; rc=$?
  if [ "$rc" = 0 ] && [ ! -e "$T/wt-clean" ] && [ ! -e "$(cachedir "$T/wt-clean")" ]; then
    ok "worktree-remove: a clean worktree, named relative to where just ran, goes with its cache"
  else
    bad "worktree-remove clean: rc $rc, worktree $([ -e "$T/wt-clean" ] && echo kept || echo gone), cache $([ -e "$(cachedir "$T/wt-clean")" ] && echo kept || echo gone): $(cat "$T/wr.out")"
  fi
  (cd "$T/repo" && just worktree-remove "$T/wt-dirty") >"$T/wr.out" 2>&1; rc=$?
  if [ "$rc" != 0 ] && [ -e "$T/wt-dirty" ] && [ -e "$(cachedir "$T/wt-dirty")/f" ]; then
    ok "worktree-remove: a worktree with changes is refused, and keeps its cache"
  else
    bad "worktree-remove dirty: rc $rc, worktree $([ -e "$T/wt-dirty" ] && echo kept || echo gone), cache $([ -e "$(cachedir "$T/wt-dirty")" ] && echo kept || echo gone)"
  fi
fi

[ "$failed" = 0 ] && echo "tmp-sweep-spec: every case holds"
exit "$failed"
