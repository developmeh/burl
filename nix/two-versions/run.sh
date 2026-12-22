#!/usr/bin/env bash
# nix/two-versions/run.sh OLD [NEW]: a released version (a tag, like v1.84.0) against NEW, HEAD by default. Commit first.
# Builds on the build box like `just box-spec`, prints the log as it comes, and exits 0 when nothing failed. It runs each time:
# the result may stay in the box's store, so the verdict is read off the log.
set -uo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
[ $# = 1 ] || [ $# = 2 ] || { echo "usage: nix/two-versions/run.sh OLD [NEW]" >&2; exit 2; }
url() { local rev; rev=$(git -C "$repo" rev-parse --verify --quiet "$1^{commit}") || { echo "$1 is not a commit" >&2; exit 2; }; echo "git+file://$repo?rev=$rev"; }
old=$(url "$1") || exit 2
new=$(url "${2:-HEAD}") || exit 2
slot=${BURL_BUILDSLOT:-$HOME/.claude/burl-buildslot.sh}
[ -x "$slot" ] || { echo "no $slot, so this does not know where to build" >&2; exit 2; }
log=$(mktemp) || exit 2
trap 'rm -f "$log"' EXIT
BURL_BUILD_KIND=boxbuild "$slot" nix build -L --eval-store auto --impure --no-link -f "$repo/nix/two-versions/run.nix" \
  --argstr tool "$new" --argstr old "$old" --argstr new "$new" --argstr rerun "$(date +%s%N)" 2>&1 | tee "$log"
[ "${PIPESTATUS[0]}" = 0 ] || exit 1
grep -q '> 0 failure(s)$' "$log"
