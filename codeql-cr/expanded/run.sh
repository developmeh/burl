#!/usr/bin/env bash
# Builds expansions.cr and runs it (plan 2459, slice 9). README.md beside
# this file says what the tool records and what it cannot see.
#
#   just codeql-expanded                        # build, then the control
#   codeql-cr/expanded/run.sh                   # the same, in nix develop .#codeql-cr
#   codeql-cr/expanded/run.sh expansions [--lib LIB] [--target TRIPLE] [-D FLAG]... ENTRY.cr ROOT >out.jsonl
#
# With no argument it runs the control: it type-checks
# ../ql/test/macros/program.cr for Linux and compares what the tool prints
# with linux.expansions.jsonl beside it, then does the same for macOS with
# darwin.expansions.jsonl. Exit 1 if either differs. Those two files are
# also what the query tests in that directory load, so the tests read the
# expansions this tool printed, and this control says it still prints them.
#
# `expansions` prints the expansions of the program ENTRY.cr that start in
# code written under ROOT. LIB is the directory the program's shards are
# in, laid out as `shards install` leaves `lib/`. The program has to
# type-check, so run this where the program itself builds.
#
# The tool is built on the compiler's own sources, which link LLVM.
# LLVM_CONFIG has to name the llvm-config of the LLVM that this crystal
# links; the dev shell does not set it. EXPANDED_WORK=<dir> keeps the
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

if [ -n "${EXPANDED_WORK:-}" ]; then
  work=$EXPANDED_WORK
  mkdir -p "$work"
else
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
fi
export CRYSTAL_CACHE_DIR=$work/crystal-cache

tool=$work/expansions
if [ ! -x "$tool" ] || [ "$here/expansions.cr" -nt "$tool" ]; then
  crystal build "$here/expansions.cr" -o "$tool" >"$work/build.log" 2>&1 || {
    echo "run.sh: expansions.cr did not build:" >&2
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
expansions() {
  local lib=$1
  shift
  CRYSTAL_PATH=$lib:$std CRYSTAL_LIBRARY_PATH=$libraries LD_LIBRARY_PATH=$loaded "$tool" "$@"
}

if [ "${1:-}" = expansions ]; then
  shift
  lib=lib
  if [ "${1:-}" = --lib ]; then
    [ $# -ge 2 ] || {
      echo "usage: run.sh expansions [--lib LIB] [--target TRIPLE] [-D FLAG]... ENTRY.cr ROOT" >&2
      exit 2
    }
    lib=$2
    shift 2
  fi
  expansions "$lib" "$@"
  exit
fi

# One control run: its name, which is the file it must print, and the
# tool's options.
program=$(cd "$here/../ql/test/macros" && pwd)
control() {
  local name=$1 expected=$1.expansions.jsonl
  shift
  expansions lib "$@" "$program/program.cr" "$program" >"$work/$name.jsonl" 2>"$work/$name.err" || {
    echo "run.sh: the $name control did not type-check:" >&2
    cat "$work/$name.err" >&2
    exit 1
  }
  if diff "$program/$expected" "$work/$name.jsonl" >"$work/$name.diff"; then
    echo "$name: $(($(wc -l <"$work/$name.jsonl") - 1)) expansions, the ones ql/test/macros/$expected has (crystal $(crystal env CRYSTAL_VERSION))"
  else
    echo "$name: the expansions differ from ql/test/macros/$expected (< expected, > printed):"
    cat "$work/$name.diff"
    exit 1
  fi
}
control linux --target x86_64-unknown-linux-gnu
control darwin --target aarch64-apple-darwin
