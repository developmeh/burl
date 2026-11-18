#!/usr/bin/env bash
# run_controls.sh [SVGCMP]: run svgcmp over every pair in cases.tsv and assert
# the first token of its stdout and its exit status:
#   EQ, DIFF -> exit 0;  ERR -> exit 3;  USAGE -> exit 2 and nothing on stdout.
# Prints one line per case (name, expected, got, exit, PASS/FAIL) and exits 1 if
# any case failed. SVGCMP (the argument, or the variable) is required, with no
# default beside the script: a stale build there would be measured silently.
# Point it at another build to measure that build against the same controls.
# With PYTHON set (python3), also checks oracle_frames.py's --oracle-side guard.
set -u
here=$(cd "$(dirname "$0")" && pwd)
cmp=${1:-${SVGCMP:-}}
[ -n "$cmp" ] || { echo "run_controls.sh: no svgcmp given (argument or SVGCMP); there is no default" >&2; exit 2; }
[ -x "$cmp" ] || { echo "no svgcmp at $cmp" >&2; exit 2; }
fail=0; n=0
printf '%-12s %-6s %-6s %-4s %s\n' case expect got rc result
while IFS=$'\t' read -r name expect a b note arg; do
  case $name in '#'* | '') continue ;; esac
  n=$((n + 1))
  # The fixture must exist (bar the deliberate missing file), or the case
  # would be measuring a typo.
  for f in "$a" "$b"; do
    [ "$f" = no-such-file.svg ] && continue
    [ -f "$here/$f" ] || { echo "$name: fixture $f missing" >&2; fail=1; }
  done
  if [ -n "${arg:-}" ]; then
    out=$("$cmp" "$here/$a" "$here/$b" "$arg" 2> /dev/null); rc=$?
  else
    out=$("$cmp" "$here/$a" "$here/$b" 2> /dev/null); rc=$?
  fi
  got=${out%%[ $'\n']*}; [ -n "$got" ] || got="(none)"
  case $expect in
    EQ | DIFF) want_rc=0 ;;
    ERR) want_rc=3 ;;
    USAGE) want_rc=2 ;;
    *) echo "$name: unknown expectation $expect" >&2; fail=1; continue ;;
  esac
  if [ "$expect" = USAGE ]; then ok=$([ "$rc" = 2 ] && [ -z "$out" ] && echo y)
  else ok=$([ "$rc" = "$want_rc" ] && [ "$got" = "$expect" ] && echo y)
  fi
  if [ "$ok" = y ]; then r=PASS; else r=FAIL; fail=1; fi
  printf '%-12s %-6s %-6s %-4s %s\n' "$name" "$expect" "$got" "$rc" "$r"
done < "$here/cases.tsv"
[ "$n" -gt 0 ] || { echo "no cases read" >&2; exit 1; }

if [ -n "${PYTHON:-}" ]; then
  of=$here/../oracle_frames.py; t=$(mktemp -d)
  "$PYTHON" "$of" "$here/base.svg" "$t/x.svg" > /dev/null 2>&1; rc=$?
  if [ "$rc" = 2 ] && [ ! -e "$t/x.svg" ]; then r=PASS; else r=FAIL; fail=1; fi
  printf '%-12s %-6s %-6s %-4s %s\n' frames-noflag USAGE - "$rc" "$r"
  # The multiset undoubling (o8frames2, which note 465 was read with). A frame
  # drawn before the first `<g><title>` and again after it is one frame: keep 1.
  # Two genuine identical frames (2 before, 2 after) keep 2, where the set-based
  # o8frames.py kept 1. A fill="none" rect drawn on one side only keeps every
  # copy, and a filled rect is never touched.
  frames() { # name in.svg expected-kept
    "$PYTHON" "$of" --oracle-side "$2" "$t/out.svg"; rc=$?
    kept=$(grep -o '<rect' "$t/out.svg" 2> /dev/null | wc -l)
    if [ "$rc" = 0 ] && [ "$kept" = "$3" ]; then r=PASS; else r=FAIL; fail=1; fi
    printf '%-12s %-6s %-6s %-4s %s\n' "$1" "${3}rects" "${kept}rects" "$rc" "$r"
  }
  printf '%s\n' '<svg><rect fill="none" height="5" width="5" x="1" y="1"/><g><title>A</title></g><rect fill="none" height="5" width="5" x="1" y="1"/></svg>' > "$t/doubled.svg"
  frames frames-doubled "$t/doubled.svg" 1
  printf '%s\n' '<svg><rect fill="none" height="5" width="5" x="1" y="1"/><rect fill="none" height="5" width="5" x="1" y="1"/><g><title>A</title></g><rect fill="none" height="5" width="5" x="1" y="1"/><rect fill="none" height="5" width="5" x="1" y="1"/></svg>' > "$t/two.svg"
  frames frames-two "$t/two.svg" 2
  printf '%s\n' '<svg><g><title>A</title></g><rect fill="none" height="5" width="5" x="1" y="1"/><rect fill="none" height="5" width="5" x="1" y="1"/><rect fill="#181818" height="5" width="5" x="1" y="1"/><rect fill="#181818" height="5" width="5" x="1" y="1"/></svg>' > "$t/once.svg"
  frames frames-once "$t/once.svg" 4
  rm -rf "$t"
fi
exit $fail
