#!/usr/bin/env bash
# Verifies that the dated session-log entries are newest-first, and that
# every entry heading carries a date at all (#203).
#
# The failure this closes happened, and was found by accident.
# `history-153` wrote its handoff section against its old base; a rebase
# does not move prose, so the newest work in the file came to rest
# between the v1.9.0 and v1.8.0 entries, six down. Nobody noticed until
# somebody grepping for something else read the heading order. A `sort`
# before and after proved the move changed nothing, which is the only
# reason it was safe to do by hand -- and that is the whole argument for
# a check: the operation that breaks the convention is silent, and the
# document is the one `CLAUDE.md` tells a session to read first.
#
# **#203 proposed this against `HANDOFF.md`, and against `HANDOFF.md`
# alone it is a lint that can never fail.** The ticket describes a
# 5,068-line file with twelve `# Handoff` entries in it. `72c8bcf`
# (2026-08-30) split the log out to `docs/handoff/<date>-<slug>.md` and
# left the standing facts at the root, so `HANDOFF.md` is 772 lines with
# **zero** dated entries. Pointing the ticket's one-liner at the file
# the ticket names would have passed on an empty set, for ever, while
# the convention it protects carried on living one directory over. So
# the caller passes every file that can hold entries -- `HANDOFF.md` and
# `docs/handoff/*.md` -- and this script refuses outright if the whole
# corpus yields no headings, which is the only thing standing between it
# and #205's shape: a check that reports `ok` because it found nothing
# to check.
#
# Two rules, both narrow on purpose:
#
#   1. Every `^# Handoff` heading parses a real `YYYY-MM-DD`, optionally
#      with a single lowercase letter after it. The suffix is not
#      decoration: `2026-08-25b` is a real heading in
#      `2026-08-30-font-charset-fix.md`, sitting *above* `2026-08-25`
#      because it is the later of two sessions on one day. So the sort
#      key is date-then-suffix with a bare date sorting *below* any
#      suffixed one, and `b` must therefore come first in a
#      newest-first file.
#   2. Within each file those keys descend. Non-strictly -- eight of the
#      current entries share a date with a neighbour, and which of two
#      same-day sessions is written first is not something a date can
#      settle.
#
# Ordering *between* files is deliberately not checked. The archives are
# named for the day they were cut, not for their newest entry
# (`2026-08-30-font-charset-fix.md` opens at `2026-08-25b`), so the two
# orderings are answers to different questions and a rule tying them
# together would be invented here rather than observed.
#
# `LC_ALL=C` is set because the whole check is a string comparison, and
# because a heading separator is a UTF-8 em dash: byte semantics
# throughout, and no locale collation deciding that a digit and a letter
# sort some other way.
#
# The heading is matched with `[^0-9]*` between "Handoff" and the year
# rather than by naming the dash. Every current heading uses an em dash,
# nothing requires that, and a check that fails because somebody typed
# `--` would be reporting on punctuation while claiming to report on
# order.
#
# No `producer | grep -q` anywhere below, and that is not stylistic
# (#233): under `pipefail` a *successful* `grep -q` can close the pipe
# early enough to kill its producer with SIGPIPE, and the 141 comes back
# as failure. Matches go to a file and the file is read.
set -uo pipefail
export LC_ALL=C

if [ "$#" -eq 0 ]; then
  echo "usage: order-check.sh FILE..." >&2
  echo "  (HANDOFF.md and docs/handoff/*.md -- see the comment above)" >&2
  exit 2
fi

rc=0
total=0
files=0
hits="$(mktemp)"
trap 'rm -f "$hits"' EXIT

for f in "$@"; do
  if [ ! -f "$f" ]; then
    echo "MISSING $f: not a readable file" >&2
    rc=1
    continue
  fi
  files=$((files + 1))

  # To a file, then read the file. See the header.
  grep -n '^# Handoff' "$f" >"$hits"
  status=$?
  if [ "$status" -gt 1 ]; then
    echo "ERROR $f: grep exited $status reading this file" >&2
    rc=1
    continue
  fi

  prev_key=""
  prev_date=""
  prev_line=""
  prev_line_suffix=""
  n=0

  while IFS= read -r hit; do
    [ -n "$hit" ] || continue
    lineno="${hit%%:*}"
    heading="${hit#*:}"
    n=$((n + 1))
    total=$((total + 1))

    if [[ ! "$heading" =~ ^\#\ Handoff[^0-9]*([0-9]{4})-([0-9]{2})-([0-9]{2})([a-z]?) ]]; then
      echo "UNDATED $f:$lineno: $heading" >&2
      echo "    a '# Handoff' heading must carry a YYYY-MM-DD date, because" >&2
      echo "    nothing else in the file records when the entry was written." >&2
      rc=1
      continue
    fi

    year="${BASH_REMATCH[1]}"
    month="${BASH_REMATCH[2]}"
    day="${BASH_REMATCH[3]}"
    suffix="${BASH_REMATCH[4]}"
    date="$year-$month-$day"

    if [ "$month" \> "12" ] || [ "$month" = "00" ] ||
       [ "$day" \> "31" ] || [ "$day" = "00" ]; then
      echo "BAD DATE $f:$lineno: $date is not a calendar date" >&2
      rc=1
      continue
    fi

    # A bare date sorts below any suffixed one on the same day, so
    # `2026-08-25b` correctly outranks `2026-08-25`. `0` is below `a`
    # in C collation, which is why the placeholder is a digit.
    key="$year$month$day${suffix:-0}"

    if [ -n "$prev_key" ] && [ "$key" \> "$prev_key" ]; then
      echo "OUT OF ORDER $f:$lineno: $date$suffix is newer than $prev_date$prev_line_suffix at $f:$prev_line, but sits below it" >&2
      echo "    entries are newest-first; a rebase is the operation that" >&2
      echo "    breaks this without touching a line of the entry itself." >&2
      rc=1
    fi

    prev_key="$key"
    prev_date="$date"
    prev_line_suffix="$suffix"
    prev_line="$lineno"
  done <"$hits"

  echo "  $f: $n '# Handoff' heading(s)"
done

if [ "$total" -eq 0 ]; then
  echo "REFUSED: none of the $files file(s) given holds a single '# Handoff' heading." >&2
  echo "    That is not a pass. Either the entry heading format changed and this" >&2
  echo "    check no longer recognises it, or the caller is pointed at the wrong" >&2
  echo "    files -- and in both cases the ordering convention is now unguarded." >&2
  echo "    See #203: checking HANDOFF.md alone reaches exactly this state." >&2
  rc=1
fi

if [ "$rc" -eq 0 ]; then
  echo "ok: $total dated handoff entr$([ "$total" = 1 ] && echo y || echo ies) across $files file(s), every file newest-first"
fi
exit "$rc"
