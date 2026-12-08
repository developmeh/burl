#!/usr/bin/env bash
# Selftest for LINUXCACHE (plan 282): what a release pushes to burl.cachix.org
# for x86_64-linux, with no network, no cache and no real build.
#
#   bash nix/dist/release-cache-selftest.sh <justfile> <release.yml> \
#     <release-cache.sh> <release-cache.installables> <release-version.sh>
#
# v1.80.2 to v1.82.0 pushed only the tag build's two paths, so a Linux Nix
# install (`nix profile install`, BURL_INSTALL=nix) compiled burl and raylib
# from source. Each example here goes red if that comes back:
#   - the list names the four installables, the Linux Nix packages among them;
#   - `just release` and release.yml's cache step take their paths from
#     release-cache.sh and name no installable of their own;
#   - release-cache.sh builds one path per installable and refuses otherwise;
#   - `just release`, run for real on a throwaway repository with nix, cachix
#     and curl stubbed, pushes and reads back exactly those paths, and refuses
#     to tag when one of them does not read back.
# git and just are the real ones. Nothing here can push: the repository has no
# remote, and cachix and curl are stubs that only record what they were asked.
set -uo pipefail
JUSTFILE="${1:?justfile}"; YML="${2:?release.yml}"; RC="${3:?release-cache.sh}"
RCL="${4:?release-cache.installables}"; RV="${5:?release-version.sh}"
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
pass=0 fail=0
ok()  { echo "PASS  $1"; pass=$((pass + 1)); }
bad() { echo "FAIL  $1"; fail=$((fail + 1)); }

WANT=(
  .#checks.x86_64-linux.burl-dist-gate-control
  .#packages.x86_64-linux.burl-dist-linux
  .#packages.x86_64-linux.default
  .#packages.x86_64-linux.burl-mcp
)

# 1. The list: every installable a release must push, the Linux Nix packages
#    among them, and nothing else.
listed="$(grep -v '^#' "$RCL" | grep .)"
for w in "${WANT[@]}"; do
  if grep -qxF -- "$w" <<<"$listed"; then ok "the list names $w"; else bad "the list names $w"; fi
done
if [ "$(grep -c . <<<"$listed")" = "${#WANT[@]}" ]; then
  ok "the list names ${#WANT[@]} installables and no others"
else
  bad "the list names ${#WANT[@]} installables and no others (it has: $(tr '\n' ' ' <<<"$listed"))"
fi

# 2. Both pushes read the list, and neither keeps a list of its own.
recipe="$(awk '/^release [^:]*:/ {on = 1; print; next} on && /^[^ #\t]/ {exit} on' "$JUSTFILE")"
cache_task="$(awk '/^  - cache: \|/ {on = 1; next} on && /^  - / {exit} on' "$YML")"
for where in recipe cache_task; do
  text="${!where}"
  name=$([ "$where" = recipe ] && echo "just release" || echo "release.yml's cache step")
  if [ -z "$text" ]; then bad "$name was found"; continue; fi
  if grep -qF 'bash nix/dist/release-cache.sh build' <<<"$text"; then
    ok "$name takes its paths from release-cache.sh"
  else
    bad "$name takes its paths from release-cache.sh"
  fi
  if grep -qE '\.#(checks|packages)\.x86_64-linux' <<<"$text"; then
    bad "$name names no installable of its own (it names: $(grep -oE '\.#(checks|packages)\.x86_64-linux\.[A-Za-z0-9_-]+' <<<"$text" | sort -u | tr '\n' ' '))"
  else
    ok "$name names no installable of its own"
  fi
done

