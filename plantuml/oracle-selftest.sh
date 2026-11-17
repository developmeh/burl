#!/usr/bin/env bash
# oracle-selftest.sh [ORACLE_SH]: oracle.sh under a stub `nix`, with no JVM.
#
# A build that fails must stop oracle.sh with nix's message on stderr and
# nix's status, in every mode that builds an oracle. Before plan 1354's
# backlog fix, `printf ... "$(nix build ...)"` hid the failure: `which`
# printed "/bin/plantuml" and exited 0, and the drawing modes ran an empty
# path and exited 127 (burl-support S3).
#
# A positive control comes first: the stub nix that succeeds must be the
# one oracle.sh reaches, and its stand-in binary must run. Without it, a
# harness that never reached the build would pass every failure case.
# Exits 1 on any mismatch.
set -u
oracle=${1:-$(cd "$(dirname "$0")" && pwd)/oracle.sh}
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
mkdir -p "$t/ok" "$t/bad" "$t/store/bin"
printf '#!%s\necho "drawn $*"\n' "$BASH" > "$t/store/bin/plantuml"
printf '#!%s\necho "%s"\n' "$BASH" "$t/store" > "$t/ok/nix"
printf '#!%s\necho "error: stub: build of ${!#} failed" >&2\nexit 1\n' "$BASH" > "$t/bad/nix"
chmod +x "$t/store/bin/plantuml" "$t/ok/nix" "$t/bad/nix"
fail=0
# case NAME NIXDIR MODE WANT-RC WANT-STDOUT WANT-STDERR-GREP
case_() {
  local out err rc
  out=$(env -u PLANTUML -u PLANTUML_PICTURE PATH="$t/$2:$PATH" "$BASH" "$oracle" "$3" < /dev/null 2> "$t/err"); rc=$?
  err=$(cat "$t/err")
  if [ "$rc" = "$4" ] && [ "$out" = "$5" ] && { [ -z "$6" ] || grep -qF -- "$6" "$t/err"; }; then
    printf '%-22s PASS\n' "$1"
  else
    printf '%-22s FAIL: rc %s (want %s), stdout [%s] (want [%s]), stderr [%s]\n' "$1" "$rc" "$4" "$out" "$5" "$err"; fail=1
  fi
}
case_ ok-which          ok  which          0 "$t/store/bin/plantuml" ""
case_ ok-picture-which  ok  picture-which  0 "$t/store/bin/plantuml" ""
case_ ok-utxt           ok  utxt           0 "drawn -tutxt -pipe" ""
case_ ok-svg            ok  svg            0 "drawn -tsvg -pipe" ""
for m in which picture-which version picture-version utxt svg svg-classic syntax check; do
  case_ "bad-$m" bad "$m" 1 "" "error: stub: build of"
done
PLANTUML_PICTURE_VERSION=9.9 case_ bad-version-name ok picture-which 2 "" "no picture oracle 9.9"
exit $fail
