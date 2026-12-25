#!/usr/bin/env bash
# nix/two-versions/run.sh [--table [--record]] OLD [NEW]: a released version (a tag, like v1.84.0) against NEW, HEAD by
# default. Commit first. Without --table it runs drive.sh, for an OLD that cannot talk to NEW at all (before 1.85).
# With --table it runs table.sh and compares its rows with tables/OLD.rows; --record writes that file instead.
# Builds on the build box like `just box-spec`, prints the log as it comes, and exits 0 when nothing failed. It runs each
# time: the result may stay in the box's store, so the verdict and the rows are read off the log.
set -uo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
usage() { echo "usage: nix/two-versions/run.sh [--table [--record]] OLD [NEW]" >&2; exit 2; }
script=drive record=""
while [[ ${1:-} == --* ]]; do
  case $1 in --table) script=table ;; --record) record=1 ;; *) usage ;; esac
  shift
done
[ $# = 1 ] || [ $# = 2 ] || usage
[ -z "$record" ] || [ "$script" = table ] || usage
url() { local rev; rev=$(git -C "$repo" rev-parse --verify --quiet "$1^{commit}") || { echo "$1 is not a commit" >&2; exit 2; }; echo "git+file://$repo?rev=$rev"; }
old=$(url "$1") || exit 2
new=$(url "${2:-HEAD}") || exit 2
rows="$repo/nix/two-versions/tables/$1.rows"
recorded=""
[ "$script" = table ] && [ -z "$record" ] && [ -f "$rows" ] && recorded=$rows
slot=${BURL_BUILDSLOT:-$HOME/.claude/burl-buildslot.sh}
[ -x "$slot" ] || { echo "no $slot, so this does not know where to build" >&2; exit 2; }
log=$(mktemp) || exit 2
trap 'rm -f "$log"' EXIT
BURL_BUILD_KIND=boxbuild "$slot" nix build -L --eval-store auto --impure --no-link -f "$repo/nix/two-versions/run.nix" \
  --argstr tool "$new" --argstr old "$old" --argstr new "$new" --argstr script "$script" --argstr recorded "$recorded" \
  --argstr record "$record" --argstr rerun "$(date +%s%N)" 2>&1 | tee "$log"
[ "${PIPESTATUS[0]}" = 0 ] || exit 1
grep -q '> 0 failure(s)$' "$log" || exit 1
if [ -n "$record" ]; then
  mkdir -p "$(dirname "$rows")"
  sed -n '/> == table$/,/> == end table$/{//!s/^burl-two-versions> //p}' "$log" >"$rows"
  [ -s "$rows" ] || { echo "no rows in the log" >&2; exit 1; }
  echo "wrote $(wc -l <"$rows") rows to $rows"
fi
