#!/usr/bin/env bash
# The render harness's refusals, each made to fire for its own reason
# (plan 283 slice 3, #423).
#
#   bash harness-selftest.sh <harness.sh> <diff-pixels.sh> <tempdir-check.sh> <parallel.sh>
#
# Every refusal in harness.sh was verified once, by hand, when it was
# written (ADR-0013's "verified to fail"), and nothing repeated it. A
# refusal that stops firing turns the render check into a check that
# passes things, and nobody finds out from a green run. So this drives
# the real harness.sh against a stub burl-ui and stub instruments, one
# scenario per case, and asserts the line each case must print -- the
# FAIL text, not just the exit code, because a harness that failed every
# case for one shared reason would satisfy an exit-code check perfectly.
#
# There is a green case, so the selftest cannot pass by everything being
# refused. The stale-output case runs the harness twice into one output
# directory, which is the shape #422 was. Every refusing case also starts
# from an earlier run's PNG, manifest and log, and fails if the refusal
# leaves any of them for the region sweep to read. The planted log can
# only survive a refusal made before burl-ui launches, because the launch
# rewrites the log: `norules`, the seed, script and fixture refusals,
# `untitledseed` and `x.diff` are the cases that see a log left behind.
#
# parallel.sh gets three cases near the end: a green run on four workers
# whose region sweep runs once over every manifest, a failure in the last
# worker's share, and a worker killed mid-run. The renderer gate's cases
# come last: which renderers a golden.renderer lists, read and written.
#
# What this does NOT cover, said here so nobody reads it as covered:
# the wrapper refusals in ui/flake-module.nix (`update-render-golden`
# with `burl_ui=` set, and on darwin), the region
# sweep's own logic, and the Xvfbs parallel.sh is handed, all of which
# live outside these scripts or need a real render.
#
# No display, no GL and no Crystal: magick only, to make the stub's
# frames and for the harness's own colour count and PPM conversion.
set -uo pipefail

harness="$1"
diff_pixels="$2"
tempdir_check="$3"
parallel="$4"
for f in "$harness" "$diff_pixels" "$tempdir_check" "$parallel"; do
  [ -f "$f" ] || { echo "harness-selftest: no such file: $f" >&2; exit 2; }
done
command -v magick >/dev/null || { echo "harness-selftest: magick is not on PATH" >&2; exit 2; }

work="$(mktemp -d)"
trap 'chmod -R u+w "$work" 2>/dev/null; rm -rf "$work"' EXIT
fix="$work/fixtures"
mkdir -p "$fix" "$work/expect" "$work/golden" "$work/seed" "$work/external"

# A recording stores each golden through golden-compress.sh (plan 1716,
# GOLDZIP-1). Here that script is a stub that logs what it was asked to
# store, so the cases can see the harness call it, and need no oxipng.
printf 'echo "$*" >> "%s/compress.calls"\n' "$work" >"$work/golden-compress-stub.sh"
export GOLDEN_COMPRESS="$work/golden-compress-stub.sh"

# Two frames: one with two colours (drawn) and one with one (blank).
magick -size 40x20 xc:white -fill black -draw 'rectangle 5,5 15,15' "$fix/drawn.png"
magick -size 40x20 xc:white "$fix/blank.png"
# The drawn frame with its rectangle moved: a golden the stub never draws,
# so a scenario against it fails on pixels alone (#464(b), burl-fb's
# ruling on 7d0feeda).
magick -size 40x20 xc:white -fill black -draw 'rectangle 22,5 32,15' "$fix/moved.png"
# The drawn frame, wider than the 40x20 every scenario here asks for.
magick -size 60x20 xc:white -fill black -draw 'rectangle 5,5 15,15' "$fix/wide.png"

# Plan 418 slice 1b: committed fixtures for `%FIXTURE:...%`. A flat file,
# and a folder whose SVG names a picture in a subfolder and one outside
# its own folder. The stub checks the copy as burl-ui would find it.
fixdir="$work/fixdir"
mkdir -p "$fixdir/pics/frame/sub" "$fixdir/pics/outside"
echo "<svg/>" >"$fixdir/flat.svg"
# Names a pattern would misread: a `[` (looped for ever, unquoted) and a
# `*` beside a name it would also match.
echo "<svg/>" >"$fixdir/br[a]ck.svg"
echo "<svg/>" >"$fixdir/st*r.svg"
echo "<svg/>" >"$fixdir/star.svg"
echo "<svg/>" >"$fixdir/pics/frame/x.svg"
echo "<svg/>" >"$fixdir/pics/frame/y*.svg"
echo "<svg/>" >"$fixdir/pics/frame/yz.svg"
cp "$fix/drawn.png" "$fixdir/pics/frame/sub/a.png"
cp "$fix/drawn.png" "$fixdir/pics/outside/b.png"
# Read-only, as the store hands it over: the copy must still clean up.
chmod -R a-w "$fixdir"

