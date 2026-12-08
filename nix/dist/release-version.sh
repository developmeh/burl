#!/usr/bin/env bash
# release-version.sh -- VERSION around a release (plan 282, DEVVERSION; Paul,
# 2026-12-08). `just release` runs it; nix/dist/release-version-selftest.sh
# tests it on a throwaway repository.
#
#   release-version.sh bump <version> <worktree>
#   release-version.sh undo <sha> <worktree>
#   release-version.sh next <version> <worktree>
#
# Master's VERSION reads the next release with `-dev` (`1.82.0-dev`), so a
# build of master says it is not a release. A release takes the -dev off in
# a commit of its own, the tag names that commit, and master goes back to
# reading a -dev:
#
# bump  Before the gates. VERSION must read `<version>-dev`, or `<version>`
#       (a release bumped by hand, as before). <version> must be MAJOR.MINOR.PATCH
#       and greater than every v* tag. For `<version>-dev` it writes
#       <version>, commits that file alone as "Release v<version>", and prints
#       `made <sha>`; for a hand bump it commits nothing
#       and prints `kept HEAD`. Refuses a tree with any change in it first,
#       so the commit it makes holds VERSION and nothing else.
#
# undo  A gate refused after bump made its commit. Drops that commit, and
#       only that one: it refuses unless HEAD is <sha>, <sha> changed
#       VERSION alone, and the tree is clean. So it can never reach past the
#       commit bump made, nor throw away anything else.
#
# next  After the tag. Writes `<next>-dev`, <next> being the minor after
#       <version>, and commits it as "Start <next>-dev after v<version>". So
#       1.82.0 gives 1.83.0-dev, and a 1.81.1 patch, bumped by hand from a
#       master reading 1.82.0-dev, gives 1.82.0-dev back.
#
# Nothing is pushed. Exit 0 on success; 1 on a refusal, with the reason on
# stderr.
set -uo pipefail

die() { echo "release-version: $*" >&2; exit 1; }

semver_re='^[0-9]+\.[0-9]+\.[0-9]+$'

# 0 when $1 sorts strictly after $2 as MAJOR.MINOR.PATCH.
greater() {
  [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n 1)" = "$1" ]
}

clean_or_die() {
  local W="$1" dirty
  dirty="$(git -C "$W" status --porcelain)" || die "could not read the state of $W"
  [ -z "$dirty" ] || die "the working tree is not clean, so a release commit would carry more than VERSION:
$(printf '%s\n' "$dirty" | sed 's/^/  /')"
}

cmd="${1:-}"
case "$cmd" in
  bump)
    version="${2:?version}"; W="${3:?worktree}"
    [[ "$version" =~ $semver_re ]] || die "'$version' is not MAJOR.MINOR.PATCH"
    clean_or_die "$W"
    file="$(cat "$W/VERSION" 2>/dev/null)" || die "$W has no VERSION file"
    newest="$(git -C "$W" tag -l 'v[0-9]*' | sed 's/^v//' | grep -E "$semver_re" | sort -V | tail -n 1)"
    if [ -n "$newest" ] && ! greater "$version" "$newest"; then
      die "v$version is not newer than v$newest, the newest tag"
    fi
    if [ "$file" = "$version" ]; then
      echo "kept HEAD"
      exit 0
    fi
    [ "$file" = "$version-dev" ] || die "VERSION says $file, not $version-dev (or $version): release the version master is working toward, or bump VERSION in a commit first"
    printf '%s\n' "$version" > "$W/VERSION"
    git -C "$W" add VERSION && git -C "$W" commit -q -m "Release v$version" -- VERSION \
      || die "could not commit VERSION = $version"
    echo "made $(git -C "$W" rev-parse HEAD)"
    ;;
  undo)
    sha="${2:?sha}"; W="${3:?worktree}"
    head="$(git -C "$W" rev-parse HEAD)" || die "could not read HEAD"
    [ "$head" = "$sha" ] || die "HEAD is $head, not the release commit $sha; leaving it alone"
    changed="$(git -C "$W" diff --no-renames --name-only "$sha~1" "$sha")" || die "could not read what $sha changed"
    [ "$changed" = "VERSION" ] || die "$sha changed more than VERSION ($(echo $changed)); leaving it alone"
    clean_or_die "$W"
    git -C "$W" reset -q --hard "$sha~1" || die "could not drop $sha"
    echo "dropped $sha; VERSION reads $(cat "$W/VERSION") again"
    ;;
  next)
    version="${2:?version}"; W="${3:?worktree}"
    [[ "$version" =~ $semver_re ]] || die "'$version' is not MAJOR.MINOR.PATCH"
    clean_or_die "$W"
    IFS=. read -r major minor _ <<< "$version"
    next="$major.$((minor + 1)).0"
    printf '%s\n' "$next-dev" > "$W/VERSION"
    git -C "$W" add VERSION && git -C "$W" commit -q -m "Start $next-dev after v$version" -- VERSION \
      || die "could not commit VERSION = $next-dev"
    echo "VERSION reads $next-dev ($(git -C "$W" rev-parse --short HEAD))"
    ;;
  *)
    die "usage: release-version.sh bump <version> <worktree> | undo <sha> <worktree> | next <version> <worktree>"
    ;;
esac
