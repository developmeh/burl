#!/usr/bin/env bash
# mcp-mutants.sh <mod dir>: removes each guarantee of hooks/mcp.ts, and of the
# seat tools' "not connected" refusal (plan 2270 SEAT-BIND), from a copy of the
# mod and requires `claude plugin test` on the copy to FAIL, naming the test
# that guards it. A guarantee whose removal leaves the suite green is not tested.
# A mutation that changes nothing is itself a failure (its pattern went stale).
# Needs `claude` on PATH (GNU sed).
set -u
mod=${1:?usage: mcp-mutants.sh <mod dir>}
killed=0; missed=0
run() { # <name substring> <sed -z expression> [file under hooks/, default mcp.ts]
  want=$1; expr=$2; file=hooks/${3:-mcp.ts}
  work=$(mktemp -d); cp -R "$mod" "$work/mod"; chmod -R u+w "$work/mod"
  sed -z "$expr" "$mod/$file" > "$work/mod/$file"
  if cmp -s "$mod/$file" "$work/mod/$file"; then
    echo "FAIL mutant for '$want' changed nothing: $expr"; missed=$((missed + 1)); rm -rf "$work"; return
  fi
  out=$(claude plugin test "$work/mod" 2>&1); rc=$?
  if [ $rc -ne 0 ] && printf '%s\n' "$out" | grep -q "^(fail).*$want"; then
    echo "ok   mutant killed: $want"; killed=$((killed + 1))
  else
    echo "FAIL mutant not killed by '$want' (rc=$rc): $expr"; printf '%s\n' "$out" | grep '^(fail)' | head -3; missed=$((missed + 1))
  fi
  rm -rf "$work"
}
run 'never superseded' "s/pair.startsWith('BURL_MOD_NOTEBOOK=')/pair.startsWith('BURL_NOPE=')/"
run 'never superseded' "s/server.kind === 'mod'\n        ? 'mod'\n        : /false\n        ? 'mod'\n        : /"
# shellcheck disable=SC2016
run 'comes from the mapping' 's#binaryOfMaps(await io.read(`/proc/${pid}/maps`))#binaryOfMaps(await io.read(`/proc/${pid}/cmdline`))#'
run 'start times compare as numbers' "s/const started = Number(server.startedAt)/const started = server.startedAt as unknown as number/"
run 'never counted' "s/if (server.role === 'superseded') return false//"
run 'versions compare as numbers' 's/const d = (x\[i\] ?? 0) - (y\[i\] ?? 0)/const d = String(x[i] ?? 0).localeCompare(String(y[i] ?? 0))/'
run 'classifies exactly' 's/return order !== null \&\& order < 0/return order !== null \&\& order <= 0/'
run 'older is stale' 's/return order !== null \&\& order < 0/return order !== null \&\& order > 0/'
# SEAT-BIND: the refusal says to reconnect in /mcp, and bind_todo uses it.
# shellcheck disable=SC2016
run 'bind_todo says the server was not reached' 's#reconnect it with /mcp, then retry#try again once it is connected#' call.ts
# shellcheck disable=SC2016
run 'bind_todo says the server was not reached' 's#refusal: notConnected(server, '"'"'Nothing is bound.'"'"')#refusal: `${server} could not be reached. Nothing is bound.`#' register.tsx
# shellcheck disable=SC2016
run 'say to reconnect it with /mcp' 's#deny: notConnected(server, '"'"'Nothing is waiting.'"'"')#deny: `${server} could not be reached. Nothing is waiting.`#' wait-hooks.ts
echo "$killed mutants killed, $missed not"
[ "$missed" = 0 ]
