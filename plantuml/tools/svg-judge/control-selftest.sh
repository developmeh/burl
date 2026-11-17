#!/usr/bin/env bash
# control-selftest.sh: every arm of control.sh, with stand-in binaries.
# Run it after any change to control.sh; it exits 0 when each arm gives
# the verdict and the exit status it must.
set -u
# Every stand-in starts with this bash's own path, and the script under test
# is run through "$BASH", never by its /usr/bin/env shebang: a nix build
# sandbox has no /usr/bin/env (measured 2026-11-17), and a flake check runs
# this there (plan 318, "No svg-judge selftest runs in any flake check").
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d)
trap 'rm -r "$t"' EXIT
# draws: an SVG holding the source, so two sources draw two pages
printf '#!%s\nprintf "<?xml version=\\"1.0\\"?><svg xmlns=\\"http://www.w3.org/2000/svg\\"><desc>"\ncat\nprintf "</desc></svg>\\n"\n' "$BASH" > "$t/draw"
printf '#!%s\ncat > /dev/null\nexit 200\n' "$BASH" > "$t/mute200"  # refuses, and says nothing
printf '#!%s\ncat > /dev/null\necho junk\n' "$BASH" > "$t/junk"     # exits 0, writes no SVG
printf '#!%s\ncat > /dev/null\nprintf "ERROR\\n1\\nnot laid out yet: x (line 2)\\n" >&2\nexit 200\n' "$BASH" > "$t/refuse"
printf '#!%s\ncat > /dev/null\nexit 1\n' "$BASH" > "$t/crash"
printf '#!%s\ncat > /dev/null\nexit 0\n' "$BASH" > "$t/silent"     # exits 0, draws nothing
# refuses, naming only a blank (burl-ff's mutesp, judgehard re-check)
printf '#!%s\ncat > /dev/null\nprintf "ERROR\\n1\\n \\n" >&2\nexit 200\n' "$BASH" > "$t/mutesp"
chmod +x "$t/draw" "$t/refuse" "$t/crash" "$t/silent" "$t/mute200" "$t/junk" "$t/mutesp"
printf '@startuml\nA -> B\n@enduml\n' > "$t/ok.puml"
: > "$t/empty.puml"
fail=0
check() { # name list base lane want-exit want-first-word
  "$BASH" "$here/control.sh" "$2" "$3" "$4" "$t/out" > /dev/null 2>&1; got=$?
  word=$(head -1 "$t/out" | cut -d' ' -f1)
  if [ "$got" -ne "$5" ] || [ "$word" != "$6" ]; then echo "FAIL $1: exit $got, $word (want $5, $6)"; fail=1; else echo "ok   $1"; fi
}
echo "$t/ok.puml" > "$t/l1";      check "same drawing"  "$t/l1" "$t/draw"   "$t/draw"   0 SAME0
echo "$t/ok.puml" > "$t/l2";      check "moved"         "$t/l2" "$t/refuse" "$t/draw"   0 MOVED
echo "$t/nothing.puml" > "$t/l3"; check "missing input" "$t/l3" "$t/draw"   "$t/draw"   1 ERR
echo "$t/empty.puml" > "$t/l4";   check "empty input"   "$t/l4" "$t/draw"   "$t/draw"   1 ERR
echo "$t/ok.puml" > "$t/l5";      check "a crash"       "$t/l5" "$t/draw"   "$t/crash"  1 ERR
echo "$t/ok.puml" > "$t/l6";      check "both refuse"   "$t/l6" "$t/refuse" "$t/refuse" 0 SAME200
# burl-ff's CR-4 pass, 2026-10-16: a BASE crash beside a LANE refusal read
# MOVED (the shell's `A && B || C && D`), and two empty pages read SAME0.
echo "$t/ok.puml" > "$t/l7";      check "base crash, lane refuses" "$t/l7" "$t/crash" "$t/refuse" 1 ERR
echo "$t/ok.puml" > "$t/l8";      check "both silent"   "$t/l8" "$t/silent" "$t/silent" 1 ERR
echo "$t/ok.puml" > "$t/l9";      check "lane silent"   "$t/l9" "$t/draw"   "$t/silent" 1 ERR
# burl-ff's judgehard pass, 2026-10-16 (lane-puml-judgehard). A list with
# no final newline lost its last source: `while read` skips it, and the run
# passed on the rest. A refusal that names nothing read SAME200 against
# itself and RENAMED against a named one, and output that is no SVG read
# SAME0 against itself: none of the three is a verdict.
printf '%s\n%s' "$t/ok.puml" "$t/ok.puml" > "$t/l10"
check "list with no final newline" "$t/l10" "$t/draw" "$t/draw" 0 SAME0
[ "$(wc -l < "$t/out")" = 2 ] || { echo "FAIL list with no final newline: $(wc -l < "$t/out") verdicts for 2 sources"; fail=1; }
echo "$t/ok.puml" > "$t/l11";     check "refusal with no reason"        "$t/l11" "$t/mute200" "$t/mute200" 1 ERR
echo "$t/ok.puml" > "$t/l12";     check "no reason against a reason"    "$t/l12" "$t/mute200" "$t/refuse"  1 ERR
echo "$t/ok.puml" > "$t/l13";     check "exit 0 with no SVG"            "$t/l13" "$t/junk"    "$t/junk"    1 ERR
# A reason that is only a blank is no reason (burl-ff's judgehard re-check).
echo "$t/ok.puml" > "$t/l14";     check "refusal naming a blank"        "$t/l14" "$t/mutesp"  "$t/mutesp"  1 ERR
exit $fail
