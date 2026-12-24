#!/usr/bin/env bash
# Headless render harness for the burl UI (ADR-0013).
#
# Renders every scenario in scenarios.tsv through the real binary and
# compares each result against a committed golden PNG. Used three ways:
#
#   checks.burl-ui-render        verify, hermetic, in the nix sandbox
#   nix run .#verify-render      verify, on this machine, outside the sandbox
#   nix run .#update-render-golden   rewrite the goldens in the source tree
#
# All three hand this script the same software GL (its own Xvfb plus
# llvmpipe on Linux), so a golden recorded by one is the golden the other
# two compare against; see `softwareGlPreamble` in ui/flake-module.nix.
#
# Environment:
#   BURL_UI          path to the burl-ui binary                (required)
#   SCENARIOS        path to scenarios.tsv                     (required)
#   GOLDEN_DIR       directory of committed golden PNGs        (required)
#   OUT_DIR          where to write actual/diff images         (required)
#   REGION_DRAWN_CHECK  path to ui/region-drawn-check.sh       (required)
#   REGIONS_CR       path to ui/src/burl_ui/regions.cr         (required)
#   DIFF_PIXELS      path to spec/render/diff-pixels.sh         (required)
#   GOLDEN_COMPRESS  path to spec/render/golden-compress.sh     (required when UPDATE_GOLDEN=1)
#   RENDER_RULES     path to the render-rules binary       (optional)
#   EXPECT_DIR       directory of per-scenario .rules files    (optional)
#   EXTERNAL_DIR     directory of per-scenario .write files    (optional)
#   SEED_DIR         directory of per-scenario .sql files      (optional)
#   IMAGE_FIXTURE    the committed PNG `%IMAGE%` stands for   (optional)
#   WIDE_FIXTURE     the committed PNG `%WIDE%` stands for    (optional)
#   FIXTURE_DIR      spec/render/fixtures, for `%FIXTURE:<file>%` (optional)
#   UPDATE_GOLDEN    if "1", write goldens instead of comparing
#   FUZZ             per-pixel colour tolerance; overrides the gate below
#   RENDER_GL        the GL library the caller pinned, for the gate
#   REGION_SWEEP     `partial` for a run of a subset of the scenarios:
#                    the region sweep's presence half only (default full)
#   RENDERER_FILE    the recorded renderer fingerprints (read; this
#                    run's added when UPDATE_GOLDEN=1)
#   GATE_FALLBACK_FUZZ  the gate off the recording renderer, default 1%
#   MAX_DIFF_PIXELS  pixels allowed to differ, default 0
#
# Each scenario is judged on two independent axes, because neither
# subsumes the other: the region rules (manifest + frame) say whether
# what is on screen is *correct*, and the golden says whether it changed
# at all. Rules survive rasterisation drift and name the row at fault;
# goldens catch regressions nobody wrote a rule for.
#
# Exit status is the test result: 0 all scenarios matched, 1 otherwise.
set -uo pipefail

# The window every scenario opens at unless its fourth column pins its
# own (#460). The value is 800x450, which is what the whole corpus was
# already rendered at -- but it used to arrive by *inheritance*: an
# empty `BURL_UI_WINDOW` falls through to burl's own
# `DEFAULT_WINDOW_WIDTH`/`_HEIGHT` in `ui.cr`, so the goldens
# photographed whatever size the app happened to open at rather than a
# size the suite had chosen. Naming it here makes the corpus a
# minimum-geometry suite in its own right: every coordinate fact in it
# moves when this line moves, and stays put when the app's default
# does.
#
# Deliberately not overridable from the environment, unlike FUZZ below.
# A golden is a photograph of one geometry, so a run that quietly used
# another would report failures that say nothing about the tree.
HARNESS_WINDOW=800x450

# ## The gate: exact where the renderer is the recording's, 1% elsewhere
#
# Paul's rule (2026-09-25): **FUZZ=0 on the machine the goldens were
# recorded on, and 1% on any other.** A golden is a photograph taken by
# one renderer. Where the renderer is that one, any pixel that moves is
# the tree moving, and a tolerance can only hide it. Where it is not, the
# golden cannot be reproduced exactly by anyone, and 0 would be red on
# every frame for a reason that says nothing about the tree.
#
# "The machine" is any renderer measured to draw the goldens byte for
# byte, so the laptop and the build box are both compared at FUZZ=0
# (Paul, 2026-11-16, question prompt relayed by burl-coordinator: "Yes,
# both exact"). golden.renderer lists each one; see below.
#
# Why this is not simply "0": the 1% gate was hiding a real split. The
# local entry points (`just render`, `just goldens`, `verify-render`)
# loaded the host's mesa 25.2.6 through the shipped wrapper while
# `checks.burl-ui-render` loaded the flake's 26.1.6 (see `renderClient`
# in ui/flake-module.nix), the goldens came from the former, and 1% kept
# the check green across 506 of 506 frames that differed by 253 to 2342
# pixels. The same 1% hides a one-grey change to a colour, which is the
# class of change the goldens exist to catch.
#
# Why this is not simply "0 everywhere now that the GL is pinned": the
# pin fixes the mesa and LLVM *versions*, and llvmpipe then JITs for the
# CPU it finds -- the vector width it picks is in its own renderer string
# (`llvmpipe (LLVM 21.1.8, 256 bits)`). Whether 26.1.6 renders the same
# bytes on another CPU is decided by rendering the corpus there and
# comparing bytes, never by reasoning from the flags.
#
# Measured once, 2026-11-16 (plan 281, BOXOFFLOAD): the build box, an
# AMD EPYC 9R14 with avx512, drew all 1130 frames of master 99259a66
# byte-identical (`cmp`) to goldens recorded on an Intel Core Ultra 7
# 155U with avx2. llvmpipe reported 256 bits on both. So "the machine the
# goldens were recorded on" can be more than one machine, and the file
# lists every renderer shown to draw them.
#
# "The machine the goldens were recorded on" is decided by a fingerprint,
# `golden.renderer` beside the golden directory (not inside it: the
# census counts every file there as a golden), written by every
# recording and compared here per scenario. It holds one block of lines
# per renderer, blocks apart by a blank line; a recording keeps the
# blocks it finds and refuses to add its own. A renderer is listed by
# hand, once somebody has rendered the corpus on it with FUZZ=0 in the
# environment and every scenario passed. ADD_RENDERER=1 lets a local
# recording add itself, for whoever is about to make that measurement
# (the Xeon 8375C was listed this way, after 1395 of 1395 passed at
# FUZZ=0 on 2026-11-22). A block's lines:
#
#   pin         the GL library path the caller pinned (RENDER_GL), or
#               `host`/`none` when it pinned nothing
#               -- so the gate is never exact on darwin, by
#               construction: against a Linux recording a darwin run
#               reads `pin: none` (the pinning preamble is Linux-only),
#               and a darwin recording is refused, because there is no
#               /proc/cpuinfo there and `cpu` reads `unknown`
#   gl          the `Version:` line the client itself printed
#   rasteriser  the `Renderer:` line the client itself printed
#   cpu         /proc/cpuinfo's model name
#   isa         the instruction-set flags LLVM can generate code for
#
# `gl` and `rasteriser` are read from each scenario's own log rather than
# predicted from `pin`, because predicting is exactly what failed: the
# harness exported one mesa and the wrapper loaded another. A run whose
# client loads a GL other than the pinned one now reads as a different
# renderer, and falls to 1% out loud, instead of passing quietly.
#
# `cpu` is deliberately stricter than `isa`, the safe direction: whether
# the CPU *model* matters at all, beyond its flags, is unmeasured. Two
# models with the same flags are treated as different machines, and fall
# to 1% out loud, until somebody renders the corpus on both and compares.
#
# **A silent fallback is the failure this is designed against**, so the
# gate is printed when it is first decided, again whenever it changes,
# with the fingerprint lines that disagree, and in the final count. An
# explicit `FUZZ` in the environment overrides the gate for the whole
# run and says so -- it is for asking how far apart two renderers are,
# not for making a run pass.
gate_fixed=""
[ -n "${FUZZ+x}" ] && gate_fixed="$FUZZ"
: "${GATE_FALLBACK_FUZZ:=1%}"
: "${MAX_DIFF_PIXELS:=0}"
: "${UPDATE_GOLDEN:=0}"

# ## Stages: one run, or one share of a parallel run (plan 281, UICHECK)
#
# `all`, the default, is the whole suite in this one process, as it has
# always been. `parallel.sh` instead runs several `worker`s, each on its
# own Xvfb and its own share of `$SCENARIOS`, then one `sweep`:
#
#   worker  renders and judges its share, then prints one `WORKER` line
#           with its counts and stops. It skips the output pruning (the
#           others' outputs share `$OUT_DIR`, and its share does not list
#           them) and the region sweep (a share cannot draw every
#           promised name, so the sweep would fail on it by design --
#           measured: every 49-scenario subset failed it, all ok).
#   sweep   renders nothing. It prunes against the whole `$SCENARIOS`
#           when run with `SWEEP_PRUNE_ONLY=1`, before the workers, and
#           otherwise takes the workers' summed counts from `SWEEP_*` and
#           runs everything after the loop -- the gate line, the region
#           sweep over every manifest, the temp-path check, the verdict.
#
# Recording stays in `all`: a recording writes `$RENDERER_FILE` from its
# first frame, and two writers would race for it.
: "${HARNESS_STAGE:=all}"
case "$HARNESS_STAGE" in
  all|worker|sweep) ;;
  *) echo "FAIL: HARNESS_STAGE=$HARNESS_STAGE; it is all, worker or sweep"; exit 1 ;;
esac
# `full` unless a caller rendering a subset says otherwise; see the
# region sweep at the bottom of this file.
: "${REGION_SWEEP:=full}"
case "$REGION_SWEEP" in
  full|partial) ;;
  *) echo "FAIL: REGION_SWEEP=$REGION_SWEEP; it is full or partial"; exit 1 ;;
esac
if [ "$HARNESS_STAGE" != all ] && [ "$UPDATE_GOLDEN" = "1" ]; then
  echo "FAIL: UPDATE_GOLDEN=1 records in one process only (HARNESS_STAGE=all)," \
    "because the renderer fingerprint has one writer"
  exit 1
fi

# Everything but the two lines the client prints about itself, which
# differ per scenario in principle and are read from each one's log.
host_fingerprint() {
  local cpu isa
  cpu=$(sed -n 's/^model name[[:space:]]*:[[:space:]]*//p' /proc/cpuinfo 2>/dev/null | head -n 1)
  # The pattern drops some flags that do change codegen -- `sse4a`, AMD's,
  # is one -- which is harmless only because `cpu` carries the model, and
  # no model both has and lacks it. Widen this before loosening `cpu`.
  isa=$(sed -n 's/^flags[[:space:]]*:[[:space:]]*//p' /proc/cpuinfo 2>/dev/null | head -n 1 \
    | tr ' ' '\n' \
    | grep -E '^(sse[0-9_]*|ssse3|pni|avx[0-9a-z_]*|fma4?|f16c|xop|amx[a-z_]*)$' \
    | LC_ALL=C sort -u | tr '\n' ' ')
  echo "pin: ${RENDER_GL:-none}"
  echo "cpu: ${cpu:-unknown}"
  echo "isa: ${isa% }"
}
host_fp="$(host_fingerprint)"

# Sorted so a line order change is not a renderer change.
scenario_fingerprint() {
  local log="$1" gl rast
  gl=$(sed -n 's/^INFO: *> Version: *//p' "$log" | head -n 1)
  rast=$(sed -n 's/^INFO: *> Renderer: *//p' "$log" | head -n 1)
  { printf '%s\n' "$host_fp"
    echo "gl: ${gl:-unknown}"
    echo "rasteriser: ${rast:-unknown}"
  } | LC_ALL=C sort
}

