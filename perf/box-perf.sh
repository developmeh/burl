#!/usr/bin/env bash
# perf/box-perf.sh -- `just box-perf`: the performance harness on the
# build box, where the numbers are taken (plan 1509).
#
#   box-perf.sh synth N
#   box-perf.sh notebook FILE N SMALL_ID LARGE_ID WORD SCROLL_SID [OPEN_SID...]
#
# synth     builds the synthetic large notebook on the box and runs the
#           harness on it.
# notebook  runs it on a COPY of FILE: `burl-backend snapshot` takes the
#           copy here (safe while burl and agents hold FILE), and the copy
#           goes to the box over ssh into a directory only nixbuilder can
#           read, never into the store, which every user of the box can
#           read. The directory, copy included, is deleted afterwards
#           whatever the run did.
#
# The tree's burl-perf (and burl-perf-synth) are built into the box's
# store first (`--store ssh-ng://nixbuilder@buildbox`), so what runs is
# this checkout, uncommitted edits included. The summary is printed and
# kept in OUTDIR (PERF_OUT, default a new directory under /tmp).
#
# The box is shared: other lanes' checks run on it while this does, and
# the header of every summary records the load average at the start.
set -euo pipefail
mode=${1:-}
shift || true
repo=$(cd "$(dirname "$0")/.." && pwd)
host=${BURL_PERF_HOST:-buildbox}
store="ssh-ng://nixbuilder@$host"
die() { echo "box-perf: $*" >&2; exit 2; }
case "$mode" in synth | notebook) ;; *) die "usage: box-perf.sh synth N | notebook FILE N SMALL_ID LARGE_ID WORD SCROLL_SID [OPEN_SID...]" ;; esac

ssh -o BatchMode=yes -o ConnectTimeout=10 "$host" true 2>/dev/null \
  || die "no build box at $host (is it up? \`just box\`). The harness has no laptop form, because its numbers are only comparable on one machine; to try it here: nix run .#burl-perf -- NOTEBOOK N OUTDIR SMALL_ID LARGE_ID WORD SCROLL_SID [OPEN_SID...]"

out=${PERF_OUT:-$(mktemp -d /tmp/burl-perf.XXXXXX)}
mkdir -p "$out"
local_copy=""
remote=""
cleanup() {
  # The remote harness runs as its own process group (`remote_run`), and
  # ssh does not pass a local Ctrl-C on: so the group is killed by its id
  # first. Stopping a run left its burl-ui and Xvfb running on the box
  # (2026-11-18), holding the deleted copy open.
  if [ -n "$remote" ]; then ssh -o BatchMode=yes "$host" "if [ -s '$remote/pgid' ]; then kill -- -\$(cat '$remote/pgid') 2>/dev/null; sleep 1; fi; rm -rf '$remote'" || echo "box-perf: could not remove $host:$remote" >&2; fi
  if [ -n "$local_copy" ]; then rm -rf "$local_copy"; fi
}
trap cleanup EXIT
# A Ctrl-C or a killed `just` must not leave the notebook copy on the box:
# turn each into an ordinary exit, so the EXIT trap runs.
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

# Run a command on the box as a new process group, its id in $remote/pgid.
# The file is removed when the command returns, so a later cleanup cannot
# kill a group id the box has since given to something else.
remote_run() {
  ssh -o BatchMode=yes "$host" "cd '$remote' && setsid bash -c 'echo \$\$ > pgid; exec \"\$@\"' run $*; rc=\$?; rm -f pgid; exit \$rc"
}
build() {
  nix build --eval-store auto --store "$store" --no-link --print-out-paths "$repo#$1"
}
perf=$(build burl-perf) || die "burl-perf did not build on the box"
remote=$(ssh -o BatchMode=yes "$host" 'd=$(mktemp -d /tmp/burl-perf.XXXXXX) && chmod 700 "$d" && echo "$d"') \
  || die "could not make a directory on $host"

if [ "$mode" = synth ]; then
  n=${1:?N}
  synth=$(build burl-perf-synth) || die "burl-perf-synth did not build on the box"
  ssh -o BatchMode=yes "$host" "cd '$remote' && $synth/bin/burl-perf-synth synth.burl > synth.json && cat synth.json"
  # The ids synth.cr printed, in run.sh's argument order.
  args=$(ssh -o BatchMode=yes "$host" "cat '$remote/synth.json'" | perl -MJSON::PP -e '
    my $j = decode_json(join "", <STDIN>);
    print join " ", @$j{qw(small_id long_id word long table todo small)};')
  remote_run "$perf/bin/burl-perf '$remote/synth.burl' $(printf %q "$n") '$remote/out' $args" >&2
else
  file=${1:?FILE}; n=${2:?N}
  shift 2
  [ -f "$file" ] || die "no notebook at $file"
  local_copy=$(mktemp -d)
  backend=$(nix build --no-link --print-out-paths "$repo#burl-backend")/bin/burl-backend
  BURL_TRACE=0 "$backend" snapshot "$file" "$local_copy/notebook.burl" >/dev/null || die "snapshot failed"
  scp -q -o BatchMode=yes "$local_copy/notebook.burl" "$host:$remote/notebook.burl"
  # Each argument quoted for the remote shell: WORD comes from a notebook.
  rest=$(printf ' %q' "$@")
  remote_run "$perf/bin/burl-perf '$remote/notebook.burl' $(printf %q "$n") '$remote/out'$rest" >&2
fi
# -r: the out dir holds frames/ (the frame logs run.sh keeps, plan 1509),
# and a plain scp of a directory fails the whole copy with "not a regular
# file" after the summary has arrived.
scp -q -r -o BatchMode=yes "$host:$remote/out/*" "$out/"
cat "$out/summary.txt"
echo "box-perf: kept in $out" >&2
