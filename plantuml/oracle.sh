#!/usr/bin/env bash
# Run the PlantUML reference implementation on a diagram and print what
# it does. This is the measuring instrument behind formal-spec/ and
# features/: every "the oracle draws" line in those files was read off
# a run of this script, and names the version it printed.
#
#   plantuml/oracle.sh utxt  < diagram.puml     # ASCII art; the backend that needs no fonts
#   plantuml/oracle.sh svg   < diagram.puml     # SVG, for geometry; needs fontconfig and a font
#   plantuml/oracle.sh check < diagram.puml     # prints the real exit code: 0 drawn, 200 error, 100 no closed block, 50 no input
#   plantuml/oracle.sh syntax < diagram.puml    # the diagram type the oracle settled on (SEQUENCE, CLASS, ...) -- reclassification is visible here
#   plantuml/oracle.sh file DIR < diagram.puml  # file mode: saves DIR/diagram.puml, writes into DIR/out, exits as the oracle did
#   plantuml/oracle.sh version
#   plantuml/oracle.sh which                    # the binary the other modes run
#
# PLANTUML names the binary. Unset, it is the flake's own
# `packages.plantuml-oracle`: the nixpkgs plantuml the flake pins
# (1.2026.3, build 208af3a) with a fonts.conf naming Noto Sans and Hack, so a
# hand probe and `checks.plantuml-oracle` run the same build. It used to
# be `nix shell nixpkgs#plantuml`, which follows the machine's registry
# rather than the lock and on 2026-10-04 resolved to 1.2025.10.
#
# Run it, never pipe it: `oracle.sh utxt < x | head` reports head's exit
# status, not the oracle's (README.md, the instrument traps).
set -euo pipefail
mode="${1:-utxt}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
binary() {
  if [ -n "${PLANTUML:-}" ]; then
    printf '%s\n' "$PLANTUML"
  else
    printf '%s/bin/plantuml\n' "$(nix build --no-link --print-out-paths "$here/..#plantuml-oracle")"
  fi
}
run() {
  # Resolved on its own line, so a failed `nix build` stops the script
  # here rather than running an empty command name.
  local bin
  bin="$(binary)"
  "$bin" "$@"
}
case "$mode" in
  version) bin="$(binary)"; "$bin" -version 2>&1 | head -1 ;;
  which)   binary ;;
  utxt)    run -tutxt -pipe ;;
  svg)     run -tsvg -pipe ;;
  check)   set +e; run -tutxt -pipe > /dev/null 2>&1; rc=$?; set -e; echo "exit $rc" ;;
  syntax)  run -syntax -pipe ;;   # prints the diagram TYPE the oracle settled on, or the error
  file)
    dir="${2:?oracle.sh file DIR}"
    mkdir -p "$dir/out"
    cat > "$dir/diagram.puml"
    run -tutxt -o "$dir/out" "$dir/diagram.puml"
    ;;
  *) echo "oracle.sh: unknown mode $mode" >&2; exit 2 ;;
esac
