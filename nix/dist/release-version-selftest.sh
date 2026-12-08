#!/usr/bin/env bash
# Selftest for DEVVERSION's release steps (plan 282): `just release` and
# nix/dist/release-version.sh, with no network, no cache and no real build.
#
#   bash nix/dist/release-version-selftest.sh <justfile> <release-version.sh> \
#     [<release-cache.sh> <release-cache.installables>]
#
# Each example builds a throwaway repository holding the real justfile and the
# release-version.sh under test, with the release's gates stubbed:
#   mutation/ratchet.sh, nix/dist/release-models.sh, nix/dist/cache-darwin.sh
#         scripts that pass, or exit 1 when the example names them in $FAIL_AT
#   nix, cachix, curl
#         first on PATH: `nix build` prints one store path per installable
#         (release-cache.sh builds each on its own), cachix and curl
#         succeed, and cachix exits 1 when $FAIL_AT names it
# git and just are the real ones. Nothing here can push: the repository has no
# remote.
#
# Each refusal is paired with the happy path it differs from in one thing, so
# "it refused" cannot mean the fixture was wrong. The undo examples drive
# release-version.sh directly, since only a gate failure inside the recipe
# reaches undo, and they are the ones that prove the reset never reaches past
# the release commit. Running them against a copy with undo's guards removed
# must turn exactly those red: the flake check does that as its control.
set -uo pipefail
JUSTFILE="${1:?justfile}"; RV="${2:?release-version.sh}"
here="$(cd "$(dirname "$0")" && pwd)"
RC="${3:-$here/release-cache.sh}"; RCL="${4:-$here/release-cache.installables}"
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
pass=0 fail=0
ok()  { echo "PASS  $1"; pass=$((pass + 1)); }
bad() { echo "FAIL  $1"; fail=$((fail + 1)); }

