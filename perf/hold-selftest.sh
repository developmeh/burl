#!/usr/bin/env bash
# perf/hold-selftest.sh -- checks.burl-perf-hold-selftest: perf/hold.sh's
# hold_until_changed against stubs, no display (plan 1509, the held-key
# item).
#
#   hold-selftest.sh [HOLD]   (default: hold.sh beside this)
#
# The stubs: `x` logs its action, `shot` touches the file (or fails),
# `differ` reads 0 until poll CHANGE_AT and 7 from then on (or an error),
# `die` prints and exits 1. Every arm also asserts one press before the
# first look and one release after the last: held for every look, and
# never left down, which poisons the next app.
set -uo pipefail
hold=${1:-$(dirname "$0")/hold.sh}
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
fails=0 arms=0

# arm NAME WANT_RC VAR=VALUE... -- PATTERN...: runs one hold with the
# stub settings; wants exit WANT_RC, every PATTERN (an ERE, `!` in front
# for must-not-match) in its output, and the one-press, one-release log.
arm() {
  local name=$1 want=$2; shift 2
  local envs=()
  while [ "$1" != "--" ]; do envs+=("$1"); shift; done
  shift
  arms=$((arms + 1))
  local out rc=0 bad=""
  : >"$t/x.log"; rm -f "$t/polls"
  out=$(env "${envs[@]}" T="$t" HOLD="$hold" bash -c '
    work=$T
    x() { echo "$* @$( [ -f "$T/polls" ] && wc -l <"$T/polls" || echo 0 )" >>"$T/x.log"; }
    shot() {
      echo x >>"$T/polls"
      [ "$(wc -l <"$T/polls")" -ge "${SHOT_FAIL_AT:-999}" ] && { echo "die: import failed"; exit 1; }
      : >"$1"
    }
    differ() {
      # The hold must compare the shot it just took with the baseline it
      # was given, inside the pane it was given.
      [ "$1" = "$T/before.png" ] && [ "$2" = "$T/hold.png" ] && [ "$3" = 80x20+1120+780 ] \
        || { echo "ERR: the stub was asked to compare $1 with $2 in $3"; return 0; }
      [ -n "${DIFFER_ERR:-}" ] && { echo "ERR: $DIFFER_ERR"; return 0; }
      if [ "$(wc -l <"$T/polls")" -ge "${CHANGE_AT:-999}" ]; then echo 7; else echo 0; fi
    }
    now_ms() { date +%s%3N; }
    die() { echo "die: $*"; exit 1; }
    . "$HOLD"
    hold_until_changed "keydown Return" "keyup Return" "$T/before.png" 80x20+1120+780 "type: entering the editor" ${HOLD_MEASURE:+"$HOLD_MEASURE" "$HOLD_RUN"}
  ' 2>&1) || rc=$?
  [ "$rc" = "$want" ] || bad="exit $rc, wanted $want"
  for p in "$@"; do
    if [ "${p:0:1}" = "!" ]; then
      grep -Eq -- "${p:1}" <<<"$out" && bad="${bad:+$bad; }a line matches /${p:1}/"
    else
      grep -Eq -- "$p" <<<"$out" || bad="${bad:+$bad; }no line matching /$p/"
    fi
  done
  # Exactly one press, at no look yet, and one release, after the last
  # look: the key was down for every look, so it was down when the badge
  # changed. A tap (a press released at once) or a fixed hold before the
  # looks leaves a release logged at an earlier look, or two releases
  # (burl-support2's heldkey pass).
  local looks acts
  looks=$( [ -f "$t/polls" ] && wc -l <"$t/polls" || echo 0 )
  acts=$(printf 'keydown Return @0\nkeyup Return @%s' "$looks")
  [ "$(cat "$t/x.log")" = "$acts" ] \
    || bad="${bad:+$bad; }the actions were not one press before the first look and one release after look $looks: $(tr '\n' '|' <"$t/x.log")"
  if [ -n "$bad" ]; then
    fails=$((fails + 1)); echo "FAIL arm $name: $bad"
    sed 's/^/    | /' <<<"$out"; sed 's/^/    x /' "$t/x.log"
  else
    echo "ok   arm $name"
  fi
}

# The app acts on the third look: held until then, released, no refusal.
arm changes-on-the-third-poll 0 CHANGE_AT=3 -- \
  '^type: entering the editor: held [0-9]+ ms \(3 polls\)$' '!die'

arm changes-on-the-first-poll 0 CHANGE_AT=1 -- \
  '^type: entering the editor: held [0-9]+ ms \(1 polls\)$'

# A key the app ignores: the pane never changes, so the ceiling refuses,
# with one press only, and the key is released (the coordinator's control).
arm ignored-key-fails 1 PERF_HOLD_CEILING_MS=300 -- \
  '^die: type: entering the editor: the targeted pane of the window did not change in [0-9]+ ms of holding \(ceiling 300 ms, [0-9]+ polls\) -- the input missed' \
  '!held [0-9]+ ms'

# The pane changes after the ceiling would have passed at the old fixed
# hold (250 ms): a slow frame still enters the editor.
arm slow-app-is-waited-for 0 CHANGE_AT=8 PERF_HOLD_CEILING_MS=5000 -- \
  '^type: entering the editor: held [0-9]+ ms \(8 polls\)$'

arm compare-error-fails 1 DIFFER_ERR=boom -- \
  '^die: type: entering the editor: the pixel compare failed: ERR: boom$'

arm failed-shot-fails 1 SHOT_FAIL_AT=2 CHANGE_AT=5 -- \
  '^die: type: entering the editor: the shot while holding failed$'

# With a MEASURE the hold is also a sample on stdout, for the summary;
# only when the pane changed, never at the ceiling, and never without one.
arm sample-when-it-changes 0 CHANGE_AT=3 HOLD_MEASURE=type.hold HOLD_RUN=4 -- \
  $'^type\\.hold\t4\t[0-9]+$'

arm no-sample-at-the-ceiling 1 PERF_HOLD_CEILING_MS=300 HOLD_MEASURE=type.hold HOLD_RUN=4 -- \
  '^die: type: entering the editor: the targeted pane' '!^type\.hold'

arm no-sample-without-a-measure 0 CHANGE_AT=2 -- \
  '!^type\.hold' $'!\t'

echo "hold-selftest: $((arms - fails)) of $arms arms passed"
[ "$fails" -eq 0 ]
