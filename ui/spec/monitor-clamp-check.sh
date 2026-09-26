#!/usr/bin/env bash
# #331's monitor clamp, end to end (#463).
#
#   monitor-clamp-check.sh <burl-ui> <out-dir>
#
# The render suite cannot reach the clamp: `harness.sh` sets
# `BURL_UI_WINDOW` on every scenario, and `ui.cr` skips the clamp when it
# is present. `window_clamp_spec.cr` pins the arithmetic without a
# display. This is the other half: that `ui.cr` calls it, that raylib
# names the monitor, and that the X server honours the resize.
#
# Each case is one burl-ui run on its own Xvfb, whose screen IS the
# monitor (raylib's `GetMonitorWidth/Height` report it; measured in the
# sandbox). There is no settings file, so the window is the first-run
# default, 1440x900 (#461), and no `BURL_UI_WINDOW`. The size is read
# back twice: from the manifest's `window` (which is
# `Raylib.get_screen_width`, the size obtained, not the size asked for)
# and from the screenshot's own dimensions.
#
# The resize is an asynchronous X round trip. It was measured before
# this became a gate: 12 of 12 sandbox runs and 10 of 10 local runs of
# the per-axis case, and every screenshot agreed with its manifest.
set -uo pipefail

burl_ui="${1:?usage: monitor-clamp-check.sh <burl-ui> <out-dir>}"
out="${2:?}"
mkdir -p "$out"
failed=0

# name  screen  BURL_UI_WINDOW  expected
cases=(
  # both axes clamped
  "both-axes 1024x768 - 1024x768"
  # the row that tells a per-axis clamp from all-or-nothing: the width
  # clamps and the height stays at 900, not raised to the monitor's 1024
  "per-axis 1280x1024 - 1280x900"
  # a window that fits is left alone
  "fits 1600x1200 - 1440x900"
  # floor and ceiling meet: the minimum window is exactly the monitor
  "floor 500x300 - 500x300"
  # absence control: with BURL_UI_WINDOW set the clamp is skipped, which
  # is what keeps every render scenario deterministic
  "override 1024x768 1440x900 1440x900"
)

for c in "${cases[@]}"; do
  read -r name screen window want <<<"$c"
  t="$(mktemp -d)"
  mkdir -p "$t/home"
  Xvfb -displayfd 3 -screen 0 "${screen}x24" +extension GLX +iglx \
    3>"$t/display" >"$t/xvfb.log" 2>&1 &
  xvfb_pid=$!
  for _ in $(seq 1 50); do
    [ -s "$t/display" ] && break
    sleep 0.2
  done
  if [ ! -s "$t/display" ]; then
    echo "FAIL $name: Xvfb never reported a display"
    cat "$t/xvfb.log"
    failed=1
    kill "$xvfb_pid" 2>/dev/null || true
    rm -rf "$t"
    continue
  fi
  override=()
  [ "$window" != "-" ] && override=(BURL_UI_WINDOW="$window")
  env DISPLAY=":$(cat "$t/display")" HOME="$t/home" \
    BURL_UI_SETTINGS="$t/settings.json" BURL_UI_NO_LAUNCH=1 \
    BURL_DEVICE_ID=burl-demo-fixture BURL_UI_FRAME_TIME=0.0166667 \
    BURL_UI_SCREENSHOT_FRAMES=4 \
    BURL_UI_SCREENSHOT="$out/$name.png" BURL_UI_MANIFEST="$out/$name.json" \
    ${override[@]+"${override[@]}"} \
    "$burl_ui" "$t/scenario.burl" >"$out/$name.log" 2>&1
  status=$?
  kill "$xvfb_pid" 2>/dev/null || true
  rm -rf "$t"

  # A missing manifest or screenshot is a failure, never a skip.
  if [ "$status" -ne 0 ] || [ ! -s "$out/$name.json" ] || [ ! -s "$out/$name.png" ]; then
    echo "FAIL $name: burl-ui exited $status, or left no manifest/screenshot"
    tail -20 "$out/$name.log" | sed 's/^/    /'
    failed=1
    continue
  fi
  got="$(jq -r '"\(.window.w)x\(.window.h)"' "$out/$name.json")"
  png="$(magick identify -format '%wx%h' "$out/$name.png")"
  monitor="$(grep -o 'Display size: *[0-9]* x [0-9]*' "$out/$name.log" | head -n 1)"
  if [ "$got" = "$want" ] && [ "$png" = "$want" ]; then
    echo "ok   $name: screen $screen, BURL_UI_WINDOW $window -> $got (screenshot $png; raylib $monitor)"
  else
    echo "FAIL $name: screen $screen, BURL_UI_WINDOW $window -> manifest $got, screenshot $png, expected $want (raylib $monitor)"
    failed=1
  fi
done

[ "$failed" -eq 0 ] && echo "monitor clamp: ${#cases[@]} case(s) passed"
exit "$failed"
