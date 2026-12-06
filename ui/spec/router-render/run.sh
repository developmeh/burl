  # What a person copies into golden/ is already stored the way the
  # golden-compressed check wants it (plan 1716, GOLDZIP-1). Only when
  # recording: the check runs in a sandbox that holds this directory and
  # not ../render, and its `recorded/` copies are never committed.
  if [ "$mode" = record ]; then
    bash "$golden_compress" compress "$out/recorded/$name.png" || { echo "FAIL $name: could not recompress the recorded frame"; failed=$((failed + 1)); continue; }
    echo "recorded $name"; continue
  fi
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
golden_compress="${GOLDEN_COMPRESS:-$here/../render/golden-compress.sh}"
FUZZ="${FUZZ:-1%}"
mkdir -p "$out/actual" "$out/recorded"
failed=0
names=()

# What a person needs from a failed frame, because a failed check keeps no image: its size, alpha
# range and mean colour, and the last of the program's own log (whether it saw a black capture and
# drew again, or never did). A blank or transparent frame differs in every pixel; a renderer
# difference moves edges and text.
frame_facts() { # <label> <png>
  echo "    $1: $(magick identify -format 'size=%wx%h channels=%[channels] alpha(min,max)=%[fx:minima.a],%[fx:maxima.a] mean(rgb)=%[fx:mean.r],%[fx:mean.g],%[fx:mean.b]' "$2" 2>&1)"
}
program_log() { # <label> <log>
  echo "    $1 log:"
  tail -8 "$2" | sed 's/^/      /'
}

# What a person needs when the window is gone (plan 1723, the window-death item): two full checks lost the router window
# and the log said only that it exited nonzero. So this names what happened (died, with the signal or exit status; or no
# frame, when it exited 0 and drew nothing), keeps the last frame's facts when there is one, and quotes the GL driver lines
# and the last 40 lines of the window's own stdout and stderr. It only prints. This harness runs the window to completion and
# has no timeout, so a hung window is the nix build's own timeout, not a verdict here.
window_report() { # <rc> <log> <png>
  local rc="$1" log="$2" png="$3" kind detail gl
  if [ "$rc" -gt 128 ]; then kind=died; detail="killed by signal $((rc - 128)) ($(kill -l $((rc - 128))))"
  elif [ "$rc" -ne 0 ]; then kind=died; detail="exited with status $rc"
  else kind="no frame"; detail="exited 0 but wrote no screenshot"; fi
  echo "    verdict: $kind -- $detail"
  if [ -s "$png" ]; then frame_facts "last frame (kept at $png)" "$png"; else echo "    last frame: none was written"; fi
  gl="$(grep -E 'OpenGL|> (Vendor|Renderer|Version)|[Mm]esa|llvmpipe|libgallium' "$log" 2>/dev/null | head -8)"
  echo "    GL driver lines the window logged:"
  if [ -n "$gl" ]; then echo "$gl" | sed 's/^/      /'; else echo "      (none: it logged no driver line)"; fi
  echo "    window log, last 40 lines (stdout and stderr):"
  tail -40 "$log" 2>/dev/null | sed 's/^/      | /'
}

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
  rc=0
  env -i HOME="$t/home-$name" DISPLAY="$display" \
       LIBGL_DRIVERS_PATH="${LIBGL_DRIVERS_PATH:-}" LIBGL_ALWAYS_SOFTWARE=1 \
       BURL_ROUTER_FIXTURE="$spec/fixtures/$name.json" BURL_ROUTER_SCREENSHOT="$png" \
       BURL_ROUTER_FRAMES=3 BURL_ROUTER_WINDOW="$window" \
       "$router" >"$out/actual/$name.log" 2>&1 || rc=$?
  if [ "$rc" != 0 ]; then
    echo "FAIL $name: burl-router exited nonzero ($rc)"; window_report "$rc" "$out/actual/$name.log" "$png"
    failed=$((failed + 1)); continue
  fi
  if [ ! -s "$png" ]; then
    echo "FAIL $name: burl-router left no screenshot"; window_report 0 "$out/actual/$name.log" "$png"; failed=$((failed + 1)); continue
  fi
  cp "$png" "$out/recorded/$name.png"
  # What a person copies into golden/ is already stored the way the
  # golden-compressed check wants it (plan 1716, GOLDZIP-1). Only when
  # recording: the compare check runs in a sandbox that holds this
  # directory and not ../render, and its recorded/ copies are never
  # committed.
  if [ "$mode" = record ]; then
    bash "$golden_compress" compress "$out/recorded/$name.png" || { echo "FAIL $name: could not recompress the recorded frame"; failed=$((failed + 1)); continue; }
    echo "recorded $name"; continue
  fi
  golden="$spec/golden/$name.png"
  if [ ! -f "$golden" ]; then echo "FAIL $name: no golden at $golden"; failed=$((failed + 1)); continue; fi
  want="$(magick identify -format '%wx%h' "$golden")"
  got="$(magick identify -format '%wx%h' "$png")"
  if [ "$want" != "$got" ]; then echo "FAIL $name: golden is $want, drawn $got"; failed=$((failed + 1)); continue; fi
  count="$(bash "$diff_pixels" "$golden" "$png" "$FUZZ")" || { echo "FAIL $name: comparison could not run"; failed=$((failed + 1)); continue; }
  if [ "$count" != 0 ]; then
    echo "FAIL $name: $count pixel(s) differ from the golden"
    frame_facts "golden" "$golden"
    frame_facts "drawn" "$png"
    program_log "$name" "$out/actual/$name.log"
    failed=$((failed + 1))
  else echo "ok $name"; fi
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


