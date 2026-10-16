#!/usr/bin/env bash
# control-selftest.sh: every arm of control.sh, with stand-in binaries.
# Run it after any change to control.sh; it exits 0 when each arm gives
# the verdict and the exit status it must.
set -u
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d)
trap 'rm -r "$t"' EXIT
printf '#!/usr/bin/env bash\ncat\n' > "$t/draw"            # draws: echoes the source
printf '#!/usr/bin/env bash\ncat > /dev/null\nprintf "ERROR\\n1\\nnot laid out yet: x (line 2)\\n" >&2\nexit 200\n' > "$t/refuse"
printf '#!/usr/bin/env bash\ncat > /dev/null\nexit 1\n' > "$t/crash"
printf '#!/usr/bin/env bash\ncat > /dev/null\nexit 0\n' > "$t/silent"     # exits 0, draws nothing
chmod +x "$t/draw" "$t/refuse" "$t/crash" "$t/silent"
printf '@startuml\nA -> B\n@enduml\n' > "$t/ok.puml"
: > "$t/empty.puml"
fail=0
check() { # name list base lane want-exit want-first-word
  "$here/control.sh" "$2" "$3" "$4" "$t/out" > /dev/null 2>&1; got=$?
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
exit $fail