# The stub burl-ui. harness.sh runs it under `env -i` with an allowlist,
# so it cannot be told anything through its own environment: it reads
# which scenario it is from `BURL_STABLE_ID_SEED` (which the harness sets
# to the scenario's name) and finds the fixtures through a path baked in
# here.
# The stubs name this bash by path: a nix build has no /usr/bin/env.
cat >"$work/burl-ui" <<STUB
#!$BASH
fix="$fix"
STUB
cat >>"$work/burl-ui" <<'STUB'
name="$BURL_STABLE_ID_SEED"
draw() {
  cp "$fix/$1.png" "$BURL_UI_SCREENSHOT"
  # The manifest is indented, as `AppManifest` writes it, and carries the
  # window the frame was drawn at: the stub's 40x20 unless told otherwise.
  case "${2:-}" in
    nomanifest) ;;
    # A manifest that says nothing about the window (burl-support L1).
    nowindow) printf '{\n  "rows": []\n}\n' >"$BURL_UI_MANIFEST" ;;
    *) printf '{\n  "window": {\n    "w": %s,\n    "h": 20\n  }\n}\n' "${2:-40}" >"$BURL_UI_MANIFEST" ;;
  esac
}
case "$name" in
  ok|dropped|bigseed-under|mbseed-under|misaimed|rulesred|pixelmoved|pixelplain|goldensize) draw drawn ;;
  # parallel.sh's cases: ordinary scenarios, and one that kills the
  # worker running it. The launch is `( cd && exec env -i ... )`, so this
  # process's parent is that worker's harness.sh.
  p[0-9]) draw drawn ;;
  # The renderer gate's cases: a client that names its GL, as burl-ui's
  # raylib banner does, so a fingerprint can be read and recorded.
  gate*)
    echo "INFO: > Version: stub GL 1.0"
    echo "INFO: > Renderer: stub rasteriser"
    draw drawn ;;
  pdie) kill -KILL "$PPID"; exit 9 ;;
  # Drawn at a size the scenario did not ask for (plan 281, SIZEGUARD):
  # in both readings, as a clamped window is, then in the manifest alone
  # and in the frame alone, so each reading is shown to be one the size
  # guard acts on.
  wrongsize) draw wide 60 ;;
  wrongmanifest) draw drawn 60 ;;
  wrongshot) draw wide 40 ;;
  nowindow) draw drawn nowindow ;;
  noshot) ;;
  nonzero) echo "stub: exiting 3"; exit 3 ;;
  # GL could not make a font texture (ui.cr exits 75): once, then it draws; and always.
  # `texturewrote` also leaves a file in its directory before it stops, and a later
  # start that finds it exits 4, so the harness is shown to hand each start the
  # scenario's own starting state.
  texturelost) [ -e "$fix/texture.once" ] || { : >"$fix/texture.once"; echo "burl: GL could not create a font texture"; exit 75; }; draw drawn ;;
  texturewrote) [ ! -e leftover ] || { echo "stub: found the last start's leftover"; exit 4; }; [ -e .config/burl/serve_host_key ] || { echo "stub: the starting state is gone"; exit 5; }; : >leftover; [ -e "$fix/texture.wrote" ] || { : >"$fix/texture.wrote"; exit 75; }; draw drawn ;;
  textureall) exit 75 ;;
  blank) draw blank ;;
  nomanifest) draw drawn nomanifest ;;
  stale) [ -e "$fix/stale.second" ] || draw drawn ;;
  # `%FIXTURE:pics/frame/x.svg%`: the whole folder arrived, writable.
  fixdir)
    p="$BURL_UI_SCRIPT"
    for f in "$p" "$(dirname "$p")/sub/a.png" "$(dirname "$p")/../outside/b.png"; do
      [ -f "$f" ] || { echo "stub: fixture file missing: $f"; exit 6; }
    done
    [ -w "$(dirname "$p")" ] || { echo "stub: fixture copy is read-only"; exit 6; }
    draw drawn ;;
  # A flat token is the file alone, as before.
  fixflat)
    [ -f "$BURL_UI_SCRIPT" ] && [ "$(basename "$BURL_UI_SCRIPT")" = flat.svg ] || { echo "stub: flat fixture missing"; exit 6; }
    draw drawn ;;
  # A `[` in the name: replaced, so the path is the file's.
  fixbracket)
    [ "$(basename "$BURL_UI_SCRIPT")" = "br[a]ck.svg" ] && [ -f "$BURL_UI_SCRIPT" ] || { echo "stub: bracket fixture wrong: $BURL_UI_SCRIPT"; exit 6; }
    draw drawn ;;
  # A `*` in one name must not take the other token: two files, two paths.
  fixstar)
    IFS=, read -r one two <<<"$BURL_UI_SCRIPT"
    [ "$(basename "$one")" = "st*r.svg" ] && [ "$(basename "$two")" = star.svg ] && [ -f "$two" ] ||
      { echo "stub: star fixture wrong: $BURL_UI_SCRIPT"; exit 6; }
    draw drawn ;;
  # The same in the folder form.
  fixdirstar)
    IFS=, read -r one two <<<"$BURL_UI_SCRIPT"
    [ "$(basename "$one")" = "y*.svg" ] && [ "$(basename "$two")" = yz.svg ] && [ -f "$two" ] ||
      { echo "stub: folder star fixture wrong: $BURL_UI_SCRIPT"; exit 6; }
    draw drawn ;;
  fixnodir|fixnofile|fixdots|fixslash) echo "stub: ran on a fixture the harness should have refused"; exit 7 ;;
  untitledseed) echo "stub: ran an untitled launch the harness should have refused"; exit 7 ;;
  untitledqueue) echo "stub: ran an untitled launch the harness should have refused"; exit 7 ;;
  # Plan 2623 slice 4: `external/<name>.queue` arrives whole, as the seed
  # burl-ui writes through `Burl::WriteQueue` before it attaches its queue.
  queueseed)
    [ "${BURL_UI_SEED_QUEUE:-}" = "rename:Alpha:Beta" ] || { echo "stub: queue seed wrong: ${BURL_UI_SEED_QUEUE:-}"; exit 6; }
    draw drawn ;;
  # #137: the shader log is the scenario's own, not under HOME (the
  # directory the file browser lists).
  shaderlog)
    case "${BURL_UI_SHADER_LOG:-}" in
      "") echo "stub: BURL_UI_SHADER_LOG is unset"; exit 4 ;;
      "$HOME"/*) echo "stub: BURL_UI_SHADER_LOG is under HOME: $BURL_UI_SHADER_LOG"; exit 4 ;;
    esac
    draw drawn ;;
  *) echo "stub: no case for $name"; exit 5 ;;
esac
STUB
chmod +x "$work/burl-ui"

# Stub instruments: the rules always pass, the sweep is always clean.
# Fails, as a semantic rule would, for the two #464(b) cases only.
cat >"$work/render-rules" <<RULES
#!$BASH
case "\$(basename "\$3")" in
  misaimed.rules|rulesred.rules) echo "RULE FAIL: completed_tasks: expected \"hidden\", got \"shown\""; exit 1 ;;
esac
echo "1 rule(s) passed"
RULES
printf '#!%s\nexit 0\n' "$BASH" >"$work/region-drawn-check.sh"
chmod +x "$work/render-rules" "$work/region-drawn-check.sh"
: >"$work/regions.cr"

for name in texturelost texturewrote textureall ok dropped noshot nonzero blank nomanifest wrongsize wrongmanifest wrongshot nowindow goldensize stale shaderlog bigseed bigseed-under mbseed mbseed-under untitledseed untitledqueue queueseed misaimed rulesred pixelmoved pixelplain fixdir fixflat fixnodir fixnofile fixdots fixbracket fixstar fixslash fixdirstar p1 p2 p3 p4 p5 p6 p7 pdie gate-record gate-exact gate-foreign gate-list gate-list-first gate-none2 gate-refuse gate-refuse-late gate-keep gate-dedup gate-crlf gate-spaces gate-twice gate-fused; do
  : >"$work/expect/$name.rules"
  cp "$fix/drawn.png" "$work/golden/$name.png"
done
# The two pixel-only cases compare against the moved frame.
cp "$fix/moved.png" "$work/golden/pixelmoved.png"
cp "$fix/moved.png" "$work/golden/pixelplain.png"
# A golden recorded at another size than the frame it is compared with.
cp "$fix/wide.png" "$work/golden/goldensize.png"
# `norules` deliberately has no .rules file.
cp "$fix/drawn.png" "$work/golden/norules.png"

# A seed one byte over what an environment string can carry, and one at
# exactly the limit (131072 less `BURL_UI_SEED_SQL=` and the NUL).
head -c 131055 /dev/zero | tr '\0' 'x' >"$work/seed/bigseed.sql"
head -c 131054 /dev/zero | tr '\0' 'x' >"$work/seed/bigseed-under.sql"
# The same two in a two-byte character (é), so the limit is shown to be
# counted in bytes: 65527 of them are exactly 131054 bytes, and one ASCII
# byte more is over. Counted in characters the over seed is 65528, under
# the limit, and would run. They run under a UTF-8 locale, because in the
# C locale bash counts bytes either way and the case could not fail. The
# probe below checks this shell's locale; the harness's own is checked by
# `mbseed` asserting "(65528 characters)", which its refusal prints only
# when characters and bytes differ, so a harness run in the C locale
# fails the case.
yes é | head -n 65527 | tr -d '\n' >"$work/seed/mbseed-under.sql"
{ cat "$work/seed/mbseed-under.sql"; printf x; } >"$work/seed/mbseed.sql"
mb_locale=C.UTF-8
mb_probe="é"
if [ "$(LC_ALL=$mb_locale; echo "${#mb_probe}")" != 1 ]; then
  echo "harness-selftest: $mb_locale does not count é as one character, so the multibyte seed cases cannot fail" >&2
  exit 2
fi

# An untitled launch opens no file, so a seed beside it is refused.
: >"$work/external/untitledseed.untitled"
echo "select 1;" >"$work/seed/untitledseed.sql"
# Nor a queue file, which needs a notebook to be added to.
: >"$work/external/untitledqueue.untitled"
echo "rename:Alpha:Beta" >"$work/external/untitledqueue.queue"
# A queue seed reaches burl-ui as it is written.
echo "rename:Alpha:Beta" >"$work/external/queueseed.queue"

# One harness run over one scenario. Prints the harness's output to
# "$work/<case>.log" and returns its exit status. A missing script is
# `-` (no steps); an empty one writes a row with no script column. A
# nonempty `run_lc` runs the harness under that locale.
run_lc=""
run() {
  local name="$1" out="$2" script="${3--}"
  # Pinned to the stub's 40x20 frame, which the harness now requires the
  # frame to be drawn at. The empty-script row keeps its one column:
  # tabs are IFS whitespace, so an empty field between two of them
  # collapses, and that row is refused before anything is drawn.
  if [ -n "$script" ]; then
    printf '%s\t%s\t4\t40x20\n' "$name" "$script" >"$work/scenarios-$name.tsv"
  else
    printf '%s\t%s\n' "$name" "$script" >"$work/scenarios-$name.tsv"
  fi
  env ${run_lc:+"LC_ALL=$run_lc"} \
    BURL_UI="$work/burl-ui" SCENARIOS="$work/scenarios-$name.tsv" \
    GOLDEN_DIR="$work/golden" OUT_DIR="$out" EXPECT_DIR="$work/expect" \
    SEED_DIR="$work/seed" EXTERNAL_DIR="$work/external" RENDER_RULES="$work/render-rules" \
    REGION_DRAWN_CHECK="$work/region-drawn-check.sh" REGIONS_CR="$work/regions.cr" \
    DIFF_PIXELS="$diff_pixels" TEMPDIR_CHECK="$tempdir_check" FIXTURE_DIR="$work/fixdir" \
    timeout 60 bash "$harness" >>"$work/$name.log" 2>&1
}

failures=0
stale_mark="stale output planted by harness-selftest"
expect() { # case, wanted rc (0 or nonzero), a line its output must contain, [script]
  local name="$1" want="$2" line="$3" rc kept f
  local out="$work/out-$name"
  if [ "$want" != 0 ]; then
    mkdir -p "$out"
    for f in "$out/$name.png" "$out/$name.json" "$out/$name.log"; do
      echo "$stale_mark" >"$f"
    done
  fi
  run "$name" "$out" "${4--}"
  rc=$?
  kept="$(grep -lF -- "$stale_mark" "$out/$name.png" "$out/$name.json" "$out/$name.log" 2>/dev/null)"
  if [ "$want" = 0 ] && [ "$rc" -ne 0 ]; then
    echo "FAIL case $name: harness exited $rc, wanted 0"; failures=$((failures + 1))
  elif [ "$want" != 0 ] && [ "$rc" -eq 0 ]; then
    echo "FAIL case $name: harness exited 0, wanted a refusal"; failures=$((failures + 1))
  elif ! grep -qF -- "$line" "$work/$name.log"; then
    echo "FAIL case $name: no line containing: $line"; failures=$((failures + 1))
  elif [ -n "$kept" ]; then
    echo "FAIL case $name: refused, and left an earlier run's output:" $kept; failures=$((failures + 1))
  else
    echo "ok   case $name: rc $rc, \"$line\""
    return 0
  fi
  sed 's/^/    /' "$work/$name.log"
}

expect ok 0 "1 render scenario(s) passed"
expect noshot 1 "FAIL noshot: no screenshot produced"
expect nonzero 1 "FAIL nonzero: burl-ui exited nonzero"
# A start that lost a texture is run again, from the scenario's own state; five losses are a failure; and
# any other nonzero exit is not retried.
expect texturelost 0 "NOTE texturelost: GL could not create a font texture (start 1 of 5), starting again"
expect texturewrote 0 "1 render scenario(s) passed"
expect textureall 1 "FAIL textureall: GL could not create a font texture in 5 starts"
if grep -qF "starting again" "$work/nonzero.log"; then
  echo "FAIL case nonzero: a start that exited 3 was started again"; failures=$((failures + 1))
fi
expect blank 1 "FAIL blank: rendered 1 unique colour(s)"
expect nomanifest 1 "FAIL nomanifest: no manifest produced"
expect wrongsize 1 "FAIL wrongsize: asked for a 40x20 window and was drawn at 60x20 (manifest), 60x20 (screenshot)"
expect wrongmanifest 1 "FAIL wrongmanifest: asked for a 40x20 window and was drawn at 60x20 (manifest), 40x20 (screenshot)"
expect wrongshot 1 "FAIL wrongshot: asked for a 40x20 window and was drawn at 40x20 (manifest), 60x20 (screenshot)"
expect nowindow 1 "FAIL nowindow: asked for a 40x20 window and was drawn at ? (manifest), 40x20 (screenshot)"
expect goldensize 1 "FAIL goldensize: the golden is 60x20 and the frame 40x20"
expect norules 1 "FAIL norules: no .rules at $work/expect/norules.rules"
expect bigseed 1 "FAIL bigseed: seed is 131055 bytes, over the 131054"
expect bigseed-under 0 "1 render scenario(s) passed"
run_lc="$mb_locale"
expect mbseed 1 "FAIL mbseed: seed is 131055 bytes (65528 characters), over the 131054"
expect mbseed-under 0 "1 render scenario(s) passed"
run_lc=""
expect noscript 1 "FAIL noscript: no script column" ""
expect untitledseed 1 "FAIL untitledseed: .untitled launches with no file, so it cannot be combined with: untitledseed.sql"
expect untitledqueue 1 "FAIL untitledqueue: .untitled launches with no file, so it cannot be combined with: untitledqueue.queue"
expect queueseed 0 "1 render scenario(s) passed"
expect shaderlog 0 "1 render scenario(s) passed"
# `x.diff.png` is scenario x's diff image, so the name is refused, and
# the refusal must leave that image alone while clearing x.diff's own
# manifest and log. So `expect`, which wants all three gone, does not fit.
d="$work/out-x.diff"
mkdir -p "$d" && for f in "$d/x.diff.png" "$d/x.diff.json" "$d/x.diff.log"; do echo "$stale_mark" >"$f"; done
if ! run x.diff "$d" && grep -qF "FAIL x.diff: a scenario name may not end in .diff" "$work/x.diff.log" \
   && [ -f "$d/x.diff.png" ] && [ ! -e "$d/x.diff.json" ] && [ ! -e "$d/x.diff.log" ]; then
  echo "ok   case x.diff: refused, kept x's diff image and cleared x.diff's manifest and log"
else
  echo "FAIL case x.diff: left in $d:" "$(ls -A "$d" 2>/dev/null | tr '\n' ' ')"
  failures=$((failures + 1))
  sed 's/^/    /' "$work/x.diff.log"
fi

# Plan 418 slice 1b: `%FIXTURE:<dir>/<file>%` copies the folder whole and
# writable; a flat token is unchanged; a missing folder, a missing file
# and a dot path each refuse for their own reason, before burl-ui runs.
expect fixdir 0 "1 render scenario(s) passed" "%FIXTURE:pics/frame/x.svg%"
expect fixflat 0 "1 render scenario(s) passed" "%FIXTURE:flat.svg%"
expect fixnodir 1 "FAIL fixnodir: %FIXTURE:nope/x.svg% names no folder nope in" "%FIXTURE:nope/x.svg%"
expect fixnofile 1 "FAIL fixnofile: %FIXTURE:pics/frame/gone.svg% names no file in" "%FIXTURE:pics/frame/gone.svg%"
expect fixdots 1 "FAIL fixdots: %FIXTURE:pics/../flat.svg% may not name . or .." "%FIXTURE:pics/../flat.svg%"
expect fixbracket 0 "1 render scenario(s) passed" "%FIXTURE:br[a]ck.svg%"
expect fixstar 0 "1 render scenario(s) passed" "%FIXTURE:st*r.svg%,%FIXTURE:star.svg%"
expect fixslash 1 "FAIL fixslash: %FIXTURE:/pics/frame/x.svg% may not start with /" "%FIXTURE:/pics/frame/x.svg%"
expect fixdirstar 0 "1 render scenario(s) passed" "%FIXTURE:pics/frame/y*.svg%,%FIXTURE:pics/frame/yz.svg%"

# #464(b): a scenario driving a coordinate step that fails a semantic rule
# names the step beside the failure. The control fails the same rule with
# no coordinate step, and must not grow the line.
expect misaimed 1 "this scenario drives click:650:277 -- a click that lands elsewhere fails as content (#464)" "expand-all,click:650:277,type:a,escape"
if expect rulesred 1 "FAIL rulesred: region rules" "expand-all,type:x:1:2y" \
   && grep -qF "this scenario drives" "$work/rulesred.log"; then
  echo "FAIL case rulesred: a failure with no coordinate step named one"; failures=$((failures + 1))
fi

# The same on a pixel-only failure (burl-fb's ruling on 7d0feeda): the
# rules pass and the golden differs, and a moved click shows as pixels as
# often as as content. `split-drag:x` has one coordinate and counts. The
# control differs on pixels with no coordinate step and stays silent.
expect pixelmoved 1 "this scenario drives split-drag:300 -- a click that lands elsewhere fails as content (#464)" "expand-all,split-drag:300"
if expect pixelplain 1 "pixel(s) differ from golden" "expand-all,type:a" \
   && grep -qF "this scenario drives" "$work/pixelplain.log"; then
  echo "FAIL case pixelplain: a pixel failure with no coordinate step named one"; failures=$((failures + 1))
fi

# #422: a first run that captures, then a second run into the SAME
# output directory in which the capture does not happen. The second must
# not pass on the first run's picture.
if run stale "$work/out-stale" && touch "$fix/stale.second" && ! run stale "$work/out-stale" \
   && grep -qF "FAIL stale: no screenshot produced" "$work/stale.log"; then
  echo "ok   case stale: the second run in a reused directory refused"
else
  echo "FAIL case stale: a reused output directory passed a capture that did not happen"
  failures=$((failures + 1))
  sed 's/^/    /' "$work/stale.log"
fi

# A scenario dropped from the list between two runs into one output
# directory: the second run, which lists only `ok`, must clear the
# dropped scenario's PNG, manifest, log and diff, and keep a file that is
# none of those (notes.txt). A folder that already held a PNG and a JSON
# before the harness first ran in it is never stamped, so both stay
# through two runs: the second run is where an unconditional stamp would
# have pruned them. A folder holding only other files (holiday.jpg,
# notes.txt) is not stamped either, so a PNG the person saves there
# between two runs stays.
d="$work/out-dropped"
if run dropped "$d" && cp "$fix/drawn.png" "$d/dropped.diff.png" && echo keep >"$d/notes.txt" \
   && run ok "$d" \
   && ! ls "$d"/dropped.* >/dev/null 2>&1 && [ -f "$d/ok.json" ] && [ -f "$d/notes.txt" ]; then
  echo "ok   case dropped: a reused directory lost the dropped scenario's outputs and kept notes.txt"
else
  echo "FAIL case dropped: left in $d:" "$(ls -A "$d" 2>/dev/null | tr '\n' ' ')"
  failures=$((failures + 1))
  sed 's/^/    /' "$work/dropped.log" "$work/ok.log"
fi
d="$work/out-foreign"
mkdir -p "$d" && cp "$fix/drawn.png" "$d/holiday.png" && echo '{}' >"$d/settings.json"
if run ok "$d" && run ok "$d" && [ -f "$d/holiday.png" ] && [ -f "$d/settings.json" ] \
   && [ ! -e "$d/.burl-render-out" ]; then
  echo "ok   case foreign: a folder with its own files kept holiday.png and settings.json through two runs"
else
  echo "FAIL case foreign: left in $d:" "$(ls -A "$d" 2>/dev/null | tr '\n' ' ')"
  failures=$((failures + 1))
  sed 's/^/    /' "$work/ok.log"
fi
d="$work/out-othersonly"
mkdir -p "$d" && cp "$fix/drawn.png" "$d/holiday.jpg" && echo keep >"$d/notes.txt"
if run ok "$d" && cp "$fix/drawn.png" "$d/saved.png" && run ok "$d" \
   && [ -f "$d/saved.png" ] && [ -f "$d/holiday.jpg" ] && [ ! -e "$d/.burl-render-out" ]; then
  echo "ok   case othersonly: a folder of other files kept the saved.png put there between two runs"
else
  echo "FAIL case othersonly: left in $d:" "$(ls -A "$d" 2>/dev/null | tr '\n' ' ')"
  failures=$((failures + 1))
  sed 's/^/    /' "$work/ok.log"
fi
# The same for a folder holding only a dotfile.
d="$work/out-dotonly"
mkdir -p "$d" && echo keep >"$d/.hidden"
if run ok "$d" && cp "$fix/drawn.png" "$d/saved.png" && run ok "$d" \
   && [ -f "$d/saved.png" ] && [ -f "$d/.hidden" ] && [ ! -e "$d/.burl-render-out" ]; then
  echo "ok   case dotonly: a folder holding only .hidden kept the saved.png put there between two runs"
else
  echo "FAIL case dotonly: left in $d:" "$(ls -A "$d" 2>/dev/null | tr '\n' ' ')"
  failures=$((failures + 1))
  sed 's/^/    /' "$work/ok.log"
fi

# parallel.sh (plan 281, UICHECK): seven scenarios on four workers. The
# displays are names only, because the stub never opens one. Shares are
# round-robin, so the fourth scenario is the last worker's whole share
# and the third is worker 2's first. The region check here counts the
# manifests it was shown, so the sweep is seen to run once, over every
# worker's output, and never inside a worker.
cat >"$work/region-count.sh" <<COUNT
#!$BASH
echo "\$(find "\$2" -maxdepth 1 -name '*.json' | wc -l) \${3:-full}" >>"$work/region-calls"
COUNT
run_parallel() { # case, golden dir, scenario names...
  local name="$1" golden="$2"; shift 2
  local s
  # `name=script` gives a scenario that script; a bare name has none.
  for s in "$@"; do
    case "$s" in
      *=*) printf '%s\t%s\t4\t40x20\n' "${s%%=*}" "${s#*=}" ;;
      *) printf '%s\t-\t4\t40x20\n' "$s" ;;
    esac
  done >"$work/scenarios-$name.tsv"
  : >"$work/region-calls"
  HARNESS="$harness" RENDER_DISPLAYS=":a :b :c :d" \
    BURL_UI="$work/burl-ui" SCENARIOS="$work/scenarios-$name.tsv" \
    GOLDEN_DIR="$golden" OUT_DIR="$work/out-$name" EXPECT_DIR="$work/expect" \
    SEED_DIR="$work/seed" EXTERNAL_DIR="$work/external" RENDER_RULES="$work/render-rules" \
    REGION_DRAWN_CHECK="$work/region-count.sh" REGIONS_CR="$work/regions.cr" \
    DIFF_PIXELS="$diff_pixels" TEMPDIR_CHECK="$tempdir_check" FIXTURE_DIR="$work/fixdir" \
    timeout 60 bash "$parallel" >"$work/$name.log" 2>&1
}
parallel_case() { # case, wanted rc (0 or nonzero), lines its output must contain...
  local name="$1" want="$2" rc=$3 line; shift 3
  if [ "$want" = 0 ] && [ "$rc" -ne 0 ] || { [ "$want" != 0 ] && [ "$rc" -eq 0 ]; }; then
    echo "FAIL case $name: parallel.sh exited $rc, wanted $( [ "$want" = 0 ] && echo 0 || echo nonzero)"
    failures=$((failures + 1)); sed 's/^/    /' "$work/$name.log"; return 1
  fi
  for line in "$@"; do
    if ! grep -qF -- "$line" "$work/$name.log" "$work/region-calls"; then
      echo "FAIL case $name: no line containing: $line"
      failures=$((failures + 1)); sed 's/^/    /' "$work/$name.log"; return 1
    fi
  done
  echo "ok   case $name: rc $rc, \"$1\""
}
seven=(p1 p2 p3 p4 p5 p6 p7)
run_parallel parallel "$work/golden" "${seven[@]}"
parallel_case parallel 0 $? "7 render scenario(s) passed" \
  "rendering 7 scenario(s) on 4 workers" "--- worker 3 (DISPLAY=:d), exit 0" "ok   p4 (0 pixel(s) differ)" \
  "GATE 0 scenario(s) compared exactly (FUZZ=0), 7 at"
if [ "$(cat "$work/region-calls")" != "7 full" ]; then
  echo "FAIL case parallel: the region sweep ran as [$(tr '\n' '|' <"$work/region-calls")], wanted once over 7 manifests"
  failures=$((failures + 1))
fi
# A failure in the last worker's share fails the run and names it.
mkdir -p "$work/golden-p4moved" && cp "$work/golden"/p*.png "$work/golden-p4moved/"
cp "$fix/moved.png" "$work/golden-p4moved/p4.png"
run_parallel parallel-last "$work/golden-p4moved" "${seven[@]}"
parallel_case parallel-last 1 $? "FAIL p4: " "1 of 7 render scenario(s) failed"
# A worker that dies leaves no counts: the run fails, names the worker,
# and never reports the five scenarios the others judged as the whole.
run_parallel parallel-die "$work/golden" p1 p2 pdie p4 p5 p6 p7
parallel_case parallel-die 1 $? "FAIL: worker 2 (DISPLAY=:c) ended with exit 137 and no WORKER line" \
  "2 of 7 render scenario(s) unaccounted for"
if grep -qF "render scenario(s) passed" "$work/parallel-die.log"; then
  echo "FAIL case parallel-die: a run with a dead worker printed a pass line"; failures=$((failures + 1))
fi
# Every scenario whose script has the serve-start step runs on worker 0,
# wherever the list has it: they bind one port on a loopback the
# workers share. Round-robin alone would put p2, p3 and p6 on workers
# 1, 2 and 1. The step is matched whole, so p5's serve-start-later is
# dealt as any other scenario.
worker_ran() { # log, worker: the scenarios its section says it judged
  awk -v w="$2" '/^--- worker /{on = ($3 == w)} on && /^ok   /{printf "%s ", $2}' "$1"
}
run_parallel parallel-serve "$work/golden" p1 p2=file-menu,serve,serve-start p3=serve-start,frame:1 p4 \
  p5=serve-start-later p6=hold:x,serve-start p7
parallel_case parallel-serve 0 $? "7 render scenario(s) passed" "rendering 7 scenario(s) on 4 workers"
serve_on0="$(worker_ran "$work/parallel-serve.log" 0)"
for s in p2 p3 p6; do
  case " $serve_on0" in
    *" $s "*) ;;
    *) echo "FAIL case parallel-serve: $s starts Serve and worker 0 judged only [$serve_on0]"; failures=$((failures + 1)) ;;
  esac
done
case " $serve_on0" in
  *" p5 "*) echo "FAIL case parallel-serve: p5 has no serve-start step and was sent to worker 0 with them"; failures=$((failures + 1)) ;;
esac
# A list of nothing but such scenarios is one worker's, and the displays
# left over start no worker and fail nothing. The first line counts the
# workers started, not the displays.
run_parallel parallel-serve-only "$work/golden" p1=serve-start p2=serve,serve-start p3=serve-start
parallel_case parallel-serve-only 0 $? "3 render scenario(s) passed" "--- worker 0 (DISPLAY=:a), exit 0" \
  "rendering 3 scenario(s) on 1 workers"
if grep -qE '^--- worker [1-9]' "$work/parallel-serve-only.log"; then
  echo "FAIL case parallel-serve-only: a worker other than 0 was started"; failures=$((failures + 1))
fi
# A recording goes through parallel.sh too, with one display, and must
# arrive as a recording: `update-render-golden` once lost its
# UPDATE_GOLDEN=1 prefix to a line put in front of the command, and ran
# as a verify. The stub prints no renderer banner, so a real recording
# ends at the refusal only the recording branch has.
printf 'p1\t-\t4\t40x20\n' >"$work/scenarios-parallel-record.tsv"
mkdir -p "$work/golden-record"
HARNESS="$harness" RENDER_DISPLAYS=":a" UPDATE_GOLDEN=1 RENDERER_FILE="$work/golden-record.renderer" \
  BURL_UI="$work/burl-ui" SCENARIOS="$work/scenarios-parallel-record.tsv" \
  GOLDEN_DIR="$work/golden-record" OUT_DIR="$work/out-parallel-record" EXPECT_DIR="$work/expect" \
  SEED_DIR="$work/seed" EXTERNAL_DIR="$work/external" RENDER_RULES="$work/render-rules" \
  REGION_DRAWN_CHECK="$work/region-count.sh" REGIONS_CR="$work/regions.cr" \
  DIFF_PIXELS="$diff_pixels" TEMPDIR_CHECK="$tempdir_check" FIXTURE_DIR="$work/fixdir" \
  timeout 60 bash "$parallel" >"$work/parallel-record.log" 2>&1
parallel_case parallel-record 1 $? "FAIL: this recording's renderer could not be read"
if [ ! -f "$work/golden-record/p1.png" ]; then
  echo "FAIL case parallel-record: no golden was written, so this was not a recording"; failures=$((failures + 1))
fi

# A run of a subset (REGION_SWEEP=partial, plan 281 BOXOFFLOAD) runs the
# region sweep's presence half alone, says so, and is failed by it; any
# other value is refused before anything is drawn.
printf '#!%s\nexit 1\n' "$BASH" >"$work/region-red.sh"
run_region() { # case, REGION_SWEEP, region check
  printf 'ok\t-\t4\t40x20\n' >"$work/scenarios-$1.tsv"
  : >"$work/region-calls"
  REGION_SWEEP="$2" \
    BURL_UI="$work/burl-ui" SCENARIOS="$work/scenarios-$1.tsv" \
    GOLDEN_DIR="$work/golden" OUT_DIR="$work/out-$1" EXPECT_DIR="$work/expect" \
    SEED_DIR="$work/seed" EXTERNAL_DIR="$work/external" RENDER_RULES="$work/render-rules" \
    REGION_DRAWN_CHECK="$3" REGIONS_CR="$work/regions.cr" \
    DIFF_PIXELS="$diff_pixels" TEMPDIR_CHECK="$tempdir_check" FIXTURE_DIR="$work/fixdir" \
    timeout 60 bash "$harness" >"$work/$1.log" 2>&1
}
run_region region-partial partial "$work/region-count.sh"
parallel_case region-partial 0 $? "REGION sweep: the presence half only, over 1 manifest(s)" "1 --partial"
if [ "$(cat "$work/region-calls")" != "1 --partial" ]; then
  echo "FAIL case region-partial: the region check ran as [$(tr '\n' '|' <"$work/region-calls")], wanted once, --partial"
  failures=$((failures + 1))
fi
run_region region-partial-red partial "$work/region-red.sh"
parallel_case region-partial-red 1 $? "FAIL: the region sweep's presence half over 1 manifest(s) found drift"
run_region region-bogus half "$work/region-count.sh"
parallel_case region-bogus 1 $? "FAIL: REGION_SWEEP=half; it is full or partial"

# The renderer gate (plan 281, BOXOFFLOAD): golden.renderer lists every
# renderer the goldens are drawn by, one block each. A recording writes
# this host's block, and the cases build every other file from it: a
# foreign block is this host's with its cpu line changed, which is the
# one line the build box and the laptop differ in that a stub can fake.
# Every case draws the golden's own frame, so a foreign renderer still
# passes, at the fallback; the GATE line is what each case reads.
rf="$work/gate.renderer"
blocks() { grep -v '^#' "$1" | awk -v RS= 'END { print NR }'; }
gate_run() { # case, wanted line, [UPDATE_GOLDEN], [ADD_RENDERER]
  UPDATE_GOLDEN="${3:-0}" ADD_RENDERER="${4:-0}" RENDERER_FILE="$rf" expect "$1" 0 "$2"
}
rm -f "$rf"
gate_run gate-record "RENDERER fingerprint written to $rf (added; 1 renderer(s) listed)" 1
ours="$(grep -v '^#' "$rf" 2>/dev/null)"
if [ -z "$ours" ] || ! grep -q '^cpu: ' <<<"$ours"; then
  echo "FAIL case gate-record: no fingerprint with a cpu line was written to $rf"; failures=$((failures + 1))
fi
# The recording stored its golden through the compress script ...
if ! grep -qxF "compress $work/golden/gate-record.png" "$work/compress.calls" 2>/dev/null; then
  echo "FAIL case gate-record: the harness did not recompress the golden it wrote; calls:"; sed 's/^/    /' "$work/compress.calls" 2>/dev/null
  failures=$((failures + 1))
fi
# ... and a recording with no script to store it through is refused before
# any frame is drawn, naming the variable.
if ( unset GOLDEN_COMPRESS; UPDATE_GOLDEN=1 RENDERER_FILE="$rf" run nocompress "$work/out-nocompress" ) \
   || ! grep -qF "FAIL: GOLDEN_COMPRESS is required when recording" "$work/nocompress.log"; then
  echo "FAIL case nocompress: a recording with no GOLDEN_COMPRESS was not refused by name"; failures=$((failures + 1))
else
  echo "ok   case nocompress: refused, naming GOLDEN_COMPRESS"
fi
foreign="$(sed 's/^cpu: .*/cpu: Some Other CPU/' <<<"$ours")"
foreign2="$(sed 's/^cpu: .*/cpu: A Third CPU/' <<<"$ours")"
gate_run gate-exact "GATE 1 scenario(s) compared exactly (FUZZ=0), 0 at"
printf '%s\n' "$foreign" >"$rf"
gate_run gate-foreign "GATE 0 scenario(s) compared exactly (FUZZ=0), 1 at"
# This host listed second, then first: a reader of one block, or of every
# line as one block, fails one of the two.
printf '%s\n\n%s\n' "$foreign" "$ours" >"$rf"
gate_run gate-list "GATE 1 scenario(s) compared exactly (FUZZ=0), 0 at"
printf '%s\n\n%s\n' "$ours" "$foreign" >"$rf"
gate_run gate-list-first "GATE 1 scenario(s) compared exactly (FUZZ=0), 0 at"
# Two foreign blocks: the mismatch is shown against each.
printf '%s\n\n%s\n' "$foreign" "$foreign2" >"$rf"
gate_run gate-none2 "  against recorded renderer 2 of 2:"
# A recording on a renderer the file does not list is refused (plan 281,
# BOXGOLDENS): by what is known before a frame is drawn (the cpu), and
# again at the end by what only a drawn frame says (the GL version). The
# file is left as it was and the case that adds nothing says "added" never.
refuse_case() { # case, the file's content, wanted
  printf '%s\n' "$2" >"$rf"
  before="$(cat "$rf")"
  if ! UPDATE_GOLDEN=1 ADD_RENDERER=0 RENDERER_FILE="$rf" run "$1" "$work/out-$1" \
     && grep -qF "FAIL: this recording's renderer is not one $rf lists" "$work/$1.log" \
     && [ "$(cat "$rf")" = "$before" ] && ! grep -qF "RENDERER fingerprint written" "$work/$1.log"; then
    echo "ok   case $1: refused, $3, the file untouched"
  else
    echo "FAIL case $1: not refused, or the file changed, or it said it wrote"; failures=$((failures + 1))
    sed 's/^/    /' "$work/$1.log"
  fi
}
refuse_case gate-refuse "$foreign" "an unlisted cpu"
# The cpu is listed, the GL version is not: only the end can tell.
refuse_case gate-refuse-late "$(sed 's/^gl: .*/gl: 0.0 Some Other GL/' <<<"$ours")" "an unlisted GL version"
if ! grep -qF "against" "$work/gate-refuse-late.log" && ! grep -qF "gl: " "$work/gate-refuse-late.log"; then
  echo "FAIL case gate-refuse-late: the refusal does not print the renderer it refused"; failures=$((failures + 1))
