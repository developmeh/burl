# perf/hold.sh -- sourced by perf/ui.sh: hold a key down until the pane it
# is aimed at changes (plan 1509, the held-key item).
#
#   hold_until_changed DOWN UP BEFORE GEOM LABEL [MEASURE RUN]
#
# Sends `x DOWN` (an xdotool action, `keydown Return`), then shoots the
# window every ~50 ms plus the shot's own time and compares it with BEFORE
# inside GEOM, until a pixel differs. Then it sends `x UP` and returns,
# printing `LABEL: held N ms (P polls)` on stderr. When nothing differs in
# PERF_HOLD_CEILING_MS (default 5000) it sends `x UP` and dies with the
# same "did not change" refusal `changed` gives: a key the app ignores
# still fails, it only fails later. There is no second press, so a missed
# input is never retried into a pass.
#
# Why: raylib reads key state once a frame, so a press shorter than a
# frame is never seen. A fixed 250 ms hold missed under load on the AWS
# box (ratio lane 0fe86db2: "the targeted pane of the window did not
# change -- the input missed"), where a frame of the 3,000-line note ran
# longer. Holding until the app has visibly acted fits any frame time.
#
# The key is released on every way out, a failed shot or compare
# included: a key left down in this Xvfb makes the next app redraw every
# frame as if input were arriving (burl-repaint's trap 2, plan 281).
# ui.sh runs Xvfb with autorepeat off (-r), so a long hold is one press,
# not a press and a stream of repeats into the editor.
#
# Needs from the caller: x (xdotool on the display), shot FILE, differ A B
# GEOM (a count, or "ERR: <why>"), now_ms, die, and $work.
#
# With MEASURE and RUN it also prints `MEASURE<TAB>RUN<TAB><ms held>` on
# stdout, a sample for the summary, when the pane changed: type.hold and
# leave.hold, so the margin under the ceiling can be read off real checks,
# where stderr is not kept (burl-support2, plan 1509).
hold_until_changed() {
  local down=$1 up=$2 before=$3 geom=$4 label=$5 measure=${6:-} run=${7:-}
  local ceiling=${PERF_HOLD_CEILING_MS:-5000} start d polls=0 elapsed
  start=$(now_ms)
  x $down
  while :; do
    sleep 0.05
    polls=$((polls + 1))
    # shot dies on failure; in a subshell that ends only the subshell, so
    # the key can be released before the refusal.
    (shot "$work/hold.png") || { x $up; die "$label: the shot while holding failed"; }
    d=$(differ "$before" "$work/hold.png" "$geom")
    [[ "$d" =~ ^[0-9]+$ ]] || { x $up; die "$label: the pixel compare failed: $d"; }
    elapsed=$(($(now_ms) - start))
    if [ "$d" -gt 0 ]; then
      x $up
      echo "$label: held ${elapsed} ms ($polls polls)" >&2
      [ -z "$measure" ] || printf '%s\t%s\t%s\n' "$measure" "$run" "$elapsed"
      return 0
    fi
    if [ "$elapsed" -ge "$ceiling" ]; then
      x $up
      die "$label: the targeted pane of the window did not change in ${elapsed} ms of holding (ceiling ${ceiling} ms, $polls polls) -- the input missed, refusing to report an idle window as smooth"
    fi
  done
}
