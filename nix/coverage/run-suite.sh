#!/usr/bin/env bash
# run-suite.sh NAME OUT SRC BIN: runs BIN, a suite's spec binary, under
# kcov, which writes its report of the files under SRC into OUT, and
# fails unless the suite passed.
#
# The verdict is the suite's summary line, because kcov's exit status is
# not the suite's: kcov follows every process BIN starts and exits with
# the status of the last one to end. The spec cap's watcher
# (nix/spec-cap-watch.sh) ends after its suite, with 0, so burl-coverage
# passed with 16 failing examples. A status that is not 0 still fails.
set -uo pipefail
name=$1 out=$2 src=$3 bin=$4
log=$out.log

# Through tee so the log still streams. kcov waits for every process it
# follows, so none is left holding the pipe.
kcov --include-path="$src" "$out" "$bin" --no-color 2>&1 | tee "$log"
status=${PIPESTATUS[0]}

summary='^[0-9]+ examples, [0-9]+ failures, [0-9]+ errors, [0-9]+ pending'
lines=$(grep -acE "$summary" "$log")
if [ "$lines" != 1 ]; then
  echo "$name: the suite printed $lines summary lines, not 1 (kcov exited $status)" >&2
  exit 1
fi
line=$(grep -aE "$summary" "$log")
case $line in
  *' examples, 0 failures, 0 errors, '*) exit "$status" ;;
esac
echo "$name: $line (kcov exited $status)" >&2
exit 1
