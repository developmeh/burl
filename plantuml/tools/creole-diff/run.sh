#!/usr/bin/env bash
# creole-diff: autonumber's visible text against what the oracle draws.
#
# decimalformat-diff (beside this directory) checks the number a format
# produces against the JDK. This checks the step after: the creole in the
# format applied, as `PlantUML::AutonumberFold::Number#text` reports it,
# against the `<text>` the oracle's svg draws for the same diagram.
#
# HAND-RUN, NOT A NIX CHECK. It needs the oracle binary and runs it once
# per pattern (a JVM start each, about a minute in all).
#
# HOW TO RUN, from anywhere:
#
#   plantuml/tools/creole-diff/run.sh [workdir]
#
# For each line of patterns.txt it draws
#   @startuml / !pragma teoz true / participant A / participant B /
#   autonumber 7 "<pattern>" / A -> B : MSG / @enduml
# through the oracle (`-tsvg -pipe`), reads the number's drawn text off the
# svg (oracle-text.pl), runs the same diagram through burl (burl.cr), checks
# the two tables list the same patterns in the same order, and prints one
# line of counts. Everything stays in workdir (a fresh temp dir by
# default); differences.txt there lists every row that differs.
#
# THE ORACLE is the flake's `plantuml-oracle`: 1.2026.3 from the lock, run
# under the oracle's fonts and a user.home of its own, so the svg's widths
# are the ones the checks measure (plan 318, note 1183). Set PLANTUML= to
# use another, and say so with the result. Do not assume
# `nix shell nixpkgs#plantuml` gives 1.2026.3: it resolved to 1.2025.10 on
# 2026-10-04.
#
# WHAT IT COMPARES: the texts with trailing spaces stripped. The oracle
# draws a whitespace-only run as an x offset, not as text. A leading space
# is recovered from that offset (oracle-text.pl), and a space inside one
# piece is drawn as text, so both count. A trailing space leaves no trace
# on the svg, so it is the one thing this cannot see.
#
# WHAT "0 DIFFERENT" MEANS: mismatch=0 AND crash=0 AND
# oracle-refused-burl-drew=0, on aligned tables. Reported apart, and not a
# difference:
# - not-implemented: burl refuses the pattern's creole, or its number
#   format, by name. At a base without lane-puml-06b's grouping and
#   fraction formatting, a pattern with `,` or `.` lands here.
# - burl-refused: the parser refused the diagram. both-refused counts the
#   ones the oracle refused too.
# Exit 0 when nothing differs, 1 when something does, 2 when the instrument
# failed (no oracle, a generator error, misaligned tables).
#
# Provenance: the patterns are the support seat's (burl-ff) orc/cre, cre2
# and cre3 probes, 72 in all, merged by lane-puml-creole on 2026-10-04.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ -z "${PLANTUML:-}" ]; then
  PLANTUML="$(nix build --no-link --print-out-paths "$here/../../..#plantuml-oracle")/bin/plantuml" || { echo "creole-diff: no oracle" >&2; exit 2; }
fi
if [ ! -x "$PLANTUML" ]; then
  echo "creole-diff: no oracle at $PLANTUML; set PLANTUML= to one" >&2
  exit 2
fi
work="${1:-$(mktemp -d)}"
mkdir -p "$work/svg" || exit 2
pats="$here/patterns.txt"

if ! CRYSTAL_CACHE_DIR="$(mktemp -d)" crystal run "$here/burl.cr" -- "$pats" "$work/burl.tsv"; then
  echo "creole-diff: burl.cr failed" >&2
  exit 2
fi

: > "$work/oracle.tsv"
n=0
while IFS= read -r p || [ -n "$p" ]; do
  n=$((n + 1))
  printf '@startuml\n!pragma teoz true\nparticipant A\nparticipant B\nautonumber 7 "%s"\nA -> B : MSG\n@enduml\n' "$p" > "$work/svg/$n.puml"
  "$PLANTUML" -tsvg -pipe < "$work/svg/$n.puml" > "$work/svg/$n.svg" 2> "$work/svg/$n.err"
  rc=$?
  if [ "$rc" -eq 0 ]; then
    text="$(perl "$here/oracle-text.pl" < "$work/svg/$n.svg")" || { echo "creole-diff: oracle-text.pl failed on pattern $n" >&2; exit 2; }
    printf '%s\tOK\t%s\n' "$p" "$text" >> "$work/oracle.tsv"
  else
    printf '%s\tREFUSED\texit %s\n' "$p" "$rc" >> "$work/oracle.tsv"
  fi
done < "$pats"

# Both tables must list the same patterns in the same order, or a
# row-by-row comparison compares unrelated rows. Files, not a pipeline
# into cmp, so a dying producer cannot pass as equal.
cut -f1 "$work/burl.tsv" > "$work/burl.keys"
cut -f1 "$work/oracle.tsv" > "$work/oracle.keys"
if ! cmp -s "$work/burl.keys" "$work/oracle.keys" || ! cmp -s "$work/burl.keys" "$pats"; then
  echo "creole-diff: misaligned: burl.tsv, oracle.tsv and patterns.txt list different patterns; see $work" >&2
  exit 2
fi
if [ ! -s "$work/burl.keys" ]; then
  echo "creole-diff: no rows at all; see $work" >&2
  exit 2
fi

paste "$work/burl.tsv" "$work/oracle.tsv" > "$work/paired.tsv"
: > "$work/differences.txt"
awk -F'\t' -v df="$work/differences.txt" '
  function trim(s) { sub(/[ ]+$/, "", s); return s }
  {
    bs = $2; bt = $3; os = $5; ot = $6
  }
  bs == "CRASH"                 { crash++; print > df; next }
  bs == "NI"                    { ni++; next }
  bs == "REFUSED" && os != "OK" { both++; next }
  bs == "REFUSED"               { brefused++; next }
  os != "OK"                    { orefused++; print > df; next }
  trim(bt) == trim(ot)          { agree++; next }
  { mism++; print > df }
  END {
    printf "creole-diff: patterns=%d agree=%d mismatch=%d not-implemented=%d crash=%d oracle-refused-burl-drew=%d burl-refused=%d both-refused=%d\n",
      NR, agree, mism, ni, crash, orefused, brefused, both
    exit (mism + crash + orefused > 0) ? 1 : 0
  }' "$work/paired.tsv"
status=$?
echo "creole-diff: files in $work"
exit "$status"
