#!/usr/bin/env bash
# Builds resolved_calls.cr and runs it (plan 2459, slice 5). README.md
# beside this file says what the tool measures and what it found.
#
#   just codeql-resolved                       # build, then the control
#   codeql-cr/resolved/run.sh                  # the same, in nix develop .#codeql-cr
#   codeql-cr/resolved/run.sh facts ENTRY.cr ROOT [LIB] >facts.tsv
#
# With no argument it type-checks control/program.cr and compares the
# facts with control/EXPECTED.tsv. Exit 1 if they differ.
#
# `facts` prints the facts for the program ENTRY.cr, for calls written
# under ROOT. LIB is the directory the program's shards are in, laid out
# as `shards install` leaves `lib/`. The program has to type-check, so run
# this where the program itself builds.
#
# The tool is built on the compiler's own sources, which link LLVM.
# LLVM_CONFIG has to name the llvm-config of the LLVM that this crystal
# links; the dev shell does not set it. RESOLVED_WORK=<dir> keeps the
# built tool between runs; without it the tool is built in a temp dir and
# deleted at the end.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)

command -v crystal >/dev/null || {
  echo "run.sh: no crystal on the PATH; run this in: nix develop .#codeql-cr" >&2
  exit 2
}
: "${LLVM_CONFIG:=$(command -v llvm-config || true)}"
[ -x "$LLVM_CONFIG" ] || {
  echo "run.sh: set LLVM_CONFIG to the llvm-config of the LLVM that crystal $(crystal env CRYSTAL_VERSION) links" >&2
  exit 2
}
export LLVM_CONFIG

if [ -n "${RESOLVED_WORK:-}" ]; then
  work=$RESOLVED_WORK
  mkdir -p "$work"
else
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
fi
export CRYSTAL_CACHE_DIR=$work/crystal-cache

tool=$work/resolved_calls
if [ ! -x "$tool" ] || [ "$here/resolved_calls.cr" -nt "$tool" ]; then
  crystal build "$here/resolved_calls.cr" -o "$tool" >"$work/build.log" 2>&1 || {
    echo "run.sh: resolved_calls.cr did not build:" >&2
    cat "$work/build.log" >&2
    exit 2
  }
fi

# `crystal` is a wrapper that tells the compiler where the standard
# library and the C libraries are. The tool is the compiler without the
# wrapper, so it is told the same here. It also loads LLVM and the C++
# library when it starts, which a build of a Crystal program never needs.
std=$(crystal env CRYSTAL_PATH)
std=${std#lib:}
libraries=$(crystal env CRYSTAL_LIBRARY_PATH)
loaded=$libraries:$("$LLVM_CONFIG" --libdir):$(dirname "$(cc -print-file-name=libstdc++.so.6)")
resolved() {
  local lib=$1
  shift
  CRYSTAL_PATH=$lib:$std CRYSTAL_LIBRARY_PATH=$libraries LD_LIBRARY_PATH=$loaded "$tool" "$@"
}

if [ "${1:-}" = facts ]; then
  [ $# -ge 3 ] || {
    echo "usage: run.sh facts ENTRY.cr ROOT [LIB]" >&2
    exit 2
  }
  resolved "${4:-lib}" "$2" "$3"
  exit
fi

resolved lib "$here/control/program.cr" "$here/control" >"$work/control.tsv" 2>"$work/control.err" || {
  echo "run.sh: the control did not type-check:" >&2
  cat "$work/control.err" >&2
  exit 1
}
if diff "$here/control/EXPECTED.tsv" "$work/control.tsv" >"$work/control.diff"; then
  echo "control: $(wc -l <"$work/control.tsv") facts, the ones control/EXPECTED.tsv has (crystal $(crystal env CRYSTAL_VERSION))"
else
  echo "control: the facts differ from control/EXPECTED.tsv (< expected, > printed):"
  cat "$work/control.diff"
  exit 1
fi
