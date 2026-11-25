#!/usr/bin/env bash
# box-goldens.sh [NAME...]
#
# `just box-goldens`: record the render goldens on the build box and copy
# them into this checkout (plan 281, BOXOFFLOAD). With no NAME it records
# every scenario; with names, those scenarios only. It builds
# `legacyPackages.renderGoldens` (ui/flake-module.nix says what it runs)
# through the build-slot wrapper as a boxbuild: one of the box's slots,
# `--max-jobs 0`, and a box that does not answer and cannot be woken is
# refused (exit 2), never recorded here instead.
#
# The recording is of this checkout's tracked files as they are on disk,
# uncommitted edits included, because that is what `nix build` of the
# checkout sees. Untracked files are refused by name, as `just check`
# refuses them: a new scenario's `.rules` that nix cannot see would be
# recorded without its rules. `git add` them first.
#
# A frame is copied back only when its bytes differ from the golden
# already there, so an unchanged golden keeps its file. A golden whose
# scenario was not recorded is left alone, as `just goldens` leaves it.
# golden.renderer is copied back the same way. The report afterwards is
# `just goldens`' own (ui/spec/render/goldens-summary.sh), and the exit
# status is the recording's.
set -uo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
cd "$repo" || exit 2
die() { echo "box-goldens: $*" >&2; exit 2; }
slot=${BURL_BUILDSLOT:-$HOME/.claude/burl-buildslot.sh}
# shellcheck source=box-fetch.sh
. "$repo/nix/boxrun/box-fetch.sh" || exit 2
[ -x "$slot" ] || die "the build-slot wrapper $slot is missing; it is what sends this to the box"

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
  echo "box-goldens: refusing to record: nix cannot see these untracked files, so the recording would run without them." >&2
  echo "Track them (git add), or remove them:" >&2
  sed 's/^/  /' <<<"$untracked" >&2
  exit 2
fi

if [ -n "$list" ]; then
  args="{ names = [$list ]; }"
  echo "box-goldens: recording $count scenario(s) on the build box:$list"
else
  args="{ }"
  echo "box-goldens: recording every scenario on the build box"
fi
# Every run records. The recording builds whatever the harness finds, so
# a failed one is a stored result like any other, and without this a run
# on an unchanged tree would hand back the same failure from the store
# without recording anything (burl-support's break pass on b90f41c0). The
# attribute changes the derivation and nothing it runs.
nonce=$(date +%s%N)
expr="((builtins.getFlake \"git+file://$repo\").legacyPackages.x86_64-linux.renderGoldens $args).overrideAttrs (_: { boxRun = \"$nonce\"; })"

# -L streams the build log to stderr as the run goes, which is what
# burl-route's stall watchdog watches. Without it a long run writes
# nothing for its whole length and is killed as a hang (plan 281).
rc=0
out=$(BURL_NEEDS=burl-render-exact BURL_BUILD_KIND=boxbuild "$slot" nix build -L --eval-store auto --impure --no-link --print-out-paths --expr "$expr") || rc=$?
if [ "$rc" -ne 0 ]; then
  echo "box-goldens: the build exited $rc, so nothing was recorded or copied (read its output above)" >&2
  exit "$rc"
fi
src=$(box_fetch_out "$out" burl-render-exact) || die "the build gave $out, which cannot be read from here (see above); nothing was copied"
if [ ! -f "$src/rc" ] || [ ! -d "$src/golden" ]; then
  die "the build gave $out, which holds no rc or golden/; nothing was copied"
fi

dest=ui/spec/render/golden
same=0 changed=0 added=0
for f in "$src"/golden/*.png; do
  [ -e "$f" ] || continue
  g="$dest/${f##*/}"
  if [ -f "$g" ] && cmp -s "$f" "$g"; then
    same=$((same + 1))
    continue
  fi
  if [ -f "$g" ]; then changed=$((changed + 1)); else added=$((added + 1)); fi
  install -m 0644 "$f" "$g" || die "could not copy $f to $g"
done
renderer="ui/spec/render/golden.renderer"
renderer_news="unchanged"
if [ -f "$src/golden.renderer" ] && ! cmp -s "$src/golden.renderer" "$renderer"; then
  install -m 0644 "$src/golden.renderer" "$renderer" || die "could not copy $out/golden.renderer"
  renderer_news="copied"
fi

log=$(mktemp -t burl-box-goldens-XXXXXXXX.log) || exit 1
cp "$src/log" "$log"
echo "box-goldens: recorded in $out (no GC root; the log is copied to $log)"
echo "box-goldens: copied back $changed changed and $added new golden(s), left $same byte-identical; golden.renderer $renderer_news"
echo
bash ui/spec/render/goldens-summary.sh "$log"
status=$(cat "$src/rc")
[ "$src" = "$out" ] || rm -rf "$src"
exit "$status"
