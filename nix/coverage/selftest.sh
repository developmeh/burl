#!/usr/bin/env bash
# selftest.sh RUN BIN: RUN is run-suite.sh, BIN the tiny suite below it in
# flake-module.nix, whose one example leaves a child running and then does
# what SUITE_CASE says. The child ends after the suite, as the spec cap's
# watcher does, so kcov's exit status is the child's.
set -u
run=$1 bin=$2
bad=0

# expect CASE ok|red [WORDS]: the run passes or fails, and says WORDS.
expect() {
  local case=$1 want=$2 words=${3:-} got=ok
  SUITE_CASE=$case bash "$run" tiny "$TMPDIR/$case" "$PWD" "$bin" \
    >"$TMPDIR/$case.said" 2>&1 || got=red
  if [ "$got" != "$want" ] || { [ -n "$words" ] && ! grep -qaF -- "$words" "$TMPDIR/$case.said"; }; then
    echo "FAIL $case: wanted $want saying '$words', got $got:"
    sed 's/^/  | /' "$TMPDIR/$case.said"
    bad=1
  else
    echo "ok   $case: $got"
  fi
}

expect green ok
expect fails red 'tiny: 1 examples, 1 failures, 0 errors, 0 pending (kcov exited 0)'
expect errors red 'tiny: 1 examples, 0 failures, 1 errors, 0 pending (kcov exited 0)'
expect silent red 'tiny: the suite printed 0 summary lines, not 1 (kcov exited 0)'
exit "$bad"
