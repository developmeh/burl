#!/usr/bin/env bash
# run-suite.sh NAME OUT SRC BIN: runs BIN, a suite's spec binary, under
# kcov, which writes its report of the files under SRC into OUT.
set -uo pipefail
out=$2 src=$3 bin=$4

exec kcov --include-path="$src" "$out" "$bin" --no-color