# Every renderer the file lists, one fingerprint each, its lines sorted.
# The file holds one block per renderer, blocks apart by a blank line; a
# file written before there could be two holds one block, and reads the
# same as it always did.
#
# A line is read without a trailing `\r` or trailing whitespace, and a
# line of whitespace alone separates blocks, so a file saved with CRLF or
# a stray space still lists its renderers. Without that, two blocks fuse
# into one that matches no renderer, and every run falls to the fallback
# and stays green, which is the change the gate exists to catch
# (burl-support's break pass on 301d8617). For the same reason a block
# that does not hold each line a fingerprint holds exactly once (a comment
# in place of the blank line fuses two blocks, so each line appears
# twice) is refused, naming the block. A block listed twice is kept once.
recorded_fps=()

# Whether a fingerprint is one of the file's.
is_recorded() {
  local r
  for r in "${recorded_fps[@]}"; do
    if [ "$1" = "$r" ]; then return 0; fi
  done
  return 1
}

# The keys a fingerprint holds, one per line, read off one rather than
# listed here, so a new line in the fingerprint is required here too.
fp_keys="$(scenario_fingerprint /dev/null | sed 's/:.*//' | LC_ALL=C sort)"
add_recorded() {
  local fp keys
  fp="$(printf '%s' "$1" | LC_ALL=C sort)"
  keys="$(printf '%s\n' "$fp" | sed 's/:.*//' | LC_ALL=C sort)"
  if [ "$keys" != "$fp_keys" ]; then
    echo "FAIL: $RENDERER_FILE: renderer block $2 does not hold each of the lines" \
      "$(printf '%s' "$fp_keys" | tr '\n' ' ') exactly once, so it cannot match any renderer:"
    printf '%s\n' "$fp" | sed 's/^/    /'
    exit 1
  fi
  if ! is_recorded "$fp"; then recorded_fps+=("$fp"); fi
}
if [ -n "${RENDERER_FILE:-}" ] && [ -f "$RENDERER_FILE" ]; then
  block=""
  nblock=0
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"
    line="${line%"${line##*[![:space:]]}"}"
    case "$line" in
      '#'*) ;;
      '')
        if [ -n "$block" ]; then nblock=$((nblock + 1)); add_recorded "$block" "$nblock"; fi
        block="" ;;
      *) block+="$line"$'\n' ;;
    esac
  done <"$RENDERER_FILE"
  if [ -n "$block" ]; then nblock=$((nblock + 1)); add_recorded "$block" "$nblock"; fi
  unset block line nblock
fi

# A recording on a renderer the file does not list would add it unmeasured,
# which is how a CPU nobody had compared came to be trusted at FUZZ=0.
# So it is refused, before a frame is drawn, on the lines known now (pin,
# cpu, isa); `first_fp` is checked again at the end for gl and
# rasteriser, which only a drawn frame can say. A file that lists
# nothing is a first recording, and is let through.
add_renderer_refusal() {
  echo "FAIL: this recording's renderer is not one $RENDERER_FILE lists, so it would add it unmeasured."
  echo "      Render the corpus on it with FUZZ=0 in the environment; if every scenario passes,"
  echo "      add its block to the file by hand. ADD_RENDERER=1 lets a local recording add it,"
  echo "      for whoever is about to make that measurement. This renderer reads:"
}
if [ "$UPDATE_GOLDEN" = "1" ] && [ "${ADD_RENDERER:-0}" != 1 ] \
   && [ "${#recorded_fps[@]}" -gt 0 ]; then
  host_listed=0
  for r in "${recorded_fps[@]}"; do
    # Every one of this host's lines is a line of the block.
    if [ -z "$(LC_ALL=C comm -23 <(printf '%s\n' "$host_fp" | LC_ALL=C sort) \
                 <(printf '%s\n' "$r" | grep -E '^(pin|cpu|isa):' | LC_ALL=C sort))" ]; then
      host_listed=1
    fi
  done
  if [ "$host_listed" = 0 ]; then
    add_renderer_refusal
    printf '%s\n' "$host_fp" | sed 's/^/    /'
    exit 1
  fi
  unset host_listed r
fi

gate_fuzz=""        # the FUZZ this scenario is compared at
gate_last=""        # the last gate announced, so a change is announced
gate_exact=0        # scenarios compared at 0 because the renderer matched
gate_loose=0        # scenarios compared at the fallback
first_fp=""         # the first scenario's renderer, for a recording

# Sets gate_fuzz for one scenario and announces any change of gate.
decide_gate() {
  local fp="$1" why
  if [ -n "$gate_fixed" ]; then
    gate_fuzz="$gate_fixed"
    why="FUZZ=$gate_fixed from the environment; the renderer gate is not consulted"
  elif [ "${#recorded_fps[@]}" -eq 0 ]; then
    gate_fuzz="$GATE_FALLBACK_FUZZ"
    why="no recorded renderer (${RENDERER_FILE:-RENDERER_FILE unset}), so these goldens cannot be reproduced exactly"
  elif is_recorded "$fp"; then
    gate_fuzz=0
    why="this renderer is one of the ${#recorded_fps[@]} the goldens were recorded on"
  else
    gate_fuzz="$GATE_FALLBACK_FUZZ"
    why="this renderer is none of the ${#recorded_fps[@]} the goldens were recorded on"
  fi
  if [ "$gate_fuzz" = 0 ] && [ -z "$gate_fixed" ]; then
    gate_exact=$((gate_exact + 1))
  else
    gate_loose=$((gate_loose + 1))
  fi
  if [ "$gate_fuzz|$why" != "$gate_last" ]; then
    gate_last="$gate_fuzz|$why"
    echo "GATE FUZZ=$gate_fuzz from $name on: $why"
    if [ "${#recorded_fps[@]}" -gt 0 ] && ! is_recorded "$fp" && [ -z "$gate_fixed" ]; then
      local k=0 r
      for r in "${recorded_fps[@]}"; do
        k=$((k + 1))
        if [ "${#recorded_fps[@]}" -gt 1 ]; then echo "  against recorded renderer $k of ${#recorded_fps[@]}:"; fi
        diff <(printf '%s\n' "$r") <(printf '%s\n' "$fp") \
          | sed -n 's/^< /    recorded: /p; s/^> /    this run: /p'
      done
    fi
  fi
}

# Refused here rather than inside the loop, on the same grounds as the
# `REGION_DRAWN_CHECK` guard near the bottom of this file: a caller that
# forgets it should get one sentence naming the variable, not 391
# scenarios reporting "could not compare against golden". That is what
# unsetting it actually looks like, and it reads like a corpus-wide
# geometry problem rather than a missing path.
if [ -z "${DIFF_PIXELS:-}" ]; then
  echo "FAIL: DIFF_PIXELS is required -- it is what counts the pixels a" \
    "golden differs by, and the count is the verdict (#513)"
  exit 1
fi

# A recording stores each golden through the one oxipng command line
# (plan 1716, GOLDZIP-1), so a caller that forgets the script is refused
# here, before any scenario runs, not after 400 frames were written raw.
if [ "$UPDATE_GOLDEN" = "1" ] && [ -z "${GOLDEN_COMPRESS:-}" ]; then
  echo "FAIL: GOLDEN_COMPRESS is required when recording -- every golden is" \
    "stored recompressed, and a raw one would fail the golden-compressed check"
  exit 1
fi

mkdir -p "$OUT_DIR"
[ "$UPDATE_GOLDEN" = "1" ] && mkdir -p "$GOLDEN_DIR"

# Every burl-ui is launched from its scenario's own directory (see the
# launch below), so the two paths it is handed that a caller may spell
# relative are made absolute here, while they still mean what the
# caller meant. A bare `BURL_UI` with no slash is a PATH lookup and is
# left alone: `clean_env` passes the same PATH.
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
case "$BURL_UI" in
  /*) ;;
  */*) BURL_UI="$PWD/$BURL_UI" ;;
esac

# A scenario deleted, renamed or commented out of `$SCENARIOS` leaves its
# PNG, manifest and log in a reused output directory, and the region
# sweep would read that manifest as a frame this run drew. So before the
# loop, every `*.png`, `*.json` and `*.log` whose name is not a listed
# scenario goes, stale `<name>.diff.png` images included. Only in a
# directory marked by `$out_stamp` as this harness's own: OUT_DIR is the
# caller's argument (`just render <dir>`), and pictures already in a
# folder of theirs are not the harness's to delete. The stamp goes only
# on a directory with nothing in it at all, dotfiles included: a folder
# holding only a `.hidden` or a `.DS_Store` is still somebody's. A folder
# that already holds anything is never stamped and never pruned, however
# many runs land in it, so a picture saved there later is safe too
# (harness-selftest.sh's `foreign`, `othersonly` and `dotonly` cases run
# twice).
out_stamp="$OUT_DIR/.burl-render-out"
if [ "$HARNESS_STAGE" = worker ] \
   || { [ "$HARNESS_STAGE" = sweep ] && [ "${SWEEP_PRUNE_ONLY:-0}" != 1 ]; }; then
  # parallel.sh runs this pruning once, over the whole list, before any
  # worker starts. Not in a worker, whose share does not list the
  # others' scenarios, and not in the closing sweep, which would delete
  # the `<name>.diff.png` of every scenario that just failed.
  :
else
out_is_empty=1
for out_file in "$OUT_DIR"/* "$OUT_DIR"/.*; do
  case "${out_file##*/}" in .|..) continue ;; esac
  { [ -e "$out_file" ] || [ -L "$out_file" ]; } && { out_is_empty=0; break; }
done
if [ ! -f "$out_stamp" ]; then
  if [ "$out_is_empty" = 1 ]; then
    : >"$out_stamp"
  else
    echo "note: $OUT_DIR was not empty when first used and has no $out_stamp, so outputs of scenarios no longer listed are not cleared from it" >&2
  fi
elif [ -r "$SCENARIOS" ]; then
  listed_names=$'\n'
  while IFS=$'\t' read -r listed_name _ || [ -n "${listed_name:-}" ]; do
    case "$listed_name" in ''|'#'*) continue ;; esac
    listed_names="$listed_names$listed_name"$'\n'
  done <"$SCENARIOS"
  for out_file in "$OUT_DIR"/*.png "$OUT_DIR"/*.json "$OUT_DIR"/*.log; do
    [ -f "$out_file" ] || continue
    out_stem="${out_file##*/}"
    out_stem="${out_stem%.*}"
    case "$listed_names" in
      *$'\n'"$out_stem"$'\n'*) ;;
      *) rm -f "$out_file" ;;
    esac
  done
fi
fi
if [ "$HARNESS_STAGE" = sweep ] && [ "${SWEEP_PRUNE_ONLY:-0}" = 1 ]; then
  exit 0
fi

failed=0
ran=0
# Every scenario line read, refused ones included, so parallel.sh can
# check that the shares add up to the whole list.
listed=0
# A sweep renders nothing: it reads an empty list, then takes the
# workers' counts below.
scenario_input="$SCENARIOS"
[ "$HARNESS_STAGE" = sweep ] && scenario_input=/dev/null

