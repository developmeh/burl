#!/usr/bin/env bash
# box-render.sh [--out DIR] [NAME...]
#
# `just box-render`: `just render`'s harness on the build box (plan 281,
# SLICE BOXJAVA). It verifies the render goldens, never writing them, so
# the harness's `magick` calls run there and nothing renders here. With no
# NAME it renders every scenario; with names, those only (and the region
# sweep's presence half alone, which the log says). It builds
# `legacyPackages.renderVerify` through the build-slot wrapper as a
# boxbuild: one of the box's slots, `--max-jobs 0`, and a box that does
# not answer and cannot be woken is refused (exit 2), never rendered here
# instead.
#
# The render is of this checkout's tracked files as they are on disk,
# uncommitted edits included, because that is what `nix build` of the
# checkout sees. Untracked files are refused by name, as `just check`
# refuses them: a new scenario's `.rules` that nix cannot see would be
# rendered without its rules. `git add` them first.
#
# A red render keeps its evidence. For every scenario the harness named
# on a `FAIL` line, its actual image, its `<name>.diff.png` (when the
# failure was pixels) and its log and manifest are copied to DIR (default
# a fresh temporary directory, printed), with the harness's own log and
# exit status. The store path is printed too and has no GC root. The exit
# status is the harness's, as `just render`'s is.
set -uo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
cd "$repo" || exit 2
die() { echo "box-render: $*" >&2; exit 2; }
slot=${BURL_BUILDSLOT:-$HOME/.claude/burl-buildslot.sh}
# shellcheck source=box-fetch.sh
. "$repo/nix/boxrun/box-fetch.sh" || exit 2
[ -x "$slot" ] || die "the build-slot wrapper $slot is missing; it is what sends this to the box"

dest=""
if [ "${1:-}" = --out ]; then
  [ $# -ge 2 ] || die "usage: just box-render [--out DIR] [NAME...]"
  dest=$2; shift 2
  # Before the render, which is the expensive part: a refusal after it would
  # spend a whole box run and lose the store path.
  if [ -d "$dest" ] && [ -n "$(ls -A "$dest")" ]; then die "$dest is not empty, and a previous run's images would be mixed with this one's; name a new or empty directory"; fi
fi

scenarios=ui/spec/render/scenarios.tsv
list=""
count=0
for n in "$@"; do
  case $n in
    '' | *[!A-Za-z0-9._-]*) die "\"$n\" is not a scenario name (letters, digits, . _ -)" ;;
  esac
  awk -F '\t' -v n="$n" '!/^#/ && $1 == n { found = 1 } END { exit !found }' "$scenarios" \
    || die "no scenario $n in $scenarios"
  case "$list " in *" \"$n\" "*) continue ;; esac
  list+=" \"$n\""
  count=$((count + 1))
done

untracked=$(git ls-files --others --exclude-standard)
if [ -n "$untracked" ]; then
  echo "box-render: refusing to render: nix cannot see these untracked files, so the render would run without them." >&2
  echo "Track them (git add), or remove them:" >&2
  sed 's/^/  /' <<<"$untracked" >&2
  exit 2
fi

if [ -n "$list" ]; then
  args="{ names = [$list ]; }"
  echo "box-render: rendering $count scenario(s) on the build box:$list"
else
  args="{ }"
  echo "box-render: rendering every scenario on the build box"
fi
# Every run renders. The result is stored whatever the harness found, so
# without this a run on an unchanged tree would hand back the stored
# result without rendering anything (box-goldens' break pass found the
# same on b90f41c0).
nonce=$(date +%s%N)
expr="((builtins.getFlake \"git+file://$repo\").legacyPackages.x86_64-linux.renderVerify $args).overrideAttrs (_: { boxRun = \"$nonce\"; })"

# -L streams the build log to stderr as the run goes, which is what
# burl-route's stall watchdog watches. Without it a long run writes
# nothing for its whole length and is killed as a hang (plan 281).
rc=0
out=$(BURL_NEEDS=burl-render-exact BURL_BUILD_KIND=boxbuild "$slot" nix build -L --eval-store auto --impure --no-link --print-out-paths --expr "$expr") || rc=$?
if [ "$rc" -ne 0 ]; then
  echo "box-render: the build exited $rc, so nothing was rendered or copied (read its output above)" >&2
  exit "$rc"
fi
src=$(box_fetch_out "$out" burl-render-exact) || die "the build gave $out, which cannot be read from here (see above); nothing was copied"
if [ ! -f "$src/rc" ] || [ ! -d "$src/out" ]; then
  die "the build gave $out, which holds no rc or out/; nothing was copied"
fi

if [ -z "$dest" ]; then dest=$(mktemp -d -t burl-box-render-XXXXXXXX) || exit 1; fi
mkdir -p "$dest" || die "cannot make $dest"
cp "$src/log" "$dest/log" && cp "$src/rc" "$dest/rc" || die "cannot copy the log to $dest"
failed=$(sed -n 's/^FAIL \([A-Za-z0-9._-][A-Za-z0-9._-]*\)[: ].*/\1/p' "$src/log" | sort -u)
copied=0
for n in $failed; do
  for f in "$src/out/$n".*; do
    [ -e "$f" ] || continue
    install -m 0644 "$f" "$dest/${f##*/}" || die "could not copy $f to $dest"
    copied=$((copied + 1))
  done
done
echo "box-render: rendered in $out (no GC root); the harness exited $(cat "$src/rc")"
nfail=$(grep -c . <<<"$failed")
echo "box-render: $nfail scenario(s) FAIL; copied $copied file(s) for them, with log and rc, to $dest"
if [ "$(cat "$src/rc")" != 0 ] && [ "$nfail" = 0 ]; then
  echo "box-render: the harness failed outside any scenario (a region sweep, a worker, the pruning); read $dest/log"
fi
status=$(cat "$src/rc")
[ "$src" = "$out" ] || rm -rf "$src"
exit "$status"
