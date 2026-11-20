#!/usr/bin/env bash
# perf/worst-frames.sh -- each frames run's slowest frames, and every
# stall a stall budget counted, from the frame logs perf/ui.sh keeps
# (plan 1509, the open finding on 16-cpu stalls).
#
#   worst-frames.sh N FRAMES.tsv...
#
# For each frames-<run>.tsv, its N longest frame intervals, longest
# first, then every frame over 33.4 ms inside the windows a stall budget
# judges (frames.idle, frames.scroll), up to 20:
#
#   <log>  frame <n>  at <ms>  <interval> ms  draw <ms>  composite <ms>  note <id>  in <window>  <phases>
#   <log>  stall in <window>  frame <n>  at <ms>  <interval> ms  draw <ms>  composite <ms>  <phases>
#   <log>  stalls: frames.idle <count>, frames.scroll <count>
#
# <phases> is `update <ms> (db <refresh>/<write>)  yield <ms>  jobs <ms>
# other <ms>` from the phase columns FrameRing appends since plan 1509;
# with the write's parts, the db reads `<refresh>/<write>: flush <ms>
# save <ms> compact <ms>`. `phases -` for an older log.
#
# The db write is the autosave path's write only: a write made anywhere
# else (following a link with the editor dirty saves the body first) is
# in no phase, so `write 0` does not mean nothing was written. other is
# the interval less update, yield, jobs and composite: untimed work done
# in the loop outside every phase (the link hand-off and its save, the
# frame ring's own close, the loop's hooks), not idle time between
# phases (burl-support2).
#
# `at` is ms since the log's first frame. The window is read from
# windows-<run>.tsv beside the log (ui.sh's keep_window: measure, from,
# end; a frame is in a window when its start is in [from, end], as
# window_frames counts it); `-` when no window holds the frame. A run's
# global top N is mostly its designed slow frames (the opens, leaving the
# editor), so a 40 ms scroll stall never shows there; the stall lines are
# what a red stall budget is read from (burl-support2). Draw and
# composite tell a slow draw from a frame that waited.
#
# The frame log's columns are FrameLog's (ui/src/burl_ui/frame_log.cr):
# frame, wall ms, interval, thread, drawn, forced, draw, composite,
# decoration, data_version, handed-off note, update, refresh, write,
# yield, jobs. A log with fewer columns prints `-` for what it lacks.
#
# The cut is an awk that reads all of sort's output, not `head`: head
# exits after N lines, sort then writes into a closed pipe, and under
# pipefail a real 2,500-frame log failed the gate (the first box run).
set -uo pipefail
[ "$#" -ge 2 ] || { echo "usage: worst-frames.sh N FRAMES.tsv..." >&2; exit 2; }
n=$1; shift
[[ "$n" =~ ^[1-9][0-9]*$ ]] || { echo "worst-frames: N must be a positive count, not \"$n\"" >&2; exit 2; }
tab=$(printf '\t')
for f in "$@"; do
  name=$(basename "$f")
  [ -s "$f" ] || { echo "$name  (empty or missing)"; continue; }
  w="$(dirname "$f")/windows-${name#frames-}"
  [ -s "$w" ] || { : >"${TMPDIR:-/tmp}/worst-frames-nowin.$$"; w="${TMPDIR:-/tmp}/worst-frames-nowin.$$"; echo "$name  (no windows file: frames are not labelled, stalls not listed)"; }
  # One line per frame: interval, frame, at, draw, composite, note, window.
  awk -F'\t' -v OFS='\t' '
    # By name, not FNR == NR: an empty windows file leaves that true for
    # the whole frame log.
    FILENAME == ARGV[1] { wm[++nw] = $1; wa[nw] = $2; wb[nw] = $3; next }
    FNR == 1 { t0 = $2 }
    {
      win = "-"
      for (i = 1; i <= nw; i++) if ($2 >= wa[i] && $2 <= wb[i]) { win = wm[i]; break }
      # Phase times (plan 1509), when the log has them: other is the
      # interval less update, yield, jobs and composite, clamped at 0.
      if (NF >= 16) {
        other = $3 - $12 - $15 - $16 - $8; if (other < 0) other = 0
        db = (NF >= 19) ? sprintf("%s/%s: flush %s save %s compact %s", $13, $14, $17, $18, $19) : sprintf("%s/%s", $13, $14)
        ph = sprintf("update %s (db %s)  yield %s  jobs %s  other %.1f", $12, db, $15, $16, other)
      } else ph = "phases -"
      print $3 + 0, $1, $2 - t0, ($7 == "" ? "-" : $7), ($8 == "" ? "-" : $8), ($11 == "" ? "-" : $11), win, ph
    }' "$w" "$f" >"${TMPDIR:-/tmp}/worst-frames.$$"
  sort -t"$tab" -k1,1gr -k2,2n "${TMPDIR:-/tmp}/worst-frames.$$" | awk -v n="$n" 'NR <= n' \
    | awk -F'\t' -v name="$name" '{ printf "%s  frame %s  at %d  %.1f ms  draw %s  composite %s  note %s  in %s  %s\n", name, $2, $3, $1, $4, $5, $6, $7, $8 }'
  sort -t"$tab" -k2,2n "${TMPDIR:-/tmp}/worst-frames.$$" | awk -F'\t' -v name="$name" '
    $1 > 33.4 && ($7 == "frames.idle" || $7 == "frames.scroll") {
      if ($7 == "frames.idle") ci++; else cs++
      if (++c <= 20) printf "%s  stall in %s  frame %s  at %d  %.1f ms  draw %s  composite %s  %s\n", name, $7, $2, $3, $1, $4, $5, $8
    }
    END {
      if (c > 20) printf "%s  ... and %d more stalls\n", name, c - 20
      # Per window, to set beside the frames.idle.stalls and
      # frames.scroll.stalls samples of that run: a mismatch means the windows file
      # and window_frames disagree (burl-support2).
      printf "%s  stalls: frames.idle %d, frames.scroll %d\n", name, ci + 0, cs + 0
    }'
  rm -f "${TMPDIR:-/tmp}/worst-frames.$$" "${TMPDIR:-/tmp}/worst-frames-nowin.$$"
done