fi
# A recording keeps the foreign block and, told to (ADD_RENDERER=1, for
# whoever is about to measure it), adds this host's ...
printf '# a comment\n%s\n' "$foreign" >"$rf"
gate_run gate-keep "RENDERER fingerprint written to $rf (added; 2 renderer(s) listed)" 1 1
if [ "$(blocks "$rf")" != 2 ] || ! grep -qxF "cpu: Some Other CPU" "$rf"; then
  echo "FAIL case gate-keep: wanted 2 blocks, the foreign one kept; the file reads:"; sed 's/^/    /' "$rf"
  failures=$((failures + 1))
fi
# ... and, already listed, adds nothing.
gate_run gate-dedup "RENDERER fingerprint written to $rf (already listed; 2 renderer(s) listed)" 1
if [ "$(blocks "$rf")" != 2 ]; then
  echo "FAIL case gate-dedup: wanted 2 blocks; the file reads:"; sed 's/^/    /' "$rf"
  failures=$((failures + 1))
fi

# A file edited by hand still lists its renderers: CRLF line endings, and
# a separator of spaces beside a trailing space, each read as two blocks
# with this host's matching. A block listed twice is counted once.
printf '%s\n\n%s\n' "$foreign" "$ours" | sed 's/$/\r/' >"$rf"
gate_run gate-crlf "GATE 1 scenario(s) compared exactly (FUZZ=0), 0 at"
{ printf '%s\n   \n' "$foreign"; sed 's/^cpu: .*/& /' <<<"$ours"; } >"$rf"
gate_run gate-spaces "GATE 1 scenario(s) compared exactly (FUZZ=0), 0 at"
printf '%s\n\n%s\n' "$ours" "$ours" >"$rf"
gate_run gate-twice "this renderer is one of the 1 the goldens were recorded on"
# A comment in place of the blank line fuses two blocks into one that
# holds every line twice: refused, naming the file, before anything is
# drawn.
printf '%s\n# retired\n%s\n' "$foreign" "$ours" >"$rf"
if ! RENDERER_FILE="$rf" run gate-fused "$work/out-gate-fused" \
   && grep -qF "FAIL: $rf: renderer block 1 does not hold each of the lines cpu gl isa pin rasteriser exactly once" "$work/gate-fused.log"; then
  echo "ok   case gate-fused: refused the fused block by name"
else
  echo "FAIL case gate-fused: a fused block was not refused by name"; failures=$((failures + 1))
  sed 's/^/    /' "$work/gate-fused.log"
fi

if [ "$failures" -gt 0 ]; then
  echo "harness-selftest: $failures case(s) failed"
  exit 1
fi
echo "harness-selftest: every case refused (or passed) for its own reason"