# Every scenario gets two fresh directories under $TMPDIR: one holding
# only its database (the file browser lists that directory, so nothing
# else may live there) and one for the rest -- settings, shader trust,
# the image fixtures, the rules checker's PPM. Both are removed before
# the next scenario starts and on any exit, and the run refuses at the
# end if one survived. Ticket #555: ten `mktemp -d` per scenario with
# no cleanup leaked ~2000 directories per pass outside the nix sandbox
# (inside it /build is discarded, which is why nothing noticed) and
# filled the shared box.
# ## One environment for everything this harness runs
#
# burl-ui AND the instruments that judge it -- magick, render-rules and
# diff-pixels.sh -- run under `env -i` with only what `clean_env` names
# (Open, 2026-09-26). It is an allowlist, not a denylist: the previous
# version unset `XDG_*` for burl-ui alone, so a local run still handed
# every other host variable (FONTCONFIG_FILE, MAGICK_*, LANG, LC_*, ...)
# to the app, and ALL of them to the instruments.
#
# What the sandbox actually has, measured by dumping `env` from inside
# `checks.burl-ui-render` (2026-09-26), not recalled: PATH; HOME and
# TMPDIR, both /build; TZ=UTC; TERM; no LANG and no LC_* at all; the
# preamble's DISPLAY, LD_LIBRARY_PATH (mesa), LIBGL_DRIVERS_PATH and
# LIBGL_ALWAYS_SOFTWARE; XDG_DATA_DIRS from the inputs' setup hooks;
# then nix bookkeeping (NIX_*, the stdenv attributes) and this script's
# own inputs. So the allowlist is PATH, TMPDIR, TZ pinned to the
# sandbox's UTC rather than passed through, the four GL variables and
# XAUTHORITY when they are set (XAUTHORITY is for `BURL_RENDER_HOST_GL`
# on a real display: absent in the sandbox, and not measured here), and
# a HOME each caller chooses. Nothing else reaches any of them, in the
# sandbox or out, and LANG, LC_* and XDG_* are dropped rather than
# pointed anywhere.
clean_env=(PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" TZ=UTC)
for v in DISPLAY XAUTHORITY LD_LIBRARY_PATH LIBGL_DRIVERS_PATH LIBGL_ALWAYS_SOFTWARE; do
  [ -n "${!v:-}" ] && clean_env+=("$v=${!v}")
done
scenario_tmp=""
demo_tmp=""
instrument_home=""
agent_pid=""
tmp_created=()
cleanup_scenario() {
  if [ -n "${agent_pid:-}" ]; then kill "$agent_pid" 2>/dev/null; wait "$agent_pid" 2>/dev/null; fi
  agent_pid=""
  [ -n "${scenario_tmp:-}" ] && rm -rf "$scenario_tmp"
  [ -n "${demo_tmp:-}" ] && rm -rf "$demo_tmp"
  scenario_tmp=""
  demo_tmp=""
}
# Installed before the first `mktemp`, and with the signals CAUGHT rather
# than left fatal (plan 283, lane-harnessclean). A fatal TERM ends bash
# from inside its EXIT trap if a second one lands there, and this script
# gets two whenever it is stopped from above: GNU `timeout` signals the
# whole group, and verify-render's handler hands the TERM on as well. The
# leak that made was this file's own: burl-harness-home and the scenario's
# two directories, in 17 of 27 cut runs. Caught, the first signal ignores
# the rest and the EXIT trap runs from an ordinary `exit`.
trap 'cleanup_scenario; if [ -n "$instrument_home" ]; then rm -rf "$instrument_home"; fi' EXIT
harness_signal() { trap "" TERM INT HUP; exit "$1"; }
trap 'harness_signal 143' TERM
trap 'harness_signal 130' INT
trap 'harness_signal 129' HUP

# The instruments' HOME: empty, private, gone at exit. Not the person's
# (magick reads ~/.config/ImageMagick), and not `$OUT_DIR`, which in the
# sandbox is the store output.
instrument_home="$(mktemp -d "${TMPDIR:-/tmp}/burl-harness-home.XXXXXX")"
clean() { env -i "${clean_env[@]}" HOME="$instrument_home" "$@"; }

# The rules checker writes its own verdict -- `N rule(s) passed`, or a
# `RULE FAIL:` line each -- and it has to run long before this script
# knows what the scenario's headline says: the `ok` line quotes a pixel
# count that only exists after the golden comparison, several steps
# later. Left to inherit stdout it therefore lands *above* the name it
# belongs to, i.e. under the previous scenario's, for passes as well as
# failures. So its output is captured here and flushed once the headline
# has been printed; every branch that reports a verdict calls this before
# moving on. (Reading the misattributed version costs real time: it is
# self-consistent, and `grep -A $name` hands you the next scenario's
# rules.)
# #464(b): the coordinate steps a scenario's script drives, as written,
# space-separated. A click aimed by pixel that lands on something else
# after a layout move does not fail as a miss; it fails as content
# (`tasks-hidden` read `completed_tasks: expected "hidden", got "shown"`,
# which looks like re-flow), and the obvious response, updating the rule,
# records the broken gesture as correct. Named beside the failure, the
# coordinate is the first thing read, whether the failure is a rule or
# the pixels alone (burl-fb's ruling on 7d0feeda: a moved click shows as
# pixels as often as as content).
#
# Which steps count is a list, not a shape: every step in
# `app_script.cr`'s grammar whose arguments include a position on the
# screen, enumerated from its `starts_with?` arms (burl-ff on 7d0feeda
# found `split-drag:x`, one coordinate, missed by the first version's
# two-integer pattern). Steps that take a row (`remark-*:`, `line-hover:`,
# `annotate:`, `remote-*:`), a width (`context-split-drag:w`), a time
# (`tree-release:after`, `wait:`), a path or text are not positions. A
# new positional step belongs on this list.
COORDINATE_STEPS=" add-cursor calendar-wheel click context-wheel decorate-pointer divider-gesture drag drag-hover guidance-wheel matrix-drag matrix-drag-hover matrix-wheel pointer read-select right-click select split-drag tree-move tree-press "
coordinate_steps() {
  local steps step out=""
  IFS=, read -ra steps <<<"$1"
  for step in "${steps[@]}"; do
    [[ "$step" == *:* ]] || continue
    if [[ "$COORDINATE_STEPS" == *" ${step%%:*} "* ]]; then
      out+="${out:+ }$step"
    fi
  done
  printf '%s' "$out"
}
say_coordinate_steps() {
  local coords
  coords="$(coordinate_steps "$1")"
  if [ -n "$coords" ]; then
    echo "    this scenario drives $coords -- a click that lands elsewhere fails as content (#464)"
  fi
}

rules_out=""
flush_rules() {
  if [ -n "$rules_out" ]; then
    printf '%s\n' "$rules_out"
    rules_out=""
  fi
}

# Third column, optional: how many frames to draw before capturing
# (BURL_UI_SCREENSHOT_FRAMES). Almost every scenario leaves the view
# static, so the default is fine and the column is omitted -- it exists
# for the handful whose whole point is a state the app passes *through*,
# where "four frames later" is already past it.
#
# Fourth column, optional: the window size, WIDTHxHEIGHT (#191, #256).
# Empty means `HARNESS_WINDOW` above, which is what every scenario but
# the 500x300 and 1000x700 ones wants -- and 500x300 is `ui.cr`'s stated
# minimum, i.e. the smallest window a person can actually put burl in and
# the one every floating panel's height budget is written against. Reaching this column
# means writing the frames column explicitly (`4`, its default), because
# these are positional; that is ugly, and it is still better than a
# second file to look a scenario's options up in.
while IFS=$'\t' read -r name script frames window || [ -n "${name:-}" ]; do
  cleanup_scenario
  # Skip comments and blanks.
  case "$name" in ''|'#'*) continue ;; esac
  listed=$((listed + 1))
  actual="$OUT_DIR/$name.png"
  manifest="$OUT_DIR/$name.json"

  # `<name>.diff.png` is where a failing scenario's diff image goes, so a
  # scenario named `x.diff` would take scenario `x`'s diff as its own
  # frame: the delete below would remove it, and the render would
  # overwrite it. So the name is refused ahead of that delete, which
  # leaves `x.diff.png` alone and still clears the refused name's own
  # manifest and log for the region sweep.
  case "$name" in
    *.diff)
      rm -f "$manifest" "$OUT_DIR/$name.log"
      echo "FAIL $name: a scenario name may not end in .diff, because $name.png is where scenario ${name%.diff}'s diff image goes"
      failed=$((failed + 1))
      continue
      ;;
  esac

  # #422: last run's outputs go first, ahead of every refusal below. The
  # checks after the render read `$actual` and `$manifest` by name and
  # accept any nonempty file, so in a reused output directory a capture
  # that did not happen would pass on the previous run's picture. A
  # refused scenario must leave nothing either: the region sweep reads
  # every `*.json` in `$OUT_DIR`, and would count an old manifest as a
  # frame this run drew (harness-selftest.sh plants stale outputs ahead
  # of each refusing case).
  rm -f "$actual" "$manifest" "$OUT_DIR/$name.log"

  rules_out=""
  # Guard against a scenarios file edited to use spaces instead of a tab,
  # which would otherwise silently produce a scenario named "foo bar" with
  # an empty script and a confusing failure.
  if [ -z "${script:-}" ]; then
    echo "FAIL $name: no script column (is the separator a real tab?)"
    failed=$((failed + 1))
    continue
  fi
  [ "$script" = "-" ] && script=""

  ran=$((ran + 1))
  golden="$GOLDEN_DIR/$name.png"

  # #424: a scenario with no `.rules` is refused, not judged by the
  # invariants alone. `rules.cr` reads the file only if it exists, so
  # without this a scenario nobody wrote rules for passed, and
  # `update-render-golden` recorded it. The census (`census.sh`) says the
  # same thing for the whole corpus, but only `just goldens`/`just
  # render` and `checks.burl-render-census` run it; `nix run
  # .#verify-render` and `.#update-render-golden` reach here directly.
  # Refused before anything is rendered, because nothing that follows
  # could be trusted without it.
  if [ -n "${EXPECT_DIR:-}" ] && [ ! -f "$EXPECT_DIR/$name.rules" ]; then
    echo "FAIL $name: no .rules at $EXPECT_DIR/$name.rules"
    failed=$((failed + 1))
    continue
  fi

  # A fresh .burl per scenario: the seeded demo tree is the fixture, and
  # sharing one file between scenarios would let an earlier scenario's
  # writes leak into a later one's render.
  demo_tmp="$(mktemp -d)"
  scenario_tmp="$(mktemp -d)"
  tmp_created+=("$demo_tmp" "$scenario_tmp")
  demo="$demo_tmp/scenario.burl"

  # #107: the two temp-path shapes that reach a shipped artefact, taken
  # out as they are written rather than left for `nix build --rebuild`
  # to find. One is this scenario's own `mktemp -d` above, which the
  # file browser records as its `"directory"` in eleven manifests; the
  # other is `File.tempname`'s attachment directory, quoted by the
  # xdg-open failure that `attachment-opened` exists to photograph.
  #
  # The first is scrubbed by its literal value -- this script created
  # it, so there is nothing to pattern-match and nothing to miss. Only
  # the second needs a shape, and `tempdir-check.sh` at the bottom is
  # what stops a third shape being found by somebody else.
  demo_tmp_re="$(printf '%s' "$demo_tmp" | sed 's/[.[\*^$\/]/\\&/g')"
  # `Settings#save` names its path on stderr when it is refused, and the
  # settings file lives under this scenario's own `mktemp -d` (#107, plan 285
  # SETTINGSATOMIC (4): settings-save-refused is the first scenario to refuse).
  scenario_tmp_re="$(printf '%s' "$scenario_tmp" | sed 's/[.[\*^$\/]/\\&/g')"

  # Likewise a fresh (nonexistent) settings file per scenario -- without
  # this, `Burl::UI::Settings` falls back to whatever real XDG config the
  # machine running the harness happens to have (Settings.default_path
  # only isolates when BURL_UI_SETTINGS is set), so a developer who had
  # bumped their own font size would silently bake it into every golden.
  settings="$scenario_tmp/settings.json"

  # And a fresh (nonexistent) shader-trust store, for the same reason
  # one step further: `Burl::UI::ShaderTrust` records which `.burl`
  # files the user has agreed to run GLSL from (ADR-0023 §5, ticket
  # #124), it defaults to the real XDG config directory exactly the way
  # `Settings` does, and a scenario dispatching `trust-shaders` would
  # otherwise write a trust record into the config of whoever ran the
  # harness. That direction of leak is worse than the font-size one:
  # this is the file that decides whether somebody else's shaders run.
  #
  # It reads the other way too. Every scenario's `.burl` is a freshly
  # created demo seed at a temp path nothing could have trusted, so the
  # store being empty is already the answer -- but relying on that
  # would make the isolation a property of the fixture rather than of
  # the harness.
  shader_trust="$scenario_tmp/shader_trust.json"

  # #137: the third shader variable, on the other two's terms. Unset, the
  # log went to `$HOME/.local/state/burl` -- and HOME here is `$demo_tmp`,
  # the directory the file browser lists, which is to hold only the
  # scenario's database.
  shader_log="$scenario_tmp/shader-failures.log"

  # #543's external-write hook, per scenario and by name, the way
  # `expect/<name>.rules` already is -- `external/<name>.write` holds one
  # `frame:<n>:<sql>` line and the app runs it, once, through its own
  # `Burl::Database`.
  #
  # This is the only way a scenario can witness `#detect_external_change!`
  # at all. `BURL_UI_SCRIPT` dispatches the app's *own* verbs, and every
  # in-app path refreshes these surfaces itself, so a scripted write
  # proves nothing about the branch that four tickets depend on (#129,
  # #338, #252, #507).
  #
  # **Absence fails closed**, which is why this is a plain `if` and not
  # #205's refusal: a scenario whose file is missing or misnamed simply
  # gets no external write, so the rule waiting on its effect goes red
  # and names what it did not see. The hazard #205 exists for is the
  # opposite one -- a missing file that makes a check *pass*.
  external_write=""
  if [ -n "${EXTERNAL_DIR:-}" ] && [ -f "$EXTERNAL_DIR/$name.write" ]; then
    external_write="$(cat "$EXTERNAL_DIR/$name.write")"
  fi

  # Open 360's lock hook, beside the write hook because it is the same
  # kind of thing: a second party the app did not start. `external/
  # <name>.hold` holds `frame:<n>` or `never`, and burl-ui takes the
  # file's write lock on a raw connection of its own before it opens the
  # file (`Burl::UI::HoldLock`). Absence fails closed for the neighbour's
  # reason: no lock, an ordinary writable window, and the rules waiting
  # on `read-only` go red.
  hold_lock=""
  if [ -n "${EXTERNAL_DIR:-}" ] && [ -f "$EXTERNAL_DIR/$name.hold" ]; then
    hold_lock="$(cat "$EXTERNAL_DIR/$name.hold")"
  fi

  # Plan 2623 slice 4 (frame q4-3): `external/<name>.queue` is what a close
  # left in the queue file beside the notebook, one `rename:<title>:<new
  # title>` or (slice 5a) `action:<verb>:<file>` per line. burl-ui writes
  # it through `Burl::WriteQueue` before the window attaches its queue
  # (`ScenarioSeed`), so the file's header names this notebook, whose id
  # is minted when it is made and cannot be known here. Absent, the open
  # finds no queue file, and the rules waiting on the line it adds go red.
  seed_queue=""
  if [ -n "${EXTERNAL_DIR:-}" ] && [ -f "$EXTERNAL_DIR/$name.queue" ]; then
    seed_queue="$(cat "$EXTERNAL_DIR/$name.queue")"
  fi

  # The untitled launch (plan 285, BUG UNTITLEDHARNESS), beside the hold
  # because it is the same kind of thing: how the app is started, not
  # what it is asked to do. `external/<name>.untitled` launches burl-ui
  # with no `.burl` argument, so `ui.cr` opens
  # `Database.in_memory(App.untitled_path)`: `untitled.burl` in the
  # directory burl-ui started in, which is this scenario's own
  # `$demo_tmp` (the launch below). An empty file launches into an empty
  # directory. A non-empty one is copied there first as `untitled.burl`:
  # a file the session did not write, sitting at its path (A4). It need
  # not be a notebook, because the session never opens it.
  #
  # Absence fails closed: the scenario gets the seeded fixture, and the
  # rules waiting on `no file - in-memory` go red.
  untitled=0
  if [ -n "${EXTERNAL_DIR:-}" ] && [ -f "$EXTERNAL_DIR/$name.untitled" ]; then
    untitled=1
    if [ -s "$EXTERNAL_DIR/$name.untitled" ]; then
      cp "$EXTERNAL_DIR/$name.untitled" "$demo_tmp/untitled.burl"
    fi
  fi

  # Plan 411 ID1-ROOT's two fixtures, beside the launch hooks because they
  # are the same kind of thing: the machine the app starts on.
  # `external/<name>.ssh/` becomes this scenario's `~/.ssh` (HOME is
  # `$demo_tmp`), so the identity walkthrough lists keys that are the same
  # on every machine; it holds public halves and stand-ins for private keys: a
  # stand-in is an OpenSSH container that says it has a passphrase and holds
  # no key (REVIEW 1692), so burl reads it as one it cannot sign from. The
  # one exception is a throwaway key made for `identity-*-key-file` and
  # used for nothing else, which is how a frame shows a key that signs from
  # its file. `external/<name>.identity` becomes identity.json in the
  # config directory burl resolves under this HOME, with `@HOME@` replaced
  # by `$demo_tmp`, the one path a fixture cannot know. No agent reaches the
  # app (`clean_env` has no SSH_AUTH_SOCK), so every key reads as not in
  # ssh-agent. Absence fails closed: no keys and identity off, and the
  # rules waiting on them go red.
  if [ -n "${EXTERNAL_DIR:-}" ] && [ -d "$EXTERNAL_DIR/$name.ssh" ]; then
    cp -r "$EXTERNAL_DIR/$name.ssh" "$demo_tmp/.ssh"
    chmod 700 "$demo_tmp/.ssh"
    # The files arrive as the checkout or the nix store holds them, which
    # anyone can read; burl does not use a private key like that. Narrow
    # them to their owner, as ssh-keygen leaves a key.
    # `<name>.ssh-wide` (empty) keeps them as they came, for the one frame
    # that shows what burl says about a key file others can read.
    [ -f "$EXTERNAL_DIR/$name.ssh-wide" ] || chmod -R go-rwx "$demo_tmp/.ssh"
  fi
  if [ -n "${EXTERNAL_DIR:-}" ] && [ -f "$EXTERNAL_DIR/$name.identity" ]; then
    mkdir -p "$demo_tmp/.config/burl"
    sed "s#@HOME@#$demo_tmp#g" "$EXTERNAL_DIR/$name.identity" > "$demo_tmp/.config/burl/identity.json"
  fi
  # Plan 430 RECIPE-TIMERS T2. `external/<name>.recipe-timer-checks` becomes
  # the timer's last-check file (`@HOME@` is this scenario's home, so a key
  # can name `@HOME@/scenario.burl`), and `external/<name>.recipe-timer`
  # names the stand-in burl-ui uses for the computer's timer: `installs`,
  # the default, or `no-session`. No scenario reaches systemd or launchd.
  # A render is no burl install, so it names the burl-backend the timer
  # would run, as the spec does: burl-ui runs from the nix store here, with
  # no nix profile, and would otherwise not be allowed to turn it on (T3).
  recipe_timer=installs
  # `external/<name>.recipe-timer-program` names another program; an empty
  # one names none, so burl-ui looks for one itself, as an install does, and
  # a render (the nix store, no nix profile) shows the refusal a person sees.
  recipe_timer_program=/opt/burl/bin/burl-backend
  if [ -n "${EXTERNAL_DIR:-}" ] && [ -f "$EXTERNAL_DIR/$name.recipe-timer-program" ]; then
    recipe_timer_program="$(cat "$EXTERNAL_DIR/$name.recipe-timer-program")"
  fi
  if [ -n "${EXTERNAL_DIR:-}" ] && [ -f "$EXTERNAL_DIR/$name.recipe-timer-checks" ]; then
    mkdir -p "$demo_tmp/.local/state/burl"
    sed "s#@HOME@#$demo_tmp#g" "$EXTERNAL_DIR/$name.recipe-timer-checks" > "$demo_tmp/.local/state/burl/recipe-timer-checks.json"
  fi
  if [ -n "${EXTERNAL_DIR:-}" ] && [ -f "$EXTERNAL_DIR/$name.recipe-timer" ]; then
    recipe_timer="$(cat "$EXTERNAL_DIR/$name.recipe-timer")"
  fi
  # Plan 430 RECIPE-TIMERS T4. `external/<name>.recipe-timer-list` becomes the
  # timer's list of notebooks (`@HOME@` as above), as `timer on` or
  # home-manager's services.burl-recipes writes it; with `"set_by":
  # "home-manager"` it is the declared timer.
  if [ -n "${EXTERNAL_DIR:-}" ] && [ -f "$EXTERNAL_DIR/$name.recipe-timer-list" ]; then
    mkdir -p "$demo_tmp/.config/burl"
    sed "s#@HOME@#$demo_tmp#g" "$EXTERNAL_DIR/$name.recipe-timer-list" > "$demo_tmp/.config/burl/recipe-timer.json"
  fi
  # `external/<name>.agent` (empty) is the one scenario kind that signs:
  # a throwaway ssh-agent on a socket in `$demo_tmp`, holding a key made
  # here for this run, and identity.json turned on for it. The key differs
  # every run and no pixel draws it, so the golden does not move with it.
  # SSH_AUTH_SOCK reaches the app only here; every other scenario still
  # has none, which identity-save-refused's "not in ssh-agent" needs.
  agent_env=()
  if [ -n "${EXTERNAL_DIR:-}" ] && [ -f "$EXTERNAL_DIR/$name.agent" ]; then
    mkdir -p "$demo_tmp/.ssh" "$demo_tmp/.config/burl"
    chmod 700 "$demo_tmp/.ssh"
    agent_sock="$demo_tmp/agent.sock"
    env -i PATH="$PATH" HOME="$demo_tmp" ssh-keygen -q -t ed25519 -N "" -C render -f "$demo_tmp/.ssh/burl_ed25519"
    env -i PATH="$PATH" HOME="$demo_tmp" ssh-agent -D -a "$agent_sock" >/dev/null 2>&1 &
    agent_pid=$!
    for _ in $(seq 100); do [ -S "$agent_sock" ] && break; sleep 0.05; done
    env -i PATH="$PATH" HOME="$demo_tmp" SSH_AUTH_SOCK="$agent_sock" ssh-add -q "$demo_tmp/.ssh/burl_ed25519"
    fingerprint="$(ssh-keygen -lf "$demo_tmp/.ssh/burl_ed25519.pub" | awk '{print $2}')"
    public_key="$(awk '{print $2}' "$demo_tmp/.ssh/burl_ed25519.pub" | base64 -d | tail -c 32 | base64)"
    printf '{"global":{"fingerprint":"%s","public_key":"%s","name":"lenovo","key_path":"%s"},"pins":{}}\n' \
      "$fingerprint" "$public_key" "$demo_tmp/.ssh/burl_ed25519" > "$demo_tmp/.config/burl/identity.json"
    agent_env=(SSH_AUTH_SOCK="$agent_sock")
  fi

  # #538's fixture seed, and the difference from the hook directly above
  # is the whole reason both exist. `seed/<name>.sql` is applied **before
  # `App.new`**, on the connection the app is built from, so a scenario's
  # script can act on what it creates -- `BURL_UI_SCRIPT` runs to
  # completion before frame 1, so anything an external write adds arrives
  # too late for every step of it.
  #
  # **Absence fails closed on its neighbour's terms**, which is why this
  # is a plain `if` rather than #205's refusal: a scenario whose seed is
  # missing or misnamed simply opens the ordinary demo fixture, and the
  # rules waiting on the seeded rows go red naming the rows they did not
  # see. #205's hazard is the opposite one -- a missing file that makes a
  # check *pass* -- and a seed cannot produce it, because nothing asserts
  # the absence of what a seed adds.
  seed_sql=""
  if [ -n "${SEED_DIR:-}" ] && [ -f "$SEED_DIR/$name.sql" ]; then
    seed_sql="$(cat "$SEED_DIR/$name.sql")"
  fi
  # The seed reaches burl-ui as one environment string, and Linux refuses
  # any single string over MAX_ARG_STRLEN (32 pages, 131072 bytes, counting
  # `BURL_UI_SEED_SQL=` and the terminating NUL) at `execve`. That failure
  # surfaced as "burl-ui exited nonzero" with nothing naming the seed, so
  # it is refused here by size, in bytes, before exec.
  seed_bytes="$(LC_ALL=C; echo "${#seed_sql}")"
  seed_limit=$((131072 - 18)) # `BURL_UI_SEED_SQL=` (17) and the NUL
  if [ "$seed_bytes" -gt "$seed_limit" ]; then
    # A seed of non-ASCII text is shorter in characters than in bytes,
    # and characters are what an editor counts, so the line gives both
    # when they differ. In the C locale they never differ, which is how
    # harness-selftest.sh's `mbseed` case sees that this ran in UTF-8.
    seed_size="$seed_bytes bytes"
    [ "${#seed_sql}" = "$seed_bytes" ] || seed_size="$seed_size (${#seed_sql} characters)"
    echo "FAIL $name: seed is $seed_size, over the $seed_limit an environment string can carry ($SEED_DIR/$name.sql)"
    failed=$((failed + 1))
    continue
  fi

  # The untitled launch opens no `$demo`, and the write, the hold and the
  # seed each act on `$demo` or on the app built from it. With no path
  # they would be dropped silently and the scenario would claim a state
  # it never set up, so the combination is refused, by the hook files'
  # presence rather than their content.
  if [ "$untitled" = "1" ]; then
    untitled_with=""
    [ -f "$EXTERNAL_DIR/$name.write" ] && untitled_with="$untitled_with $name.write"
    [ -f "$EXTERNAL_DIR/$name.hold" ] && untitled_with="$untitled_with $name.hold"
    [ -f "$EXTERNAL_DIR/$name.queue" ] && untitled_with="$untitled_with $name.queue"
    [ -n "${SEED_DIR:-}" ] && [ -f "$SEED_DIR/$name.sql" ] && untitled_with="$untitled_with $name.sql"
    if [ -n "$untitled_with" ]; then
      echo "FAIL $name: .untitled launches with no file, so it cannot be combined with:$untitled_with"
      failed=$((failed + 1))
      continue
    fi
  fi

  # A file to attach, for the one scenario whose script has to name a
  # real path on disk (`attach:`, D5). Everything else the harness hands
  # a scenario is a *fresh* temp path that no line in scenarios.tsv could
  # have been written to know, so the script gets a token instead and it
  # is substituted here -- which is also the only reason this
  # substitution exists at all, and why it is one token and not a
  # templating language.
  #
  # Exactly 2048 bytes, so the size the CONTEXT column reports back
  # (`2.0 KB`, via Footer.human_size) is a fixed number an expectation
  # file can assert rather than something that drifts with whatever text
  # happened to go in here. Written next to the .burl rather than into
  # the listing the file browser opens on, since no scenario navigates
  # to it -- the path is handed straight to `attach:`.
  #
  # Its *contents* are 2048 identical bytes and that is fine, unlike the
  # embedded fixture in demo_seed.cr which deliberately is not: nothing
  # asserted about this file depends on how well it compresses, because
  # what the column prints is `sqlar.sz`, the original size, which is the
  # whole point of sqlar storing it separately from `length(data)`.
  attach_fixture="$(dirname "$demo")/attach-me.txt"
  head -c 2048 /dev/zero | tr '\0' 'x' > "$attach_fixture"
  script="${script//%ATTACH%/$attach_fixture}"

  # The second token, and the one thing here that is *not* generated
  # (#87): a real 200x400 PNG, committed at
  # `ui/spec/render/fixtures/test-card.png` and handed in as
  # `IMAGE_FIXTURE`. An inline image makes a golden depend on decoded
  # pixels, so those pixels have to be the same bytes on every machine
  # and in every year -- which rules out generating one here the way the
  # 2048 x's above are generated, since that would pin three goldens to
  # whichever PNG encoder the toolchain happened to ship.
  #
  # Copied out of the nix store rather than attached from it directly,
  # so that the *filename* a note body writes
  # (`![...](test-card.png)`) is a name burl chose from a path rather
  # than one carrying a store hash. Deliberately small and synthetic --
  # flat colour bands -- which is what the ticket means by "a small
  # committed fixture is fine; a photo is not".
  #
  # Into a directory of its own, and **not** beside the `.burl` the way
  # `attach-me.txt` above is. The comment on that one says it is written
  # there "rather than into the listing the file browser opens on", and
  # that turns out to be wrong: `attach-browser-open` opens on exactly
  # that directory and lists everything in it, so a second file there
  # moved a committed golden by 235 pixels the first time this was
  # tried. `attach-me.txt` is in that golden and stays where it is; this
  # one has no business being in a picture about the file browser.
  if [ -n "${IMAGE_FIXTURE:-}" ]; then
    mkdir -p "$scenario_tmp/image"
    image_fixture="$scenario_tmp/image/test-card.png"
    cp "$IMAGE_FIXTURE" "$image_fixture"
    script="${script//%IMAGE%/$image_fixture}"
  fi

  # The third token, and the second committed PNG (#262): a 400x100
  # landscape banner, everything the paragraph above says about
  # `%IMAGE%` applying to it unchanged.
  #
  # It exists because the aspect ratio is the assertion. Which of the
  # two bounds decides a thumbnail's size is decided by the ratio
  # between them -- the line's width over the eight-row height cap, so
  # roughly 1.2:1 at the default divider and 2.2:1 with the tree pane
  # dragged to its narrowest -- and **an image squarer than that is
  # sized by the height cap**, coming out at the identical rectangle
  # whatever the width bound says. `test-card.png` is 1:2, which is
  # under it at every divider position, and so it cannot show a width
  # bound moving at all: that is exactly why #87's fixed 16px inset
  # survived that ticket's three scenarios. This one is 4:1, which is
  # over it at every divider position, and shows nothing else.
  #
  # A third of these should generalise the substitution rather than add
  # a fourth `%TOKEN%`. Two is still cheaper as two.
  if [ -n "${WIDE_FIXTURE:-}" ]; then
    mkdir -p "$scenario_tmp/wide"
    wide_fixture="$scenario_tmp/wide/wide-card.png"
    cp "$WIDE_FIXTURE" "$wide_fixture"
    script="${script//%WIDE%/$wide_fixture}"
  fi

  # `%FIXTURE:<file>%`: the generalisation the paragraph above asked for,
  # taken at the third fixture (plan 418's SVGs). `<file>` is committed
  # under `ui/spec/render/fixtures/` and handed in as `FIXTURE_DIR`, and
  # is copied into a directory of its own for `%IMAGE%`'s reasons, so the
  # name a note body writes is `<file>` itself. This script runs without
  # `set -e`, so a token naming no committed file fails the scenario by
  # name here rather than attaching a path that does not exist.
  #
  # `%FIXTURE:<dir>/<file>%` copies the committed folder `<dir>` WHOLE,
  # and stands for `<file>`'s path inside the copy (plan 418 slice 1b,
  # Paul's ruling (b): an SVG may only copy in pictures from its own
  # folder, so its pictures have to arrive beside it). The folder and the
  # file are each checked before anything is copied, so a scenario that
  # names either wrongly fails for that reason and never runs on half a
  # fixture. The copy is made writable: the store's read-only folders
  # would otherwise outlive the scenario's cleanup.
  if [ -n "${FIXTURE_DIR:-}" ]; then
    while [[ "$script" =~ %FIXTURE:([^%]+)% ]]; do
      fixture_name="${BASH_REMATCH[1]}"
      mkdir -p "$scenario_tmp/fixture"
      if [[ "$fixture_name" == */* ]]; then
        fixture_top="${fixture_name%%/*}"
        # The name is a pattern's text too: quoted where it is replaced, so a
        # `[` or a `*` in it is that character, never a glob (an unquoted `[`
        # looped here for ever, and a `*` replaced other tokens -- burl-ff).
        if [[ "$fixture_name" == /* ]]; then
          echo "FAIL $name: %FIXTURE:$fixture_name% may not start with /"
          failed=$((failed + 1))
          continue 2
        fi
        if [[ "/$fixture_name/" == */../* || "/$fixture_name/" == */./* ]]; then
          echo "FAIL $name: %FIXTURE:$fixture_name% may not name . or .."
          failed=$((failed + 1))
          continue 2
        fi
        if [ ! -d "$FIXTURE_DIR/$fixture_top" ]; then
          echo "FAIL $name: %FIXTURE:$fixture_name% names no folder $fixture_top in $FIXTURE_DIR"
          failed=$((failed + 1))
          continue 2
        fi
        if [ ! -f "$FIXTURE_DIR/$fixture_name" ]; then
          echo "FAIL $name: %FIXTURE:$fixture_name% names no file in $FIXTURE_DIR/$fixture_top"
          failed=$((failed + 1))
          continue 2
        fi
        if [ ! -d "$scenario_tmp/fixture/$fixture_top" ]; then
          if ! cp -R "$FIXTURE_DIR/$fixture_top" "$scenario_tmp/fixture/$fixture_top" ||
            ! chmod -R u+w "$scenario_tmp/fixture/$fixture_top"; then
            echo "FAIL $name: %FIXTURE:$fixture_name%: could not copy $fixture_top"
            failed=$((failed + 1))
            continue 2
          fi
        fi
        script="${script//"%FIXTURE:$fixture_name%"/$scenario_tmp/fixture/$fixture_name}"
        continue
      fi
      if ! cp "$FIXTURE_DIR/$fixture_name" "$scenario_tmp/fixture/$fixture_name"; then
        echo "FAIL $name: %FIXTURE:$fixture_name% names no file in $FIXTURE_DIR"
        failed=$((failed + 1))
        continue 2
      fi
      script="${script//"%FIXTURE:$fixture_name%"/$scenario_tmp/fixture/$fixture_name}"
    done
  fi

  # The `.burl` argument, or none for the untitled launch above. Every
  # scenario starts in its own `$demo_tmp`, so the one directory `ui.cr`
  # resolves against before its own chdir to the screenshot's directory
  # (`App.untitled_path`, for a launch with no path) is this scenario's
  # and nobody else's. Before that, every scenario started in the
  # harness's working directory.
  launch_args=("$demo")
  [ "$untitled" = "1" ] && launch_args=()

  # A pinned clock, for the same reason the settings file is isolated
  # above: the footer prints `saved HH:MM`, and a real wall clock in a
  # pixel-exact golden would make every committed image expire within
  # the minute. See App::CLOCK_OVERRIDE.
  # BURL_UI_TODAY is the same hazard one step worse (#178): the CONTEXT
  # column's date picker marks today and opens on today's month, so an
  # unpinned calendar golden would expire at midnight *and* be a
  # different picture every month. See App::TODAY_OVERRIDE. The date is
  # a **Sunday** inside the demo fixture's own August, so the pinned
  # grid shows spill at both ends. (It said Thursday until #374, which
  # is wrong: 2026-08-23 is a Sunday, and August 2026 starts on a
  # Saturday. Nothing depended on the word -- the spill claim beside it
  # is true either way -- but #374's calendar view reads the same
  # variable and lays a whole month out from it, so the day of the week
  # is now load-bearing prose.)
  # BURL_UI_NO_LAUNCH: a scripted click on an `http` URL in a note body
  # reaches the real `Platform.open_url` (ticket #156). In the sandbox
  # that finds no `xdg-open` and does nothing; on a developer's machine
  # running `nix run .#verify-render` it would open a browser tab per
  # scenario. See ui/src/ui.cr for why the *launcher* is stubbed and the
  # gesture is not.
  # And a pinned calendar day, for the same reason one line down and one
  # axis over: ticking a task stamps today's date into the note's *text*
  # (#176), so an `expect/*.rules` file asserting the write would expire
  # at midnight. The frame itself is unaffected either way -- the
  # todo.txt view draws no dates. See App::TODAY_OVERRIDE.
  # And the third clock, which is the one that was still real (#263):
  # BURL_UI_FRAME_TIME pins what `#update` believes a frame cost. The
  # two autosavers tick in real seconds off `Raylib.get_frame_time`, and
  # the footer draws their countdown -- `unsaved - autosave in 5s` -- so
  # a scenario that ends dirty photographs a digit that depends on how
  # busy the machine was. **80 scenarios end dirty**, counted off their
  # own manifests, not the two the ticket suspected: 68 draw
  # `5s` from the tail autosaver and 12 draw `2s` from the body one,
  # whose 1.5s debounce leaves only half a second of margin. The digit
  # is 8x11 pixels at the right edge of the footer.
  #
  # 1/60 is the frame rate the window asks for, so a capture banks the
  # same small elapsed time here that an idle machine banked before, and
  # no golden moves. See App::FRAME_TIME_OVERRIDE for why this is pinned
  # rather than disabled.
  #
  # And the fourth non-determinism, which had never reached a golden
  # until #378: **the device id**. `Burl::DeviceId.current` reads
  # `$XDG_CONFIG_HOME/burl/device_id` and *generates a fresh UUID* when
  # there is none -- which is every run inside the nix sandbox -- and
  # `Burl::SortKey` puts a hash of it in the last six characters of
  # every sort key the app writes. Nothing drew one, so nothing noticed:
  # `demo_seed.cr` had already pinned `DEMO_DEVICE_ID` so that the
  # *seeded* keys, and therefore the file size in every footer, are the
  # same bytes on every machine, and left the runtime ones alone.
  #
  # #378's conflict panel draws a note-scalar row's differing fields,
  # and a move differs in `parent` *and* `sort_key` -- so
  # `conflict-cycle-row` photographs a key the app generated, and it
  # came out 86 pixels different in the sandbox from what this machine
  # recorded. Pinned to the seed's own id rather than an arbitrary one:
  # a scenario is one device editing its own file, and giving the app a
  # different identity from the fixture it opens would be modelling a
  # second machine that is not there. That choice also takes the key
  # off the screen rather than merely pinning it: with one device,
  # `Notes#next_sort_key` under a childless new parent returns the very
  # key the seed wrote, so `sort_key` stops differing from base and
  # #360's narrowing drops it from the row's fields entirely.
  #
  # **A non-determinism nothing photographs is not absent, it is
  # unphotographed.** This one was live the whole time and invisible
  # only because no golden had ever drawn a generated sort key --
  # `demo_seed.cr` pinning the seeded keys and not the runtime ones
  # is a guard covering the case somebody thought of. So the list
  # of pinned variables below is not complete; it is the set that
  # has been caught. A scenario photographing something new can
  # expose another, and the symptom is a diff that reproduces
  # nowhere but the machine that recorded it.
  # `BURL_STABLE_ID_SEED` is the fifth pinned source and the newest
  # (#107). A note minted during a scenario gets a `stable_id` from
  # `UUID.v7`, which is time-ordered by design -- and three scenarios
  # create one through the link picker, so three manifests carried a
  # different id on every build and `nix build --rebuild` reported the
  # derivation as non-deterministic. The id is never drawn (#42 hides
  # it), so no golden ever moved and nothing but `--rebuild` complained.
  #
  # Seeded with `$name`, so the stream is distinct per scenario and
  # identical between two runs of the same one.
  #
  # `BURL_HOSTNAME` is the sixth (plan 411 ID1-ROOT): the identity
  # walkthrough fills the machine's name from it (`Burl::Attribution.host`),
  # and the sandbox's hostname is not this machine's. "lenovo", as the j1
  # frames draw it.
  #
  # The seventh is a file, not a variable (plan 279 S3, #449): the Serve
  # panel's running half draws `host <fingerprint>`, and
  # `Burl::Serve::HostKey.load` mints a key whenever the config dir has
  # none, which under this HOME is every run. So a fixed key is written
  # where it looks, as a device would have one, and the binary reads no
  # new variable for it. It is this fixture's key, used by nothing but a
  # scenario serving on loopback. Its fingerprint is
  # SHA256:wYod2nshfFPrQm1RfatsNJz4Yh03zk81lmPCFT1y69w. The code beside it
  # is not pinned at all: under BURL_UI_CLOCK the panel draws a
  # placeholder in its place, and Gate's real secret is never touched.
  #
  # `HOME` is this scenario's own directory (#520 S3), for two reasons.
  # The import picker draws a notebook's folder with the home directory
  # as `~`, and the only notebook a scenario has lives in `$demo_tmp`, a
  # fresh `mktemp -d` whose name no golden could match twice -- under
  # this HOME it draws as `~` on every run, in the sandbox and out. And
  # a local `just render` used to inherit the real HOME, so anything
  # burl-ui writes under an unset XDG_* landed in the person's own
  # config; now it lands beside the scenario and is removed with it.
  #
  # **And nothing else from this environment reaches it**: `env -i` with
  # `clean_env` (see its definition near the top), which is what the
  # sandbox measured. This used to be `env -u` over every `XDG_*` (Open,
  # 2026-09-25, lane-520): burl resolves config, cache and state from
  # `XDG_*` before `HOME` (`Burl::Paths`), so where those were set a local
  # `just render` put save locks and handoff sockets in the person's real
  # cache, where a scenario's burl could be the one a real link landed on.
  # The allowlist keeps that fix (no `XDG_*` passes), and stops the
  # denylist's gap: every other host variable used to pass. The sandbox
  # itself has `XDG_DATA_DIRS` from the inputs' setup hooks, which burl-ui
  # never received there either.
  # The seventh pin, the serve host key (above).
  mkdir -p "$demo_tmp/.config/burl"
  ( umask 077 && printf '%s\n' 2c40a73fd689e157ec90a04b0548fe32637de5e02a5188824ad1f80bc7274340 > "$demo_tmp/.config/burl/serve_host_key" )
  # And its key pair beside it (plan 2622, HK1), for the same reason:
  # `HostKey.load` mints one whenever the config dir has none. A base64
  # Ed25519 seed, at 0600 as `HostKeyPair.load` requires. This fixture's
  # pair, used by nothing but a scenario serving on loopback.
  ( umask 077 && printf '%s\n' 0gLe95VYnkdqBPiIQxMMlZvUw8JV+ypijSj6ABvpPTk= > "$demo_tmp/.config/burl/serve_host_key_ed25519" )
  # A start whose GL could not make a font texture exits 75 (ui.cr) and is run again from the
  # scenario's own starting state, up to `texture_tries` times, each said: such a window draws
  # black however often it is read (router-render-black-3). Any other nonzero exit is a failure.
  # The snapshot is taken here because a start that stopped may already have written to the
  # scenario's directory (a seed, a settings file), and the next must not see that.
  texture_tries=5
  texture_attempt=1
  rm -rf "$demo_tmp.start"
  cp -a "$demo_tmp" "$demo_tmp.start"
  while :; do
  # SPEC_CAP_WATCH, where a check sets it (nix/spec-cap-watch.sh): a scenario whose burl-ui
  # grows past the cap or never ends is stopped, and its log says so. `self` is read first:
  # bash expands a background command's words in the child, where $BASHPID is the watcher.
  (cd "$demo_tmp" && { self=$BASHPID; [ -z "${SPEC_CAP_WATCH-}" ] || { bash "$SPEC_CAP_WATCH" "$self" "scenario $name" & }; } && exec env -i "${clean_env[@]}" HOME="$demo_tmp" BURL_UI_SCREENSHOT="$actual" BURL_UI_MANIFEST="$manifest" BURL_UI_SCRIPT="$script" \
       BURL_UI_SETTINGS="$settings" BURL_UI_CLOCK="14:32" BURL_UI_TODAY="2026-08-23" \
       BURL_DEVICE_ID="burl-demo-fixture" \
       BURL_HOSTNAME="lenovo" \
       "${agent_env[@]}" \
       BURL_STABLE_ID_SEED="$name" \
       BURL_UI_NO_LAUNCH=1 BURL_UI_FRAME_TIME="0.0166667" \
       BURL_UI_SHADER_TRUST="$shader_trust" \
       BURL_UI_SHADER_LOG="$shader_log" \
       BURL_UI_EXTERNAL_WRITE="$external_write" \
       BURL_UI_HOLD_LOCK="$hold_lock" \
       BURL_UI_RECIPE_TIMER="$recipe_timer" \
       BURL_RECIPE_TIMER_PROGRAM="$recipe_timer_program" \
       BURL_UI_SEED_SQL="$seed_sql" \
       BURL_UI_SEED_QUEUE="$seed_queue" \
       BURL_UI_SCREENSHOT_FRAMES="${frames:-4}" \
       BURL_UI_WINDOW="${window:-$HARNESS_WINDOW}" \
       "$BURL_UI" "${launch_args[@]}") >"$OUT_DIR/$name.log" 2>&1
  launch_rc=$?
  if [ "$launch_rc" -eq 75 ] && [ "$texture_attempt" -lt "$texture_tries" ]; then
    echo "NOTE $name: GL could not create a font texture (start $texture_attempt of $texture_tries), starting again" >&2
    texture_attempt=$((texture_attempt + 1))
    find "$demo_tmp" -mindepth 1 -delete
    cp -a "$demo_tmp.start"/. "$demo_tmp"/
    sleep 0.2
    continue
  fi
  break
  done
  rm -rf "$demo_tmp.start"
  if [ "$launch_rc" -ne 0 ]; then
    [ "$launch_rc" -eq 75 ] && echo "FAIL $name: GL could not create a font texture in $texture_tries starts"
    echo "FAIL $name: burl-ui exited nonzero"
    sed 's/^/    /' "$OUT_DIR/$name.log" | tail -20
    failed=$((failed + 1))
    continue
  fi

  # Before the manifest is read or the log is tailed, so nothing
  # downstream ever sees the unscrubbed text and there is one place to
  # look when a placeholder turns up somewhere surprising.
  for scrubbed in "$OUT_DIR/$name.log" "$OUT_DIR/$name.json"; do
    [ -f "$scrubbed" ] || continue
    sed -i -e "s#${demo_tmp_re}#<scenario-tmpdir>#g" \
           -e "s#${scenario_tmp_re}#<scenario-tmpdir>#g" \
           -e 's#[^ "]*burl-attachment-[^ "/]*#<attachment-tmpdir>#g' \
           "$scrubbed"
  done

  if [ ! -s "$actual" ]; then
    echo "FAIL $name: no screenshot produced"
    failed=$((failed + 1))
    continue
  fi

  # The frame was drawn at the size this scenario asked for, or it is a
  # picture of some other layout (plan 281, SIZEGUARD). A window that
  # opens at another size still draws a perfectly valid frame: every
  # check below would judge it, and a recording would write it as the
  # golden. Nothing does that today: raylib 6.0 opens the ten 1440x900
  # scenarios at 1440x900 on this 1280x1024 screen. raylib 6.2 does not:
  # its `InitWindow` clamps the window to the monitor's work area, and
  # on a held lock bump (CRYSTALPKG) those ten opened 1280 wide with no
  # check failing. This is what would say so. Both sizes are read back:
  # the manifest's `window` (`GetScreenWidth`, the size obtained) and the
  # PNG's own. A manifest present with no `window` in it fails too. So
  # does a scenario asking for less than `ui.cr`'s minimum window
  # (`Settings::MIN_WINDOW_WIDTH`/`_HEIGHT`, 500x300), which the
  # minimum would hold larger (read off source, not measured): rightly,
  # since nobody can get that window either. The smallest scenarios ask
  # for exactly 500x300 (burl-support). The manifest is indented JSON
  # and this script has no jq, so whitespace is stripped before matching
  # the one `window` object it carries.
  want_window="${window:-$HARNESS_WINDOW}"
  got_png="$(clean magick identify -format '%wx%h' "$actual")"
  got_manifest=
  if [ -s "$manifest" ]; then
    got_manifest="$(tr -d ' \t\n' <"$manifest" | grep -o '"window":{"w":[0-9]*,"h":[0-9]*}' | head -n 1 \
      | sed 's/.*"w":\([0-9]*\),"h":\([0-9]*\)}/\1x\2/')"
  fi
  if [ "$got_png" != "$want_window" ] || { [ -s "$manifest" ] && [ "$got_manifest" != "$want_window" ]; }; then
    echo "FAIL $name: asked for a ${want_window} window and was drawn at ${got_manifest:-?} (manifest), ${got_png} (screenshot)"
    failed=$((failed + 1))
    continue
  fi

  # The renderer that drew this frame, read off the client's own log,
  # and so the gate this frame is judged at (see the top of this file).
  # A recording has no gate; it requires one renderer throughout instead,
  # because it writes one fingerprint for all of it.
  scenario_fp="$(scenario_fingerprint "$OUT_DIR/$name.log")"
  if [ "$UPDATE_GOLDEN" = "1" ]; then
    if [ -z "$first_fp" ]; then
      first_fp="$scenario_fp"
    elif [ "$scenario_fp" != "$first_fp" ]; then
      echo "FAIL $name: drawn by a different renderer from the rest of this recording"
      diff <(printf '%s\n' "$first_fp") <(printf '%s\n' "$scenario_fp") \
        | sed -n 's/^< /    first:  /p; s/^> /    this:   /p'
      failed=$((failed + 1))
      continue
    fi
  else
    decide_gate "$scenario_fp"
  fi

  # Region rules first: when both fail, "row 3 has no visible ink" is a
  # better opening line than "412 pixels differ".
  #
  # A missing or empty manifest is treated the same as "no screenshot
  # produced" above, not as "nothing to check" (#362). burl-ui exiting
  # zero and leaving a real screenshot behind proves nothing about the
  # manifest-writing path in particular -- a crash confined to it, or a
  # code change that silently stops emitting it, would otherwise fall
  # through to pixel-diff-only with no record that region rules -- the
  # one check that verifies semantic correctness rather than pixels --
  # never ran. Whenever RENDER_RULES is configured (i.e. region rules
  # verification was actually asked for), the harness demands a manifest
  # to check them against and fails outright without one, exactly as it
  # already does for a missing screenshot.
  scenario_failed=0
  if [ -n "${RENDER_RULES:-}" ]; then
    if [ ! -s "$manifest" ]; then
      echo "FAIL $name: no manifest produced -- region rules cannot run"
      failed=$((failed + 1))
      continue
    fi
    # PPM is just a decode step for the rule checker (Crystal's stdlib
    # has no PNG reader), so it goes to scratch rather than the output
    # directory — 1MB per scenario of nothing anyone would look at.
    ppm="$scenario_tmp/$name.ppm"
    clean magick "$actual" "$ppm"
    # `same_as <scenario>`, `same_as_outside_grounds` and
    # `same_as_outside_adapted` compare
    # this frame with another scenario's golden (plan 1857 G2), so that
    # golden is decoded beside it, as `same-as-<scenario>.ppm`. A name
    # that is not a scenario's shape, or has no golden, is left undecoded,
    # and the rule fails saying so.
    if [ -f "${EXPECT_DIR:-}/$name.rules" ]; then
      for other in $(awk '$1 == "same_as" || $1 == "same_as_outside_grounds" || $1 == "same_as_outside_adapted" { print $2 }' "${EXPECT_DIR}/$name.rules"); do
        case "$other" in *[!a-z0-9-]*) continue ;; esac
        if [ -f "$GOLDEN_DIR/$other.png" ]; then
          clean magick "$GOLDEN_DIR/$other.png" "$scenario_tmp/same-as-$other.ppm"
        fi
      done
    fi
    # stderr too: a usage error or an unhandled exception from the
    # checker is exactly the output that most needs to name its scenario.
    # The scenario's recovered folder (its HOME is `$demo_tmp`, so
    # `Burl::Paths.recovered_dir` is under it), for `recovered_contains`:
    # an edit kept while the notebook was away is a file, not a frame.
    if ! rules_out=$(clean RENDER_RECOVERED_DIR="$demo_tmp/.local/state/burl/recovered" \
         RENDER_SAME_AS_DIR="$scenario_tmp" \
         "$RENDER_RULES" "$manifest" "$ppm" \
         "${EXPECT_DIR:-}/$name.rules" 2>&1); then
      echo "FAIL $name: region rules"
      flush_rules
      say_coordinate_steps "$script"
      scenario_failed=1
    fi
  fi

  # Independent of any golden: a window that opens but draws nothing
  # still yields a perfectly valid single-colour PNG. Catch that here so
  # it reports as "drew nothing" rather than as a golden mismatch.
  colors=$(clean magick identify -format '%k' "$actual")
  if [ "$colors" -lt 2 ]; then
    echo "FAIL $name: rendered $colors unique colour(s) -- window opened but drew nothing"
    flush_rules
    failed=$((failed + 1))
    continue
  fi

  if [ "$UPDATE_GOLDEN" = "1" ]; then
    # Never record a frame the rules already reject: a golden is supposed
    # to be the reference, and blessing a known-broken render would bake
    # the bug in as the expected result.
    if [ "$scenario_failed" -eq 1 ]; then
      echo "SKIP $name: rules failed; refusing to record a golden for a frame that is already wrong"
      failed=$((failed + 1))
      continue
    fi
    cp "$actual" "$golden"
    # Recompressed in place, before the next scenario. The pixels are
    # unchanged (oxipng is lossless); only the stored bytes shrink.
    clean bash "$GOLDEN_COMPRESS" compress "$golden" || {
      echo "FAIL $name: could not recompress the golden"
      failed=$((failed + 1))
      continue
    }
    echo "WROTE $name ($(clean magick identify -format '%wx%h, %k colours' "$actual"))"
    flush_rules
    continue
  fi

  if [ ! -f "$golden" ]; then
    echo "FAIL $name: no golden at $golden"
    echo "    run: nix run .#update-render-golden   (then review the image before committing)"
    flush_rules
    failed=$((failed + 1))
    continue
  fi

  # The golden is the size of the frame, or the comparison below means
  # nothing (plan 281, SIZEGUARD). `magick compare` given two sizes
  # compares their overlap: measured with a 60x20 frame against a 40x20
  # golden, it printed 0 pixels differ. The frame's size is already
  # pinned to the scenario's window above, so this catches a golden
  # recorded at some other size.
  golden_size="$(clean magick identify -format '%wx%h' "$golden")"
  if [ "$golden_size" != "$got_png" ]; then
    echo "FAIL $name: the golden is ${golden_size} and the frame ${got_png}"
    flush_rules
    failed=$((failed + 1))
    continue
  fi

  # **The verdict is an exact count, and `-metric AE` was never one
  # (#513).** For the life of this suite `compare`'s metric decided every
  # result: `AE` on an `srgba` frame returns `N x mean|delta| / 255`
  # rather than a number of pixels, and the caller truncated it toward
  # zero -- so a single changed pixel arrived as `0.49`, became `0`, and
  # passed a suite whose entire contract is `MAX_DIFF_PIXELS=0`.
  #
  # `diff-pixels.sh` carries the measurement and the argument for why the
  # replacement is still *fuzz-aware* rather than a plain threshold,
  # which would have set `FUZZ` to zero without anybody deciding to.
  # (Somebody since has, on the recording renderer only: see the gate
  # near the top.)
  # `diff-pixels-selftest.sh` asserts it against known counts, the
  # one-pixel case included, and runs the old expression beside it so the
  # difference is demonstrated rather than claimed.
  #
  # Still a non-numeric result means the comparison did not happen at
  # all -- an unreadable file -- which the branch below must keep telling
  # apart from "zero pixels differ".
  #
  # The mask `diff-pixels.sh` counts off is private to that invocation
  # (#547). It used to be one path -- `$OUT_DIR/.diff-mask.png` -- shared
  # by all 421 scenarios, and the comment here used to defend that with
  # "this loop is sequential and reads it immediately after writing it".
  # Sequential is true and was never the question: the count is read off
  # the file, so an invocation whose own write did not land counts
  # whatever was there before, and one pair's pixel count is printed
  # under another pair's name. Nine byte-identical frames were reported
  # FAILED and five moved frames reported ok, in one run of 421.
  #
  # The script's stderr is captured rather than inherited: it names which
  # of the several ways a comparison can fail to happen actually
  # happened, and the branch below needs that to stop guessing at a cause
  # (see the geometry note there). The capture file lives in this
  # scenario's own `$scenario_tmp`, not `$OUT_DIR`, so this loop does not
  # acquire a second shared path while removing the first -- and not a
  # bare `mktemp`, which the EXIT trap does not cover: a signal landing
  # mid-diff left one empty tmp.* behind -- 7 of 9 verify-render runs cut
  # by `timeout` at 1 s, each mid-way through its first scenario (plan
  # 283, lane-harnessclean).
  #
  # `bash "$DIFF_PIXELS"`, not `"$DIFF_PIXELS"`, matching how this file
  # already runs `$REGION_DRAWN_CHECK` below: nix copies a path literal
  # into the store with the mode it had in the tree, so invoking it
  # directly makes every comparison depend on one file's executable bit.
  # It does not fail quietly -- the whole corpus went red with "could not
  # compare against golden" -- but it fails a long way from its cause.
  diff_err="$scenario_tmp/diff.err"
  diff_pixels=$(clean bash "$DIFF_PIXELS" "$golden" "$actual" "$gate_fuzz" 2>"$diff_err")
  diff_reason=$(cat "$diff_err" 2>/dev/null)
  rm -f "$diff_err"

  if [ -z "$diff_pixels" ]; then
    # Two unrelated failures used to share one sentence, and the sentence
    # guessed. *"differing geometry?"* was printed over seven frames that
    # were both 800x450 (#547), which sends the reader to measure images
    # that agree. Ask the images rather than guessing, and when they do
    # agree, print what the comparison itself said went wrong.
    golden_geom=$(clean magick identify -format '%wx%h' "$golden" 2>&1)
    actual_geom=$(clean magick identify -format '%wx%h' "$actual" 2>&1)
    if [ "$golden_geom" != "$actual_geom" ]; then
      echo "FAIL $name: golden and actual differ in geometry"
    else
      echo "FAIL $name: could not compare against golden (both $golden_geom, so not geometry)"
    fi
    echo "    golden: $golden_geom"
    echo "    actual: $actual_geom"
    if [ -n "$diff_reason" ]; then
      printf '%s\n' "$diff_reason" | sed 's/^/    /'
    fi
    flush_rules
    failed=$((failed + 1))
    continue
  fi

  if [ "$diff_pixels" -gt "$MAX_DIFF_PIXELS" ]; then
    # The human-readable overlay, written **here rather than for every
    # scenario**, which is where #513's replacement pays for itself.
    #
    # Counting off a mask costs a second `compare`: 92 ms against the 64
    # ms the metric alone took, which over 391 scenarios is about 36
    # seconds added to every `just render` and every `just check`. This
    # takes it back. The overlay is only ever *named* on this branch --
    # the line below prints its path -- so a passing scenario's copy was
    # an all-black image nobody opens, produced 390 times a run.
    #
    # A correctness fix that also makes the suite slower is one change
    # with two effects, and shipping the second separately is how a check
    # gets slow with nobody able to say which commit did it.
    clean magick compare -metric AE -fuzz "$gate_fuzz" \
      "$golden" "$actual" "$OUT_DIR/$name.diff.png" >/dev/null 2>&1
    echo "FAIL $name: $diff_pixels pixel(s) differ from golden (allowed $MAX_DIFF_PIXELS)"
    echo "    actual: $actual"
    echo "    diff:   $OUT_DIR/$name.diff.png"
    say_coordinate_steps "$script"
    # Two boxes, because they answer two questions and #547 turned on
    # somebody reading one as the other -- a count of 1164 printed
    # beside a `0x0` box.
    #
    # Both come off `diff-pixels.sh`'s own mask, which is the point: the
    # number and the boxes on these lines are then taken from the same
    # instrument about the same pair, and cannot be about different
    # pixels. `counted bbox` is the extent of what this count is about,
    # at this scenario's gate. `any-difference bbox` drops the fuzz and
    # keeps the older question: a tight box is a localised regression,
    # and an above-fuzz count sitting inside frame-wide drift is a third
    # thing neither box says alone.
    #
    # **A frame-spanning box no longer means drift on its own**, and the
    # standing sentence to that effect (ui/spec/render/README.md) was
    # written before these lines could print one. A change touching every
    # pixel -- a background, a palette, a theme -- is frame-spanning too;
    # the count and the PSNR are what separate it from a toolchain bump,
    # because drift is low-amplitude and a repaint is not.
    #
    # The expression that used to print this line --
    # `-compose difference -composite -threshold 0 -format '%@'` --
    # could not say where a whole-frame change was. `%@` trims a uniform
    # surround, and the changed pixels can BE the surround: every pixel
    # changed bounds nothing and prints `0x0`, and a real 800x450 golden
    # with 359933 of 360000 changed printed `179x248+431+8` -- the box
    # of the 67 that did NOT. It could not see alpha either. Measured in
    # `diff-pixels.sh`'s header. So `0x0` meant both "nothing differs"
    # and "everything differs", #547's report quotes it as the first,
    # and the non-degenerate case is worse: it names a region, and the
    # region it names is the one that was fine.
    echo "    counted bbox:        $(clean bash "$DIFF_PIXELS" --bbox \
      "$golden" "$actual" "$gate_fuzz" 2>/dev/null)"
    echo "    any-difference bbox: $(clean bash "$DIFF_PIXELS" --bbox \
      "$golden" "$actual" 0 2>/dev/null)"
    echo "    PSNR:      $(clean magick compare -metric PSNR "$golden" "$actual" \
      null: 2>&1 >/dev/null)"
    flush_rules
    scenario_failed=1
  fi

  if [ "$scenario_failed" -eq 1 ]; then
    failed=$((failed + 1))
    continue
  fi

  echo "ok   $name ($diff_pixels pixel(s) differ)"
  flush_rules
done < "$scenario_input"

# The last scenario's directories, and then the assertion that the
# cleanup above did what it says: every directory this run created is
# gone. A `continue` skips nothing here because the next iteration
# cleans first, and the EXIT trap covers an early exit; this is the
# positive control for both (#555).
cleanup_scenario
leaked=0
for d in "${tmp_created[@]}"; do
  if [ -e "$d" ]; then
    echo "LEAK $d"
    leaked=$((leaked + 1))
  fi
done
if [ "$leaked" -gt 0 ]; then
  echo "FAIL: $leaked scenario temp director(y/ies) survived the run -- the harness leaks (#555)"
  exit 1
fi

if [ "$HARNESS_STAGE" = worker ]; then
  # One line, read by parallel.sh, and the last thing a worker prints.
  echo "WORKER listed=$listed ran=$ran failed=$failed exact=$gate_exact loose=$gate_loose"
  [ "$failed" -eq 0 ] || exit 1
  exit 0
fi
if [ "$HARNESS_STAGE" = sweep ]; then
  ran="${SWEEP_RAN:?}"
  failed="${SWEEP_FAILED:?}"
  gate_exact="${SWEEP_EXACT:?}"
  gate_loose="${SWEEP_LOOSE:?}"
fi

if [ "$ran" -eq 0 ]; then
  echo "FAIL: no scenarios ran -- $SCENARIOS is empty or unreadable"
  exit 1
fi

# The renderer these goldens now photograph, for the gate to compare
# against (see the top of this file). Written whenever a frame was drawn,
# including by a recording that skipped some scenarios: what it did write
# is this renderer's, and a golden it kept from another renderer then
# fails at 0 rather than passing at 1%, which is the direction to fail in.
if [ "$UPDATE_GOLDEN" = "1" ]; then
  if [ -z "${RENDERER_FILE:-}" ]; then
    echo "FAIL: RENDERER_FILE is required when recording -- goldens with no" \
      "recorded renderer are compared at the fallback gate everywhere"
    exit 1
  fi
  # A fingerprint with a line the harness could not read is refused, not
  # written. `unknown` is what `scenario_fingerprint` and `host_fingerprint`
  # say when the client printed no banner or /proc/cpuinfo said nothing,
  # and a recorded `unknown` would reduce every later comparison to the
  # lines that were read -- `pin`, `cpu`, `isa` -- which is predicting the
  # renderer from what it was handed rather than reading what it said.
  # That prediction is exactly what failed before this gate existed.
  if printf '%s\n' "$first_fp" | grep -q ': unknown$'; then
    echo "FAIL: this recording's renderer could not be read, so no fingerprint" \
      "was written -- goldens whose renderer is unknown cannot be compared" \
      "exactly anywhere, and recording 'unknown' would make them look as if" \
      "they could. Unread lines:"
    printf '%s\n' "$first_fp" | grep ': unknown$' | sed 's/^/    /'
    exit 1
  fi
  # The renderers already listed are kept. This one is added only when the
  # file listed nothing, or ADD_RENDERER=1 (see add_renderer_refusal). A kept
  # renderer that no longer draws these frames byte for byte then fails at
  # FUZZ=0 on its next run, which is the loud direction.
  if [ -n "$first_fp" ]; then
    if is_recorded "$first_fp"; then
      fp_news="already listed"
    elif [ "${#recorded_fps[@]}" -gt 0 ] && [ "${ADD_RENDERER:-0}" != 1 ]; then
      add_renderer_refusal
      printf '%s\n' "$first_fp" | sed 's/^/    /'
      exit 1
    else
      recorded_fps+=("$first_fp")
      fp_news="added"
    fi
    { echo "# The renderers the goldens beside this file were recorded by, one block"
      echo "# each, written by ui/spec/render/harness.sh. A run whose renderer matches"
      echo "# every line of one block is compared at FUZZ=0, any other at the"
      echo "# fallback. A recording keeps the blocks here; a renderer is added by hand. Delete a"
      echo "# block to retire its renderer; do not edit one."
      k=0
      for r in "${recorded_fps[@]}"; do
        if [ "$k" -gt 0 ]; then echo; fi
        k=$((k + 1))
        printf '%s\n' "$r"
      done
    } > "$RENDERER_FILE"
    echo "RENDERER fingerprint written to $RENDERER_FILE ($fp_news; ${#recorded_fps[@]} renderer(s) listed):"
    printf '%s\n' "$first_fp" | sed 's/^/    /'
  fi
elif [ -n "$gate_fixed" ]; then
  # Its own sentence: "0 exact, 506 at FUZZ=0" would read as a
  # contradiction, and it is a different claim -- nobody asked the gate.
  echo "GATE not consulted: all $gate_loose scenario(s) compared at FUZZ=$gate_fixed," \
    "from the environment"
else
  echo "GATE $gate_exact scenario(s) compared exactly (FUZZ=0), $gate_loose at" \
    "FUZZ=$GATE_FALLBACK_FUZZ"
fi

# --- the region sweep over every manifest this run produced (#507 AC 13)
#
# `region-promise-check.sh` answers the same question off *source
# literals*, in milliseconds, with no display, on darwin -- and that one
# mechanism fails in both directions: it refuses a name declared through
# a constant, and it goes green when nothing draws a name it recognised.
# This is the authority, because it models nothing about how a name
# reaches an emit. It reads the `regions` array of the manifests that
# are already on disk by the time the last scenario has been judged, so
# it costs one grep and no second render.
#
# Deliberately not gated on the variables being set. A caller that
# forgets them gets a refusal here rather than a render suite that
# quietly stopped asking -- #205's shape, one file over.
# #107's gate, named here for `REGION_DRAWN_CHECK`'s reason: a caller
# that forgets it would ship a check that passes while proving nothing,
# and this one's whole job is to fail.
if [ -z "${TEMPDIR_CHECK:-}" ]; then
  echo "FAIL: TEMPDIR_CHECK is required -- it is what stops a temp path" \
       "reaching a shipped artefact and making this derivation" \
       "non-reproducible (#107)" >&2
  exit 2
fi

if [ -z "${REGION_DRAWN_CHECK:-}" ] || [ -z "${REGIONS_CR:-}" ]; then
  echo "FAIL: REGION_DRAWN_CHECK and REGIONS_CR are required -- the region" \
    "sweep is not optional, and a harness that skips it reports ok forever"
  exit 1
fi

# **The two halves of that check need different evidence, so they are
# run at different times.** A rule that asserts a *presence* -- this
# name is in a manifest -- stays sound however many scenarios failed
# around it. A rule that asserts an *absence* -- no frame draws this
# promised name -- does not, because a failed scenario may have written
# no manifest at all. One gate over both would make the cheap half wait
# for the expensive half's precondition, and a rectangle nobody can bind
# to would go unreported on exactly the runs somebody is already
# debugging. `--partial` is the presence half alone.
if [ "$failed" -gt 0 ]; then
  # Reported and not added to the verdict: this run is already failing,
  # and region drift is a second thing to go and look at rather than a
  # reason. The `.rules` and the goldens are what failed.
  bash "$REGION_DRAWN_CHECK" "$REGIONS_CR" "$OUT_DIR" --partial || true
  echo "$failed of $ran render scenario(s) failed"
  exit 1
fi

# A run handed a subset of the scenarios (`REGION_SWEEP=partial`, which
# `just box-goldens <name>...` sets) runs the presence half alone and is
# judged by it. The absence half asks whether any frame draws a promised
# name, and a subset leaves most frames undrawn, so it would fail every
# subset whatever the tree.
if [ "$REGION_SWEEP" = partial ]; then
  echo "REGION sweep: the presence half only, over $ran manifest(s) -- this run was handed a subset" \
    "(REGION_SWEEP=partial), so whether a promised name is drawn nowhere is not asked"
  if ! bash "$REGION_DRAWN_CHECK" "$REGIONS_CR" "$OUT_DIR" --partial; then
    echo "FAIL: the region sweep's presence half over $ran manifest(s) found drift -- see above"
    exit 1
  fi
elif ! bash "$REGION_DRAWN_CHECK" "$REGIONS_CR" "$OUT_DIR"; then
  echo "FAIL: the region sweep over $ran manifest(s) found drift -- see above"
  exit 1
fi

# Last, and after the region sweep, because it is about the *bytes being
# shipped* rather than about any scenario: everything that writes into
# `$OUT_DIR` has finished by here, including the diff images a failing
# run leaves behind. `${TMPDIR:-/tmp}` is where `mktemp` above put every
# scenario's database, so it is the right thing to refuse paths under.
if ! bash "$TEMPDIR_CHECK" "$OUT_DIR" "${TMPDIR:-/tmp}"; then
  echo "FAIL: the output is not bit-reproducible -- see above (#107)"
  exit 1
fi

echo "$ran render scenario(s) passed"
