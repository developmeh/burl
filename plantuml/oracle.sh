#!/usr/bin/env bash
# Run the PlantUML reference implementation on a diagram and print what
# it does. This is the measuring instrument behind formal-spec/ and
# features/: every "the oracle draws" line in those files was read off
# a run of this script, and names the version it printed.
#
#   plantuml/oracle.sh utxt  < diagram.puml     # ASCII art; the backend that needs no fonts
#   plantuml/oracle.sh svg   < diagram.puml     # SVG, for geometry; needs fontconfig and a font
#   plantuml/oracle.sh svg-classic < diagram.puml  # 1.2026.3's SVG: parse evidence, not the target picture
#   plantuml/oracle.sh check < diagram.puml     # prints the real exit code: 0 drawn, 200 error, 100 no closed block, 50 no input
#   plantuml/oracle.sh syntax < diagram.puml    # the diagram type the oracle settled on (SEQUENCE, CLASS, ...) -- reclassification is visible here
#   plantuml/oracle.sh file DIR < diagram.puml  # file mode: saves DIR/diagram.puml, writes into DIR/out, exits as the oracle did
#   plantuml/oracle.sh svg-pages DIR < diagram.puml  # the picture oracle's file mode, -tsvg: one SVG per page (diagram.svg, diagram_001.svg, ...)
#   plantuml/oracle.sh version                  # the text-art oracle's version
#   plantuml/oracle.sh which                    # the binary every mode but svg runs
#   plantuml/oracle.sh picture-version          # the picture oracle's version
#   plantuml/oracle.sh picture-which            # the binary svg runs
#
# **Two oracles** (plan 318, the version-switch slice). Pictures target
# the version `picture-oracle.pin` names (1.2026.10 since plan 1354, Paul
# on REVIEW 1405; 1.2026.8 before it, Paul, 2026-10-11) and text art stays
# on 1.2026.3 (decision K), so `svg` runs the picture oracle and every
# other mode the text-art one. `check`, `syntax` and `file` stay on
# 1.2026.3 because each runs `-tutxt` or asks the parser, which is text
# art's half. `svg-classic` is 1.2026.3's own SVG, which without the teoz
# pragma is its classic engine: parse evidence for the transcripts that
# read its `<g class="message">` groups, never the target picture.
# The picture jar ignores the pragma and always draws teoz (measured on
# 1.2026.8).
#
# PLANTUML names the text-art binary. Unset, it is the flake's own
# `packages.plantuml-oracle`: the nixpkgs plantuml the flake pins
# (1.2026.3, build 208af3a) with a fonts.conf naming Noto Sans and Hack, so a
# hand probe and `plantumlChecks.plantuml-oracle` run the same build. It used to
# be `nix shell nixpkgs#plantuml`, which follows the machine's registry
# rather than the lock and on 2026-10-04 resolved to 1.2025.10.
# PLANTUML_PICTURE names the picture binary, and unset is
# `packages.plantuml-oracle-picture` (that pinned build, the same fonts). To see 1.2026.3's picture, which is no longer the target:
# `PLANTUML_PICTURE="$(oracle.sh which)" oracle.sh svg`.
# PLANTUML_PICTURE_VERSION=V picks picture jar V instead,
# `packages.plantuml-oracle-picture-<V with dashes>` (the same fonts);
# unset is the target above. PLANTUML_PICTURE, when set, wins over it.
#
# Run it, never pipe it: `oracle.sh utxt < x | head` reports head's exit
# status, not the oracle's (README.md, the instrument traps).
set -euo pipefail
mode="${1:-utxt}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The store path of flake attribute $1, built, or nix's own status with its
# message on stderr. It is assigned on a line of its own. Inside printf's
# arguments, `set -e` never sees a failed `$(nix build ...)`: printf
# succeeds, prints "/bin/plantuml", and the run ends later as exit 127
# with nix's reason scrolled away (burl-support S3, plan 1354's backlog).
built() {
  local out
  out="$(nix build --no-link --print-out-paths "$here/..#$1")" || return
  printf '%s\n' "$out"
}
binary() {
  local out
  if [ -n "${PLANTUML:-}" ]; then
    printf '%s\n' "$PLANTUML"
  else
    out="$(built plantuml-oracle)" || return
    printf '%s/bin/plantuml\n' "$out"
  fi
}
picture_binary() {
  local out
  if [ -n "${PLANTUML_PICTURE:-}" ]; then
    printf '%s\n' "$PLANTUML_PICTURE"
  else
    # Unset is the target, the version `picture-oracle.pin` names, which
    # `packages.plantuml-oracle-picture` builds.
    local v="${PLANTUML_PICTURE_VERSION:-}"
    [ -n "$v" ] || read -r v _ < "$here/picture-oracle.pin" || { echo "oracle.sh: cannot read $here/picture-oracle.pin" >&2; return 2; }
    case $v in
      1.2026.8) attr=plantuml-oracle-picture-1-2026-8 ;;
      1.2026.9) attr=plantuml-oracle-picture-1-2026-9 ;;
      1.2026.10) attr=plantuml-oracle-picture-1-2026-10 ;;
      *) echo "oracle.sh: no picture oracle $v; there are 1.2026.8, 1.2026.9 and 1.2026.10" >&2; return 2 ;;
    esac
    out="$(built "$attr")" || return
    printf '%s/bin/plantuml\n' "$out"
  fi
}
run() {
  # Resolved on its own line, so a failed `nix build` stops the script
  # here rather than running an empty command name. `|| return` as well,
  # because `check` turns `set -e` off around its call.
  local bin
  bin="$(binary)" || return
  "$bin" "$@"
}
run_picture() {
  local bin
  bin="$(picture_binary)" || return
  "$bin" "$@"
}
case "$mode" in
  version) bin="$(binary)"; "$bin" -version 2>&1 | head -1 ;;
  which)   binary ;;
  picture-version) bin="$(picture_binary)"; "$bin" -version 2>&1 | head -1 ;;
  picture-which)   picture_binary ;;
  utxt)    run -tutxt -pipe ;;
  svg)     run_picture -tsvg -pipe ;;
  svg-classic) run -tsvg -pipe ;;   # 1.2026.3's own SVG: its classic engine without the teoz pragma
  svg-pages)   # the picture oracle in file mode: one SVG per page into DIR/out (pipe mode draws page 1 only)
    dir="${2:?oracle.sh svg-pages DIR}"
    mkdir -p "$dir/out"
    cat > "$dir/diagram.puml"
    run_picture -tsvg -o "$dir/out" "$dir/diagram.puml"
    ;;
  check)   bin="$(binary)"; set +e; "$bin" -tutxt -pipe > /dev/null 2>&1; rc=$?; set -e; echo "exit $rc" ;;   # the build outside the redirect, so its failure is seen
  syntax)  run -syntax -pipe ;;   # prints the diagram TYPE the oracle settled on, or the error
  file)
    dir="${2:?oracle.sh file DIR}"
    mkdir -p "$dir/out"
    cat > "$dir/diagram.puml"
    run -tutxt -o "$dir/out" "$dir/diagram.puml"
    ;;
  *) echo "oracle.sh: unknown mode $mode" >&2; exit 2 ;;
esac