# The control for what a frame must not depend on (plan 1629, the router-3 failure on the AWS box):
# the first scenario again, with the window HIDDEN and one frame, must match its own golden. A
# screenshot read back from the window's own framebuffer is blank or undefined while the window is
# not shown; one taken from an offscreen target is not. So this fails if the capture ever goes back
# to reading the window.
if [ "$mode" != record ] && [ "${#names[@]}" -ge 1 ]; then
  hname="${names[0]}"
  hwindow="$(awk -F'\t' -v n="$hname" '!/^#/ && $1 == n { print $2 }' "$spec/scenarios.tsv")"
  hpng="$out/actual/hidden-$hname.png"; rm -f "$hpng"
  if env -i HOME="$t/home-$hname" DISPLAY="$display" \
       LIBGL_DRIVERS_PATH="${LIBGL_DRIVERS_PATH:-}" LIBGL_ALWAYS_SOFTWARE=1 \
       BURL_ROUTER_FIXTURE="$spec/fixtures/$hname.json" BURL_ROUTER_SCREENSHOT="$hpng" \
       BURL_ROUTER_FRAMES=1 BURL_ROUTER_HIDDEN=1 BURL_ROUTER_WINDOW="$hwindow" \
       "$router" >"$out/actual/hidden-$hname.log" 2>&1 && [ -s "$hpng" ]; then
    hc="$(bash "$diff_pixels" "$spec/golden/$hname.png" "$hpng" "$FUZZ" || echo ERR)"
    if [ "$hc" = 0 ]; then
      echo "ok control: $hname with a hidden window and one frame matches its golden"
    else
      echo "FAIL control: $hname with a hidden window and one frame differs from its golden ($hc pixels): the capture depends on the window"
      frame_facts "golden" "$spec/golden/$hname.png"
      frame_facts "hidden frame" "$hpng"
      program_log "hidden run" "$out/actual/hidden-$hname.log"
      failed=$((failed + 1))
    fi
  else
    echo "FAIL control: $hname with a hidden window left no screenshot"
    program_log "hidden run" "$out/actual/hidden-$hname.log"
    failed=$((failed + 1))
  fi
fi