stubs="$work/stubs"; mkdir -p "$stubs"
cat > "$stubs/nix" <<'EOF'
#!/usr/bin/env bash
# One path per call, named for the installable (its last argument).
last="${!#}"
[ "$1" = build ] && { echo "/nix/store/$(printf %s "$last" | md5sum | cut -c1-32)-${last##*.}"; exit 0; }
exit 0
EOF
cat > "$stubs/cachix" <<'EOF'
#!/usr/bin/env bash
case " ${FAIL_AT:-} " in *" cachix "*) echo "stub cachix: refused" >&2; exit 1 ;; esac
exit 0
EOF
printf '#!/usr/bin/env bash\nexit 0\n' > "$stubs/curl"
chmod +x "$stubs"/*
# No /usr/bin/env in the nix sandbox, so every script this writes or copies
# names this bash.
sed -i "1s|^#!.*|#!$BASH|" "$stubs"/*

gate() { # gate <name>: a stub that refuses when $FAIL_AT names it
  printf '#!/usr/bin/env bash\ncase " ${FAIL_AT:-} " in *" %s "*) echo "stub %s: refused" >&2; exit 1 ;; esac\nexit 0\n' "$1" "$1"
}

# repo <dir> <VERSION> [tag...]: a repository at one commit, with the tags given.
repo() {
  local d="$1" v="$2"; shift 2
  mkdir -p "$d/mutation" "$d/nix/dist" "$d/docs/release"
  sed "s|^    #!/usr/bin/env bash$|    #!$BASH|" "$JUSTFILE" > "$d/justfile"
  cp "$RV" "$d/nix/dist/release-version.sh"
  cp "$RC" "$d/nix/dist/release-cache.sh"
  cp "$RCL" "$d/nix/dist/release-cache.installables"
  gate ratchet > "$d/mutation/ratchet.sh"
  gate models > "$d/nix/dist/release-models.sh"
  gate darwin > "$d/nix/dist/cache-darwin.sh"
  chmod +x "$d/mutation/ratchet.sh" "$d/nix/dist/release-models.sh" "$d/nix/dist/cache-darwin.sh"
  sed -i "1s|^#!.*|#!$BASH|" "$d/mutation/ratchet.sh" "$d/nix/dist/release-models.sh" "$d/nix/dist/cache-darwin.sh"
  printf '%s\n' "$v" > "$d/VERSION"
  printf 'burl test release\n\nThe notes.\n' > "$d/docs/release/notes.md"
  git -C "$d" init -q -b master
  git -C "$d" -c user.name=t -c user.email=t@t add -A
  git -C "$d" -c user.name=t -c user.email=t@t commit -q -m "base"
  for t in "$@"; do git -C "$d" -c user.name=t -c user.email=t@t tag -a -m "$t" "$t"; done
}

release() { # release <dir> <version>: just release, output to $d/out
  local d="$1"
  ( cd "$d" && PATH="$stubs:$PATH" GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t \
      just release "$2" docs/release/notes.md ) > "$d.out" 2>&1
}

# 1. The release master works toward: -dev off in its own commit, the tag on
#    it, the next -dev after.
d="$work/happy"; repo "$d" 1.82.0-dev v1.81.0
base="$(git -C "$d" rev-parse HEAD)"
if release "$d" 1.82.0 \
   && [ "$(git -C "$d" rev-parse 'v1.82.0^{commit}')" = "$(git -C "$d" rev-parse HEAD~1)" ] \
   && [ "$(git -C "$d" show 'v1.82.0:VERSION')" = 1.82.0 ] \
   && [ "$(git -C "$d" log -1 --format=%s HEAD~1)" = "Release v1.82.0" ] \
   && [ "$(git -C "$d" diff --name-only HEAD~2 HEAD~1)" = VERSION ] \
   && [ "$(git -C "$d" rev-parse HEAD~2)" = "$base" ] \
   && [ "$(cat "$d/VERSION")" = 1.83.0-dev ] \
   && [ "$(git -C "$d" log -1 --format=%s HEAD)" = "Start 1.83.0-dev after v1.82.0" ] \
   && [ -z "$(git -C "$d" status --porcelain)" ]; then
  ok "1.82.0-dev released as 1.82.0: tag on \"Release v1.82.0\" (VERSION alone), master then reads 1.83.0-dev"
else
  bad "1.82.0-dev released as 1.82.0"; cat "$d.out"; git -C "$d" log --oneline --decorate
fi

# 2. A VERSION bumped by hand, as before: no release commit, the tag on HEAD.
d="$work/hand"; repo "$d" 1.81.1 v1.81.0
base="$(git -C "$d" rev-parse HEAD)"
if release "$d" 1.81.1 \
   && [ "$(git -C "$d" rev-parse 'v1.81.1^{commit}')" = "$base" ] \
   && [ "$(git -C "$d" rev-parse HEAD~1)" = "$base" ] \
   && [ "$(cat "$d/VERSION")" = 1.82.0-dev ]; then
  ok "VERSION bumped by hand to 1.81.1: tagged as it stands, master then reads 1.82.0-dev"
else
  bad "VERSION bumped by hand to 1.81.1"; cat "$d.out"; git -C "$d" log --oneline --decorate
fi

# 3-5. A gate refuses after the release commit: the commit is dropped, no tag,
#      master as it was.
for g in ratchet cachix darwin; do
  d="$work/refused-$g"; repo "$d" 1.82.0-dev v1.81.0
  base="$(git -C "$d" rev-parse HEAD)"
  if ! FAIL_AT="$g" release "$d" 1.82.0 \
     && [ "$(git -C "$d" rev-parse HEAD)" = "$base" ] \
     && [ "$(cat "$d/VERSION")" = 1.82.0-dev ] \
     && ! git -C "$d" rev-parse -q --verify refs/tags/v1.82.0 > /dev/null \
     && [ -z "$(git -C "$d" status --porcelain)" ] \
     && grep -q "stub $g: refused" "$d.out" && grep -q "^dropped " "$d.out"; then
    ok "the $g gate refuses after the release commit: the commit is dropped, no tag, master as it was"
  else
    bad "the $g gate refuses after the release commit"; cat "$d.out"; git -C "$d" log --oneline --decorate
  fi
done

# 6. A dirty tree: refused before anything is committed.
d="$work/dirty"; repo "$d" 1.82.0-dev v1.81.0
base="$(git -C "$d" rev-parse HEAD)"; echo stray > "$d/stray.txt"
if ! release "$d" 1.82.0 && [ "$(git -C "$d" rev-parse HEAD)" = "$base" ] && [ "$(cat "$d/VERSION")" = 1.82.0-dev ]; then
  ok "a dirty tree: refused, nothing committed"
else
  bad "a dirty tree"; cat "$d.out"
fi

# 7. A version no newer than the newest tag: refused, nothing committed.
d="$work/stale"; repo "$d" 1.81.0-dev v1.81.0
base="$(git -C "$d" rev-parse HEAD)"
if ! release "$d" 1.81.0 && [ "$(git -C "$d" rev-parse HEAD)" = "$base" ] && grep -q "not newer than v1.81.0" "$d.out"; then
  ok "v1.81.0 when v1.81.0 is tagged: refused, nothing committed"
else
  bad "v1.81.0 when v1.81.0 is tagged"; cat "$d.out"
fi

# 8. VERSION names another release: refused, nothing committed.
d="$work/other"; repo "$d" 1.83.0-dev v1.81.0
base="$(git -C "$d" rev-parse HEAD)"
if ! release "$d" 1.82.0 && [ "$(git -C "$d" rev-parse HEAD)" = "$base" ] && grep -q "VERSION says 1.83.0-dev" "$d.out"; then
  ok "1.82.0 asked while VERSION reads 1.83.0-dev: refused, nothing committed"
else
  bad "1.82.0 asked while VERSION reads 1.83.0-dev"; cat "$d.out"
fi

# 9. undo when HEAD is no longer the release commit: refused, history intact.
d="$work/undo-moved"; repo "$d" 1.82.0-dev v1.81.0
made="$(cd "$d" && GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t bash nix/dist/release-version.sh bump 1.82.0 . | awk '{print $2}')"
echo later > "$d/later.txt"; git -C "$d" add later.txt; git -C "$d" -c user.name=t -c user.email=t@t commit -q -m later
top="$(git -C "$d" rev-parse HEAD)"
if ! (cd "$d" && bash nix/dist/release-version.sh undo "$made" .) > "$d.out" 2>&1 \
   && [ "$(git -C "$d" rev-parse HEAD)" = "$top" ] && [ -f "$d/later.txt" ]; then
  ok "undo after another commit landed on the release commit: refused, that commit kept"
else
  bad "undo after another commit landed on the release commit"; cat "$d.out"; git -C "$d" log --oneline
fi

# 10. undo of a commit that changed more than VERSION: refused.
d="$work/undo-wide"; repo "$d" 1.82.0-dev v1.81.0
echo 1.82.0 > "$d/VERSION"; echo more > "$d/more.txt"
git -C "$d" add -A; git -C "$d" -c user.name=t -c user.email=t@t commit -q -m "Release v1.82.0"
wide="$(git -C "$d" rev-parse HEAD)"
if ! (cd "$d" && bash nix/dist/release-version.sh undo "$wide" .) > "$d.out" 2>&1 \
   && [ "$(git -C "$d" rev-parse HEAD)" = "$wide" ] && [ -f "$d/more.txt" ]; then
  ok "undo of a commit that changed more than VERSION: refused, nothing dropped"
else
  bad "undo of a commit that changed more than VERSION"; cat "$d.out"
fi

# 11. undo with uncommitted work: refused, the work kept.
d="$work/undo-dirty"; repo "$d" 1.82.0-dev v1.81.0
made="$(cd "$d" && GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t bash nix/dist/release-version.sh bump 1.82.0 . | awk '{print $2}')"
echo work > "$d/work.txt"
if ! (cd "$d" && bash nix/dist/release-version.sh undo "$made" .) > "$d.out" 2>&1 \
   && [ "$(git -C "$d" rev-parse HEAD)" = "$made" ] && [ -f "$d/work.txt" ]; then
  ok "undo with uncommitted work in the tree: refused, the work kept"
else
  bad "undo with uncommitted work in the tree"; cat "$d.out"
fi

# 12. The pair for 9-11: undo of the release commit alone, clean, drops it.
d="$work/undo-ok"; repo "$d" 1.82.0-dev v1.81.0
base="$(git -C "$d" rev-parse HEAD)"
made="$(cd "$d" && GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t bash nix/dist/release-version.sh bump 1.82.0 . | awk '{print $2}')"
if (cd "$d" && bash nix/dist/release-version.sh undo "$made" .) > "$d.out" 2>&1 \
   && [ "$(git -C "$d" rev-parse HEAD)" = "$base" ] && [ "$(cat "$d/VERSION")" = 1.82.0-dev ]; then
  ok "undo of the release commit alone, on a clean tree: dropped, VERSION reads 1.82.0-dev again"
else
  bad "undo of the release commit alone"; cat "$d.out"
fi

echo "release-version-selftest: $pass passed, $fail failed"
[ "$fail" = 0 ]
