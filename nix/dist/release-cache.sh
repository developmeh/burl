#!/usr/bin/env bash
# The x86_64-linux paths a release pushes to burl.cachix.org (plan 282,
# LINUXCACHE).
#
#   bash nix/dist/release-cache.sh build
#
# Builds each installable in release-cache.installables, the file beside this
# one, and prints one store path per line, in the file's order. `just release`
# and .builds/release.yml's cache step both take their paths from here, so the
# local push and the tag build's push are the same set.
#
# Each installable is built on its own, so a path is always known by the
# installable that made it. Refuses, naming the installable, when one does not
# build or builds other than exactly one path, and when the list is empty: a
# push of fewer paths than listed would still read back clean.
set -uo pipefail
list="$(dirname "$0")/release-cache.installables"
[ "${1:-}" = build ] || { echo "usage: release-cache.sh build" >&2; exit 2; }
[ -r "$list" ] || { echo "release-cache: no list at $list" >&2; exit 1; }

n=0
while read -r installable; do
  case "$installable" in '' | '#'*) continue ;; esac
  n=$((n + 1))
  out="$(nix build --no-link --print-out-paths "$installable")" \
    || { echo "release-cache: $installable did not build" >&2; exit 1; }
  # shellcheck disable=SC2086 # one store path per word
  set -- $out
  [ "$#" = 1 ] || { echo "release-cache: $installable built $# path(s), not 1: '$out'" >&2; exit 1; }
  echo "release-cache: $installable -> $1" >&2
  echo "$1"
done < "$list"
[ "$n" -gt 0 ] || { echo "release-cache: $list lists no installable" >&2; exit 1; }