# A black first capture (plan 1629, router-render-black). Under load the AWS box once read back an
# all-black frame (mean(rgb) 0,0,0 against the golden's 0.93) while the other scenarios and the hidden
# control passed. `burl-router` now draws and reads again when a captured frame is uniformly black, up
# to a small bound, and says so on its log. BURL_ROUTER_TEST_BLACK=N makes the first N capture attempts
# genuinely draw black (a cleared background, read back through the same path), so both halves are tested
# against the real capture, not a stub:
#   - one black capture: the picture must match its golden, and the log must say it re-captured once;
#   - black every time ("always"): the picture must still be black, so the comparison fails as it did,
#     and the log must carry the diagnosis -- a re-capture that hid a really-black drawing would be wrong.
if [ "$mode" != record ] && [ "${#names[@]}" -ge 1 ]; then
  bname="${names[0]}"
  bwindow="$(awk -F'\t' -v n="$bname" '!/^#/ && $1 == n { print $2 }' "$spec/scenarios.tsv")"
  run_black() { # <label> <TEST_BLACK value>: sets bpng and blog, returns the router's status
    bpng="$out/actual/$1-$bname.png"; blog="$out/actual/$1-$bname.log"; rm -f "$bpng"
    env -i HOME="$t/home-$bname" DISPLAY="$display" \
      LIBGL_DRIVERS_PATH="${LIBGL_DRIVERS_PATH:-}" LIBGL_ALWAYS_SOFTWARE=1 \
      BURL_ROUTER_FIXTURE="$spec/fixtures/$bname.json" BURL_ROUTER_SCREENSHOT="$bpng" \
      BURL_ROUTER_FRAMES=3 BURL_ROUTER_WINDOW="$bwindow" BURL_ROUTER_TEST_BLACK="$2" \
      "$router" >"$blog" 2>&1
  }
  if run_black black-once 1 && [ -s "$bpng" ]; then
    bc="$(bash "$diff_pixels" "$spec/golden/$bname.png" "$bpng" "$FUZZ" || echo ERR)"
    if [ "$bc" = 0 ] && grep -q "black capture 1 of" "$blog" && ! grep -q "black capture 2 of" "$blog"; then
      echo "ok control: $bname with one black capture is drawn again and matches its golden"
    else
      echo "FAIL black: $bname with one black capture differs from its golden ($bc pixels) or the log does not say it re-captured once"
      sed 's/^/    /' "$blog" | tail -5
      failed=$((failed + 1))
    fi
  else
    echo "FAIL black: $bname with one black capture left no screenshot"; failed=$((failed + 1))
  fi
  if run_black black-always always && [ -s "$bpng" ]; then
    bc="$(bash "$diff_pixels" "$spec/golden/$bname.png" "$bpng" "$FUZZ" || echo ERR)"
    bmean="$(magick identify -format '%[fx:maxima.r],%[fx:maxima.g],%[fx:maxima.b]' "$bpng")"
    if [ "$bc" != 0 ] && [ "$bmean" = 0,0,0 ] && grep -q "still black after" "$blog"; then
      echo "ok control: $bname drawn black every time still differs from its golden, with the diagnosis on its log"
    else
      echo "FAIL black: $bname drawn black every time must stay black and say so (differs $bc pixels, mean $bmean)"
      sed 's/^/    /' "$blog" | tail -5
      failed=$((failed + 1))
    fi
  else
    echo "FAIL black: $bname drawn black every time left no screenshot"; failed=$((failed + 1))
  fi
  # The cause found for the black frames (router-render-black-3): in about one window in a hundred GL
  # could not create a texture at start ("WARNING: TEXTURE: Failed to load texture" on the log, one to
  # three times), the fonts had no texture, and every frame after it was black, however often it was
  # drawn again. The window now checks its textures at start and opens again when one is missing.
  # BURL_ROUTER_TEST_TEXTURE=N treats the first N starts as having lost a texture, so this tests the
  # retry, not GL's failure: a start that recovers draws the scenario and matches its golden, and says
  # it reopened N times; one that never does exits non-zero with the reason, not a black picture.
  run_tex() { # <label> <N>: sets tpng and tlog, returns the router's status
    tpng="$out/actual/$1-$bname.png"; tlog="$out/actual/$1-$bname.log"; rm -f "$tpng"
    env -i HOME="$t/home-$bname" DISPLAY="$display" \
      LIBGL_DRIVERS_PATH="${LIBGL_DRIVERS_PATH:-}" LIBGL_ALWAYS_SOFTWARE=1 \
      BURL_ROUTER_FIXTURE="$spec/fixtures/$bname.json" BURL_ROUTER_SCREENSHOT="$tpng" \
      BURL_ROUTER_FRAMES=3 BURL_ROUTER_WINDOW="$bwindow" BURL_ROUTER_TEST_TEXTURE="$2" \
      "$router" >"$tlog" 2>&1
  }
  if run_tex tex-twice 2 && [ -s "$tpng" ]; then
    tc="$(bash "$diff_pixels" "$spec/golden/$bname.png" "$tpng" "$FUZZ" || echo ERR)"
    # At least twice, not exactly: a real loss under load adds a reopening after the knob's two
    # (plan 283, TEXTUREFLAKE; see texture-trail.sh).
    if [ "$tc" = 0 ] && bash "$spec/texture-trail.sh" "$tlog" >/dev/null; then
      echo "ok control: $bname started after two lost textures is reopened at least twice and matches its golden"
    else
      echo "FAIL texture: $bname with two lost textures differs from its golden ($tc pixels) or the log does not say it reopened for starts 1 and 2"
      { bash "$spec/texture-trail.sh" "$tlog" | sed 's/^/    /'; } || true
      { grep -F "Failed to load texture" "$tlog" | sed 's/^/    /'; } || true
      sed 's/^/    /' "$tlog" | grep -v '^    INFO' | tail -5
      failed=$((failed + 1))
    fi
  else
    echo "FAIL texture: $bname with two lost textures left no screenshot"; failed=$((failed + 1))
  fi
  if run_tex tex-always 99; then
    echo "FAIL texture: $bname with a texture lost on every start exited zero; it must refuse, not draw black"
    failed=$((failed + 1))
  elif grep -q "could not create a texture" "$tlog"; then
    echo "ok control: $bname with a texture lost on every start exits non-zero and says why"
  else
    echo "FAIL texture: $bname with a texture lost on every start exited non-zero without saying why"
    sed 's/^/    /' "$tlog" | grep -v '^    INFO' | tail -5
    failed=$((failed + 1))
  fi
fi

[ "${#names[@]}" -gt 0 ] || { echo "FAIL: no scenario ran"; exit 1; }
[ "$failed" = 0 ] || { echo "router render: $failed failure(s)"; exit 1; }
echo "router render: ${#names[@]} scenario(s) $([ "$mode" = record ] && echo recorded || echo matched)"
