#!/usr/bin/env bash
# decimalformat-diff: burl's autonumber formatter against the JDK's
# java.text.DecimalFormat, the code PlantUML runs for an autonumber format.
#
# HAND-RUN, NOT A NIX CHECK. It needs a JDK and about a minute, and it is
# the instrument for a change to `PlantUML::AutonumberFold.format` or to
# `PlantUML::DecimalPattern`, not a gate on every commit.
#
# HOW TO RUN, from anywhere:
#
#   plantuml/tools/decimalformat-diff/run.sh [workdir]
#
# It generates the patterns and burl's output (gen.cr), formats the same
# patterns with the JDK (DF.java), checks the two files list the same
# (pattern, value) pairs in the same order, and prints one line of counts.
# The files stay in workdir (a fresh temp dir by default); mismatches.txt
# there lists every row that differs.
#
# THE JDK is the one the nix plantuml 1.2026.3 wrapper runs, by store path,
# so the reference is the oracle's own runtime:
#   strings "$(readlink -f "$(command -v plantuml)")" | grep openjdk
# re-derives it from a 1.2026.3 wrapper. Do not assume `nixpkgs#jdk21`
# resolves to it. Set JAVA= to use another, and say so with the result.
#
# WHAT "0 DIFFERENT" MEANS: mismatch=0 AND crash=0 AND
# jdk-refused-but-burl-ok=0, on aligned files. Equal means a byte-identical
# formatted string. not-implemented counts the rows where burl refuses a
# feature by name (`AutonumberFold::NotImplemented`: grouping, fractions,
# percent, ... that Paul left out); those are expected and reported
# apart. Exit 0 when nothing differs, 1 when something does, 2 when the
# instrument itself failed (no JDK, a generator error, misaligned files).
#
# Mutation evidence that 0 is meaningful (burl-44, lane-puml-06b): grouping
# off by one gave mismatch=1384, dropping fraction digits mismatch=4714.
# What it cannot see: creole. A number's markup as drawn is compared
# against the oracle's svg text elsewhere, by hand (burl-ff's cre probes),
# not here.
#
# Provenance: lane-puml-06b's diff06/ (burl-44) and the support seat's
# diff/ and d06b/ (burl-ff), merged by lane-puml-07b, 2026-10-04.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
JAVA="${JAVA:-/nix/store/i4y48fdcc99kzw28f9mm4102ji1kx9mx-openjdk-21.0.12+2/bin/java}"
if [ ! -x "$JAVA" ]; then
  echo "decimalformat-diff: no JDK at $JAVA; set JAVA= to one" >&2
  exit 2
fi
work="${1:-$(mktemp -d)}"
mkdir -p "$work" || exit 2

if ! CRYSTAL_CACHE_DIR="$(mktemp -d)" crystal run "$here/gen.cr" -- "$work"; then
  echo "decimalformat-diff: gen.cr failed" >&2
  exit 2
fi
if ! "$JAVA" "$here/DF.java" "$work/patterns.txt" "$work/values.txt" "$work/java.txt"; then
  echo "decimalformat-diff: DF.java failed" >&2
  exit 2
fi

# Both sides must list the same (pattern, value) pairs in the same order,
# or a row-by-row comparison compares unrelated rows. Written to files,
# not a pipeline into cmp, so a dying producer cannot pass as equal.
cut -f1,2 "$work/crystal.txt" > "$work/crystal.keys"
cut -f1,2 "$work/java.txt" > "$work/java.keys"
if ! cmp -s "$work/crystal.keys" "$work/java.keys"; then
  echo "decimalformat-diff: misaligned: crystal.txt and java.txt list different (pattern, value) pairs; see $work" >&2
  exit 2
fi
if [ ! -s "$work/crystal.keys" ]; then
  echo "decimalformat-diff: no rows at all; see $work" >&2
  exit 2
fi

paste "$work/crystal.txt" "$work/java.txt" > "$work/paired.txt"
awk -F'\t' -v mf="$work/mismatches.txt" '
  {
    cs = $3
    if (cs == "OK") { cout = $4; js = $7; jout = $8 }
    else            { cout = "";  js = $6; jout = $7 }
  }
  cs == "NI"    { ni++; next }
  cs == "CRASH" { crash++; print > mf; next }
  js != "OK"    { iae++; print > mf; next }
  cout == jout  { agree++; next }
  { mism++; print > mf }
  END {
    printf "decimalformat-diff: rows=%d agree=%d mismatch=%d not-implemented=%d crash=%d jdk-refused-but-burl-ok=%d\n",
      NR, agree, mism, ni, crash, iae
    exit (mism + crash + iae > 0) ? 1 : 0
  }' "$work/paired.txt"
status=$?
echo "decimalformat-diff: files in $work"
exit "$status"
