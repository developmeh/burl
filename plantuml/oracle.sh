#!/usr/bin/env bash
# Run the PlantUML reference implementation on a diagram and print what
# it does. This is the measuring instrument behind formal-spec/ and
# features/: every "the oracle draws" line in those files was read off
# a run of this script, and names the version it printed.
#
#   plantuml/oracle.sh utxt  < diagram.puml     # ASCII art; the backend that needs no fonts
#   plantuml/oracle.sh svg   < diagram.puml     # SVG, for geometry; may need fontconfig
#   plantuml/oracle.sh check < diagram.puml     # prints the real exit code: 0 drawn, 200 error, 100 no closed block, 50 no input
#   plantuml/oracle.sh syntax < diagram.puml    # the diagram type the oracle settled on (SEQUENCE, CLASS, ...) -- reclassification is visible here
#   plantuml/oracle.sh version
#
# PLANTUML names the binary; the default is whatever `nix shell
# nixpkgs#plantuml` provides. Not a build dependency: nothing in
# `nix flake check` runs this.
set -euo pipefail
mode="${1:-utxt}"
run() {
  if [ -n "${PLANTUML:-}" ]; then "$PLANTUML" "$@"; else nix shell nixpkgs#plantuml -c plantuml "$@"; fi
}
case "$mode" in
  version) run -version 2>&1 | head -1 ;;
  utxt)    run -tutxt -pipe ;;
  svg)     run -tsvg -pipe ;;
  check)   set +e; run -tutxt -pipe > /dev/null 2>&1; rc=$?; set -e; echo "exit $rc" ;;
  syntax)  run -syntax -pipe ;;   # prints the diagram TYPE the oracle settled on, or the error
  *) echo "oracle.sh: unknown mode $mode" >&2; exit 2 ;;
esac
