#!/usr/bin/env bash
# cache-darwin.sh [FLAKE] -- build what a Nix user on Apple Silicon substitutes for burl through the Mac
# builder, and push it to the burl cache from here, so that `nix profile install` there downloads instead of
# compiling. `just release` runs it after the Linux push; it is also how a past tag is backfilled:
#
#   nix/dist/cache-darwin.sh 'git+file:///path/to/worktree-at-the-tag'
#
# FLAKE defaults to `.`. It must be a checkout of the tag you mean: a release artifact is built from its tag.
#
# WHAT IS PUSHED. packages.aarch64-darwin.{burl-ui,burl-mcp,burl-backend}: `burl-ui` is the package's default,
# what `nix profile install` resolves, and the other two are what `nix profile install .#burl-mcp` and
# `.#burl-backend` resolve. Not the zip: it is built outside the cache and attached to the tag (mac-dist.sh).
#
# HOW. The Mac builder has no shell and no hook (note 1603), so this machine does the pushing. Its paths are
# unsigned, and this user is not a trusted user, so `nix copy --from ssh-ng://macbuilder` into the real store
# fails ("lacks a signature by a trusted key"). They are copied with --no-check-sigs into a private store
# under a temporary directory instead (no trust is needed for a store nobody else reads). cachix reads each
# path from the real /nix/store on disk, not through NIX_REMOTE (measured: "pathIsSymbolicLink: does not
# exist"), so it runs under bwrap with that private store bound over /nix, together with its own closure and a
# CA bundle. cachix signs for the cache itself. The token never reaches this
# script: cachix reads ~/.config/cachix. Each narinfo is read back over HTTP afterwards, as the Linux push does.
#
# WHEN THE MAC DOES NOT ANSWER it says so and exits 0: a release must not fail because Paul's laptop is shut.
# It prints "darwin: NOT pushed" so the release notes can say that Nix on a Mac compiles for this release.
# Anything that goes wrong after the Mac answered (a build, a copy, a push, a narinfo not readable) exits 1.
#
# Environment, for the selftest (nix/dist/cache-darwin-selftest.sh):
#   BURL_MAC_STORE  the builder (default ssh-ng://macbuilder)
#   BURL_CACHE      the cache name (default burl)
#   BURL_MAC_LOCK   the lock mac-dist.sh also takes (default $XDG_RUNTIME_DIR/burl-mac-dist.lock)
#   BURL_DARWIN_ATTRS  the packages (default "burl-ui burl-mcp burl-backend")
set -uo pipefail

flake=${1:-.}
store=${BURL_MAC_STORE:-ssh-ng://macbuilder}
cache=${BURL_CACHE:-burl}
lock=${BURL_MAC_LOCK:-${XDG_RUNTIME_DIR:-/tmp}/burl-mac-dist.lock}
attrs=${BURL_DARWIN_ATTRS:-burl-ui burl-mcp burl-backend}

say() { echo "cache-darwin: $*" >&2; }
skip() { echo "darwin: NOT pushed: $*" >&2; exit 0; }
die() { echo "cache-darwin: $*" >&2; exit 1; }

command -v cachix >/dev/null || die "cachix is not on PATH"
command -v bwrap >/dev/null || die "bwrap is not on PATH"

# The Mac builds one thing at a time, and mac-dist.sh holds this lock while it does.
exec 9>"$lock" || die "cannot open the lock file $lock"
flock -w "${BURL_MAC_LOCK_WAIT:-3600}" 9 || skip "another mac-dist or cache push held the Mac for too long"

info=$(timeout "${BURL_MAC_PROBE_TIMEOUT:-30}" nix store info --store "$store" 2>&1) ||
  skip "the Mac builder $store did not answer (${info##*$'\n'}). Nix on a Mac compiles burl for this release until it is pushed (run $0 again with the Mac awake)."

installables=()
for a in $attrs; do installables+=("$flake#packages.aarch64-darwin.$a"); done
say "building ${installables[*]} on $store"
paths=$(nix build --eval-store auto --store "$store" --no-link --print-out-paths "${installables[@]}") ||
  die "the darwin build failed on $store"
[ "$(echo $paths | wc -w)" = "$(echo $attrs | wc -w)" ] ||
  die "built $(echo $paths | wc -w) path(s), expected $(echo $attrs | wc -w): '$paths'"

scratch=$(mktemp -d "${TMPDIR:-/tmp}/burl-cache-darwin-XXXXXXXX") || die "no temporary directory"
trap 'chmod -R u+w "$scratch" 2>/dev/null; rm -rf "$scratch"' EXIT
priv="local?root=$scratch"
cx=$(readlink -f "$(command -v cachix)")
cxroot=$(dirname "$(dirname "$cx")")
bundle=$(readlink -f "${SSL_CERT_FILE:-/etc/ssl/certs/ca-bundle.crt}")
caroot=$(echo "$bundle" | cut -d/ -f1-4)
say "copying the closure into a private store ($(echo $paths | wc -w) path(s) and what they need)"
# shellcheck disable=SC2086 # one store path per word
nix copy --no-check-sigs --from "$store" --to "$priv" $paths || die "copying from $store failed"
nix copy --to "$priv" "$cxroot" "$caroot" || die "copying cachix into the private store failed"
# shellcheck disable=SC2086
bwrap --bind "$scratch/nix" /nix --dev-bind /dev /dev --proc /proc \
  --ro-bind /etc/resolv.conf /etc/resolv.conf --ro-bind /etc/hosts /etc/hosts \
  --ro-bind "$HOME/.config/cachix" "$HOME/.config/cachix" --tmpfs /tmp \
  --tmpfs /etc/ssl --dir /etc/ssl/certs --ro-bind "$scratch$bundle" /etc/ssl/certs/ca-bundle.crt \
  --setenv HOME "$HOME" --setenv SSL_CERT_FILE /etc/ssl/certs/ca-bundle.crt \
  "$cx" push "$cache" $paths || die "cachix push to $cache failed"

for p in $paths; do
  h="$(basename "$p" | cut -d- -f1)"
  curl -fsS -o /dev/null "https://$cache.cachix.org/$h.narinfo" ||
    die "$p is not readable from https://$cache.cachix.org after the push"
done
echo "darwin: pushed to $cache and read back: $(echo $paths | wc -w) path(s)"
echo "$paths" | tr ' ' '\n' | sed 's/^/  /'
