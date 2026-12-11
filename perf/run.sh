#!/usr/bin/env bash
# perf/run.sh -- plan 1509 slice 0: the whole harness on one notebook.
#
#   run.sh NOTEBOOK N OUTDIR SMALL_ID LARGE_ID WORD SCROLL_SID [OPEN_SID...]
#
# NOTEBOOK is copied before anything opens it, and the copy is what every
# measure works on; the file named is only read. SMALL_ID and LARGE_ID are
# note ids (a short note and a long one, for burl_note_read and grep),
# WORD a word the long note contains, SCROLL_SID the stable id of the note
# the frames scenarios scroll and type in, and OPEN_SIDs notes opened by
# link one after another.
#
# Writes to OUTDIR:
#   samples.tsv  every sample, `<measure>\t<run>\t<value>`
#   summary.txt  one line per measure (perf/summarize.sh), under a header
#                naming the machine, the notebook, N and the binaries
#   frames/      frames-<run>.tsv, each frames run's frame log (FrameLog)
#
# Each part runs N times (frames: N app launches). Needs BURL_UI and
# BURL_MCP, BURL_PERF_COMPLEXITY (perf/complexity.cr, built), and on PATH
# what perf/ui.sh lists. The complexity part needs no notebook: it times
# two parsers on generated bodies (markdown on three shapes) at 100 and
# 800 KB and reports the growth exponent (about 1 linear, 2 quadratic).
#
# PERF_PARTS names the parts to run, from "mcp startup pickup frames
# complexity" (the default, all five); the others are skipped and say so.
# With SMALL_ID and LARGE_ID both 0 the mcp part times only the server's
# start, cold and warm, so a cold-start run needs no note ids:
#
#   PERF_PARTS="mcp startup" run.sh COPY 10 OUT 0 0 x x
set -euo pipefail

usage="usage: run.sh NOTEBOOK N OUTDIR SMALL_ID LARGE_ID WORD SCROLL_SID [OPEN_SID...]"
[ "$#" -ge 7 ] || { echo "$usage" >&2; exit 2; }
notebook=$1 n=$2 out=$3 small=$4 large=$5 word=$6 scroll=$7
shift 7
here="$(cd "$(dirname "$0")" && pwd)"
[ -f "$notebook" ] || { echo "no notebook at $notebook" >&2; exit 2; }
# A notebook with a non-empty WAL beside it is in use, and a cp of the main
# file alone misses what the WAL holds or tears during a checkpoint. Take a
# copy with `burl-backend snapshot` instead (box-perf.sh does).
if [ -s "$notebook-wal" ]; then
  echo "$notebook has a non-empty WAL: it is in use. Snapshot it first: burl-backend snapshot $notebook COPY" >&2
  exit 2
fi
parts=${PERF_PARTS:-mcp startup pickup frames complexity}
for p in $parts; do
  case $p in mcp | startup | pickup | frames | complexity) ;; *) echo "PERF_PARTS: no part \"$p\" (mcp, startup, pickup, frames, complexity)" >&2; exit 2 ;; esac
done
mkdir -p "$out"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
copy="$work/perf.burl"
cp "$notebook" "$copy"

# The MCP half is isolated the way perf/ui.sh isolates the app.
mkdir -p "$work/home" "$work/run"
chmod 700 "$work/run"

{
  echo "# burl perf, $(date -u +%FT%TZ)"
  echo "# machine: $(uname -n), $(nproc) cpus, $(awk -F': ' '/model name/ { print $2; exit }' /proc/cpuinfo), $(awk '/MemTotal/ { printf "%.1f GiB", $2 / 1048576 }' /proc/meminfo), load $(cut -d' ' -f1-3 /proc/loadavg)"
  echo "# notebook: $(basename "$notebook"), $(stat -c %s "$notebook") bytes; n=$n"
  echo "# burl-ui: $BURL_UI"
  echo "# burl-mcp: $BURL_MCP"
  echo "# burl-perf-complexity: ${BURL_PERF_COMPLEXITY:-unset}"
  echo "# parts: $parts"
} >"$out/header.txt"

: >"$out/samples.tsv"
part() {
  local name=$1; shift
  case " $parts " in
    *" $name "*) ;;
    *) echo "perf: $name skipped (PERF_PARTS)" >&2; return 0 ;;
  esac
  echo "perf: $name" >&2
  local t0=$SECONDS
  "$@" >>"$out/samples.tsv" 2>"$work/$name.err" || {
    # The part's own FAIL line first: ui.sh prints its window report after
    # it, so the tail alone ends on the report and never says what failed.
    echo "perf: $name FAILED:" >&2; grep '^FAIL' "$work/$name.err" >&2; tail -5 "$work/$name.err" >&2; exit 1
  }
  echo "perf: $name done in $((SECONDS - t0)) s" >&2
}

part mcp env -i PATH="$PATH" HOME="$work/home" XDG_RUNTIME_DIR="$work/run" BURL_TRACE=0 \
  perl "$here/mcp-latency.pl" "$BURL_MCP" "$copy" "$small" "$large" "$word" "$n"
part startup bash "$here/ui.sh" startup "$copy" "$n"
part pickup bash "$here/ui.sh" pickup "$copy" "$((n * 2))"
# Each frames run keeps its frame log in $out/frames (ui.sh, PERF_FRAMES_OUT),
# so a red stall budget leaves the frames it counted (plan 1509).
part frames env PERF_FRAMES_OUT="$out/frames" bash "$here/ui.sh" frames "$copy" "$n" "$scroll" "$@"
part complexity "${BURL_PERF_COMPLEXITY:-burl-perf-complexity}" "$n"

{ cat "$out/header.txt"; bash "$here/summarize.sh" "$out/samples.tsv"; } >"$out/summary.txt"
cat "$out/summary.txt"
