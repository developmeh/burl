#!/usr/bin/env bash
# app-check.sh <pingnote>: the demo app does what demo/README.md says,
# with no CodeQL involved. Each planted bug is exploited, and each safe
# variant is shown to take the same input as data.
#
# Exit 0 when every behavior holds, 1 naming the first that does not.
# checks.codeql-cr-demo-app runs it on the built app, and on a program
# that does nothing, which must fail.
set -uo pipefail
app="$(realpath "${1:?usage: app-check.sh <pingnote>}")"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/notes"
echo "water the plants" >"$work/notes/todo"
echo "outside the notes directory" >"$work/secret.txt"

failed=0
# The output is captured before it is searched: with pipefail, a
# `grep -q` that stops reading early makes the pipeline report SIGPIPE.
run() { (cd "$work" && "$app" notes "$@" 2>&1); }
# expect <what> <line> <command args...>: a line of the output (stdout and
# stderr together) must equal <line>.
expect() {
  local what="$1" line="$2" out; shift 2
  out="$(run "$@")"
  if ! grep -qxF -- "$line" <<<"$out"; then
    echo "app-check: FAIL $what: no line '$line' from: pingnote notes $*" >&2
    failed=1
  fi
}
# refuse <what> <line> <command args...>: no line of the output may equal it.
refuse() {
  local what="$1" line="$2" out; shift 2
  out="$(run "$@")"
  if grep -qxF -- "$line" <<<"$out"; then
    echo "app-check: FAIL $what: a line '$line' from: pingnote notes $*" >&2
    failed=1
  fi
}

inject='a.test; echo INJECTED'
expect "unsafe ping runs the injected command" INJECTED ping "$inject"
expect "argument-array ping prints its input" "pong $inject" ping-argv "$inject"
refuse "argument-array ping runs nothing" INJECTED ping-argv "$inject"
expect "quoted ping prints its input" "pong $inject" ping-quoted "$inject"
refuse "quoted ping runs nothing" INJECTED ping-quoted "$inject"
expect "ping built in a variable runs the injected command" INJECTED ping-twice "$inject"
expect "the macro-written command runs the injected command" INJECTED echo "hi; echo INJECTED"
expect "unsafe find pastes the title into the SQL" \
  "DB.query: SELECT body FROM notes WHERE title = 'x' OR '1'='1'" find "x' OR '1'='1"
expect "find-param binds the title" "  bound: \"x' OR '1'='1\"" find-param "x' OR '1'='1"
expect "unchecked read leaves the notes directory" "outside the notes directory" read ../secret.txt
expect "checked read refuses" "[warn] not in the notes directory: ../secret.txt" read-checked ../secret.txt
refuse "checked read reads nothing" "outside the notes directory" read-checked ../secret.txt
expect "read-visible leaves the notes directory" "outside the notes directory" read-visible ../secret.txt

if (cd "$work" && "$app" notes read-checked ../secret.txt >/dev/null 2>&1); then
  echo "app-check: FAIL checked read exits 0 on a path outside the directory" >&2
  failed=1
fi

[ "$failed" -eq 0 ] || exit 1
echo "app-check: every planted behavior holds"