# Stubs, first on PATH. nix: `build` prints one path per call, named for the
# installable, or two paths / a failure when $NIX_TWO / $NIX_FAIL names its
# last word. cachix and curl record their arguments in $LOG; curl fails for a
# narinfo whose hash is $CURL_MISS.
stubs="$work/stubs"; mkdir -p "$stubs"
cat > "$stubs/nix" <<'EOF'
#!/usr/bin/env bash
last="${!#}"; name="${last##*.}"
path="/nix/store/$(printf %s "$last" | md5sum | cut -c1-32)-$name"
[ "$1" = build ] || exit 0
[ "${NIX_FAIL:-}" = "$name" ] && { echo "stub nix: $last failed" >&2; exit 1; }
echo "$path"
[ "${NIX_TWO:-}" = "$name" ] && echo "${path}-extra"
exit 0
EOF
cat > "$stubs/cachix" <<'EOF'
#!/usr/bin/env bash
echo "cachix $*" >> "$LOG"
exit 0
EOF
cat > "$stubs/curl" <<'EOF'
#!/usr/bin/env bash
url="${!#}"
echo "curl $url" >> "$LOG"
[ -n "${CURL_MISS:-}" ] && [ "${url##*/}" = "$CURL_MISS.narinfo" ] && exit 22
exit 0
EOF
chmod +x "$stubs"/*
# No /usr/bin/env in the nix sandbox.
sed -i "1s|^#!.*|#!$BASH|" "$stubs"/*
path_of() { echo "/nix/store/$(printf %s "$1" | md5sum | cut -c1-32)-${1##*.}"; }

# 3. release-cache.sh on its own.
mkdir -p "$work/rc"
cp "$RC" "$work/rc/release-cache.sh"; cp "$RCL" "$work/rc/release-cache.installables"
rcrun() { PATH="$stubs:$PATH" bash "$work/rc/release-cache.sh" build > "$work/rc.out" 2> "$work/rc.err"; }
expected="$(for w in "${WANT[@]}"; do path_of "$w"; done)"
if rcrun && [ "$(cat "$work/rc.out")" = "$expected" ]; then
  ok "release-cache.sh prints one path per installable, in the list's order"
else
  bad "release-cache.sh prints one path per installable, in the list's order (got: $(tr '\n' ' ' < "$work/rc.out"))"
fi
if NIX_TWO=default rcrun; then
  bad "release-cache.sh refuses an installable that builds two paths"
elif grep -qF '.#packages.x86_64-linux.default built 2 path(s), not 1' "$work/rc.err"; then
  ok "release-cache.sh refuses an installable that builds two paths, and names it"
else
  bad "release-cache.sh names the installable that built two paths ($(cat "$work/rc.err"))"
fi
if NIX_FAIL=burl-mcp rcrun; then
  bad "release-cache.sh refuses an installable that does not build"
elif grep -qF '.#packages.x86_64-linux.burl-mcp did not build' "$work/rc.err"; then
  ok "release-cache.sh refuses an installable that does not build, and names it"
else
  bad "release-cache.sh names the installable that did not build ($(cat "$work/rc.err"))"
fi
rm -f "$work/rc/release-cache.installables"; printf '# nothing\n' > "$work/rc/release-cache.installables"
if rcrun; then bad "release-cache.sh refuses an empty list"; else ok "release-cache.sh refuses an empty list"; fi

# 4. `just release`, for real, on a throwaway repository with the gates passing.
gate() { printf '#!%s\nexit 0\n' "$BASH"; }
repo() { # repo <dir>
  local d="$1"
  mkdir -p "$d/mutation" "$d/nix/dist" "$d/docs/release"
  sed "s|^    #!/usr/bin/env bash$|    #!$BASH|" "$JUSTFILE" > "$d/justfile"
  cp "$RV" "$d/nix/dist/release-version.sh"
  cp "$RC" "$d/nix/dist/release-cache.sh"
  cp "$RCL" "$d/nix/dist/release-cache.installables"
  gate > "$d/mutation/ratchet.sh"; gate > "$d/nix/dist/release-models.sh"; gate > "$d/nix/dist/cache-darwin.sh"
  chmod +x "$d/mutation/ratchet.sh" "$d/nix/dist/release-models.sh" "$d/nix/dist/cache-darwin.sh"
  printf '1.82.0-dev\n' > "$d/VERSION"
  printf 'burl test release\n\nThe notes.\n' > "$d/docs/release/notes.md"
  git -C "$d" init -q -b master
  git -C "$d" -c user.name=t -c user.email=t@t add -A
  git -C "$d" -c user.name=t -c user.email=t@t commit -q -m base
  git -C "$d" -c user.name=t -c user.email=t@t tag -a -m v1.81.0 v1.81.0
}
release() { # release <dir>: just release 1.82.0, output to <dir>.out, calls to <dir>.log
  local d="$1"; : > "$d.log"
  ( cd "$d" && LOG="$d.log" PATH="$stubs:$PATH" GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t \
      GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t just release 1.82.0 docs/release/notes.md ) > "$d.out" 2>&1
}

d="$work/happy"; repo "$d"
want_push="cachix push burl $(tr '\n' ' ' <<<"$expected" | sed 's/ $//')"
if release "$d" && git -C "$d" rev-parse -q --verify refs/tags/v1.82.0 >/dev/null; then
  if grep -qxF "$want_push" "$d.log"; then
    ok "just release pushes the four paths, the Linux Nix packages among them"
  else
    bad "just release pushes the four paths (cachix was asked: $(grep '^cachix' "$d.log"))"
  fi
  read_back=0
  for w in "${WANT[@]}"; do
    h="$(basename "$(path_of "$w")" | cut -d- -f1)"
    grep -qxF "curl https://burl.cachix.org/$h.narinfo" "$d.log" && read_back=$((read_back + 1))
  done
  if [ "$read_back" = "${#WANT[@]}" ]; then
    ok "just release reads each of the four back from burl.cachix.org"
  else
    bad "just release reads each of the four back ($read_back read back)"
  fi
  if grep -qF "release closure in burl: ${#WANT[@]} path(s), each read back" "$d.out"; then
    ok "just release reports ${#WANT[@]} paths read back"
  else
    bad "just release reports ${#WANT[@]} paths read back"
  fi
else
  bad "just release tags with every path read back ($(tail -3 "$d.out"))"
fi

# ...and the same release when default does not read back: no tag.
d="$work/miss"; repo "$d"
miss="$(basename "$(path_of .#packages.x86_64-linux.default)" | cut -d- -f1)"
if CURL_MISS="$miss" release "$d"; then
  bad "just release refuses to tag when default does not read back"
elif git -C "$d" rev-parse -q --verify refs/tags/v1.82.0 >/dev/null; then
  bad "just release refuses to tag when default does not read back (it tagged)"
elif grep -qF -- "-default is not readable from https://burl.cachix.org after the push" "$d.out"; then
  ok "just release refuses to tag when default does not read back, and names it"
else
  bad "just release names the path that did not read back ($(tail -3 "$d.out"))"
fi

echo "release-cache-selftest: $pass passed, $fail failed"
[ "$fail" = 0 ]
