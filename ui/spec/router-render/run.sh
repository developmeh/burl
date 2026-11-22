#!/usr/bin/env bash
# Draws each router-window scenario and compares it with its golden
# (plan 1629, ROUTER-4a; ADR-0058). The router window is its own program
# with its own two variables (ui/src/router.cr), so this is its own small
# harness rather than a mode of spec/render/harness.sh, which is welded to
# burl-ui's environment and manifest.
#
#   run.sh <burl-router> <spec-dir> <out-dir> [record]
#
# <spec-dir> holds scenarios.tsv, fixtures/ and golden/. Without `record`
# it compares and exits 1 on any difference; with it, the drawn frames are
# written to <out-dir>/recorded/ for a person to review and copy into
# golden/. It runs under software GL on its own Xvfb, as the burl-ui
# render check does, so a golden recorded by one run is the one the
# check compares against.
#
# A comparison that cannot fail proves nothing, so the last step is a
# control: the first scenario's drawing against the LAST scenario's golden
# must differ. If it did not, the comparison is blind.
set -euo pipefail
router="${1:?usage: run.sh <burl-router> <spec-dir> <out-dir> [record]}"
spec="${2:?}"
out="${3:?}"
mode="${4:-compare}"
here="$(cd "$(dirname "$0")" && pwd)"
diff_pixels="${DIFF_PIXELS:-$here/../render/diff-pixels.sh}"
FUZZ="${FUZZ:-1%}"
mkdir -p "$out/actual" "$out/recorded"
failed=0
names=()

t="$(mktemp -d)"
trap 'kill "${xvfb_pid:-0}" 2>/dev/null || true; rm -rf "$t"' EXIT
Xvfb -displayfd 3 -screen 0 1280x1024x24 +extension GLX +iglx 3>"$t/display" >"$t/xvfb.log" 2>&1 &
xvfb_pid=$!
for _ in $(seq 1 50); do [ -s "$t/display" ] && break; sleep 0.2; done
[ -s "$t/display" ] || { echo "FAIL: Xvfb never reported a display"; cat "$t/xvfb.log"; exit 1; }
display=":$(cat "$t/display")"
for _ in $(seq 1 50); do xdpyinfo -display "$display" >"$t/xdpyinfo" 2>&1 && break; sleep 0.2; done

while IFS=$'\t' read -r name window; do
  case "$name" in ''|'#'*) continue ;; esac
  names+=("$name")
  png="$out/actual/$name.png"
  rm -f "$png"
  mkdir -p "$t/home-$name"
  if ! env -i HOME="$t/home-$name" DISPLAY="$display" \
       LIBGL_DRIVERS_PATH="${LIBGL_DRIVERS_PATH:-}" LIBGL_ALWAYS_SOFTWARE=1 \
       BURL_ROUTER_FIXTURE="$spec/fixtures/$name.json" BURL_ROUTER_SCREENSHOT="$png" \
       BURL_ROUTER_FRAMES=3 BURL_ROUTER_WINDOW="$window" \
       "$router" >"$out/actual/$name.log" 2>&1; then
    echo "FAIL $name: burl-router exited nonzero"; tail -20 "$out/actual/$name.log" | sed 's/^/    /'
    failed=$((failed + 1)); continue
  fi
  if [ ! -s "$png" ]; then
    echo "FAIL $name: burl-router left no screenshot"; failed=$((failed + 1)); continue
  fi
  cp "$png" "$out/recorded/$name.png"
  if [ "$mode" = record ]; then echo "recorded $name"; continue; fi
  golden="$spec/golden/$name.png"
  if [ ! -f "$golden" ]; then echo "FAIL $name: no golden at $golden"; failed=$((failed + 1)); continue; fi
  want="$(magick identify -format '%wx%h' "$golden")"
  got="$(magick identify -format '%wx%h' "$png")"
  if [ "$want" != "$got" ]; then echo "FAIL $name: golden is $want, drawn $got"; failed=$((failed + 1)); continue; fi
  count="$(bash "$diff_pixels" "$golden" "$png" "$FUZZ")" || { echo "FAIL $name: comparison could not run"; failed=$((failed + 1)); continue; }
  if [ "$count" != 0 ]; then echo "FAIL $name: $count pixel(s) differ from the golden"; failed=$((failed + 1)); else echo "ok $name"; fi
done < "$spec/scenarios.tsv"

if [ "$mode" != record ] && [ "${#names[@]}" -ge 2 ]; then
  first="${names[0]}"; last="${names[$((${#names[@]} - 1))]}"
  if [ -f "$out/actual/$first.png" ] && [ -f "$spec/golden/$last.png" ]; then
    size_a="$(magick identify -format '%wx%h' "$out/actual/$first.png")"
    size_b="$(magick identify -format '%wx%h' "$spec/golden/$last.png")"
    c="$(bash "$diff_pixels" "$spec/golden/$last.png" "$out/actual/$first.png" "$FUZZ" || echo 0)"
    if [ "$size_a" = "$size_b" ] && [ "$c" = 0 ]; then
      echo "FAIL control: $first drawn matches the golden of $last, so the comparison is blind"
      failed=$((failed + 1))
    else
      echo "ok control: $first against the golden of $last differs ($c pixels), as it must"
    fi
  fi
fi

[ "${#names[@]}" -gt 0 ] || { echo "FAIL: no scenario ran"; exit 1; }
[ "$failed" = 0 ] || { echo "router render: $failed failure(s)"; exit 1; }
echo "router render: ${#names[@]} scenario(s) $([ "$mode" = record ] && echo recorded || echo matched)"
