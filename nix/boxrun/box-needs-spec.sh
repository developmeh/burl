#!/usr/bin/env bash
# box-needs-spec.sh BOX_GOLDENS_SH BOX_RENDER_SH BOX_FETCH_SH: `just box-goldens` and
# `just box-render` ask the router for a builder that carries
# burl-render-exact, so a recording or a render is never planned onto a
# builder whose renderer nobody has measured (plan 281, BOXGOLDENS).
#
# Nothing is built and no builder is asked: the build-slot wrapper is a stub
# that writes the BURL_NEEDS and BURL_BUILD_KIND it was handed and fails.
# The absence control is each script with its BURL_NEEDS assignment cut
# out: the stub must then read an empty BURL_NEEDS, or it could not have
# seen the real one.
set -uo pipefail
goldens=$1
render=$2
fetch=$3
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export HOME=$T/home
mkdir -p "$HOME"
export GIT_AUTHOR_NAME=spec GIT_AUTHOR_EMAIL=spec@example.invalid
export GIT_COMMITTER_NAME=spec GIT_COMMITTER_EMAIL=spec@example.invalid

repo=$T/repo
mkdir -p "$repo/nix/boxrun" "$repo/ui/spec/render"
printf 'a\t-\t4\t40x20\n' >"$repo/ui/spec/render/scenarios.tsv"
cp "$goldens" "$repo/nix/boxrun/box-goldens.sh"
cp "$render" "$repo/nix/boxrun/box-render.sh"
cp "$fetch" "$repo/nix/boxrun/box-fetch.sh"
# The control's copies: the same scripts without the assignment.
sed 's/BURL_NEEDS=burl-render-exact //' "$goldens" >"$repo/nix/boxrun/ctl-goldens.sh"
sed 's/BURL_NEEDS=burl-render-exact //' "$render" >"$repo/nix/boxrun/ctl-render.sh"
git -C "$repo" init -q && git -C "$repo" add -A && git -C "$repo" commit -qm base

cat >"$T/slot" <<STUB
#!$BASH
echo "needs=\${BURL_NEEDS-} kind=\${BURL_BUILD_KIND-}" >"$T/seen"
exit 7
STUB
chmod +x "$T/slot"
export BURL_BUILDSLOT=$T/slot

ok=0 notok=0
check() { # name, script, wanted line
  rm -f "$T/seen"
  bash "$repo/nix/boxrun/$2" >"$T/$1.log" 2>&1
  got=$(cat "$T/seen" 2>/dev/null)
  if [ "$got" = "$3" ]; then
    echo "ok   $1: the wrapper saw \"$got\""; ok=$((ok + 1))
  else
    echo "not ok $1: the wrapper saw \"$got\", wanted \"$3\""; notok=$((notok + 1))
    sed 's/^/    /' "$T/$1.log"
  fi
}
check box-goldens box-goldens.sh "needs=burl-render-exact kind=boxbuild"
check box-render box-render.sh "needs=burl-render-exact kind=boxbuild"
check control-goldens ctl-goldens.sh "needs= kind=boxbuild"
check control-render ctl-render.sh "needs= kind=boxbuild"
echo "$ok ok, $notok not ok"
[ "$notok" = 0 ]
