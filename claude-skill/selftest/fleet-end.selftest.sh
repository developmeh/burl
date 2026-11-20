#!/usr/bin/env bash
# Selftest for scripts/fleet-end.sh, in a stub world (see lib.sh): no real
# zellij, a fake /proc, real sockets in a scratch folder. The kill is the
# stub's: the fake process is a real sleep whose "environ" is a file, so what
# is checked is the decision. Guarantees: without --end nothing is killed and
# no pane closed; --end ends a session (the pid its socket is named for); a
# child that merely carries ZELLIJ_PANE_ID (a burl-mcp server) is refused and
# survives; the script's own pane is refused. `--mutants` removes each.
set -u
here=$(cd "$(dirname "$0")" && pwd)
S=${FLEET_SCRIPT_DIR:-$here/../scripts}
# shellcheck source=lib.sh
. "$here/lib.sh"

if [ "${1-}" = --mutants ]; then
  mutants_run "$here/fleet-end.selftest.sh" "$S" <<'ENDM'
fleet-end.sh~s/^if \[ "\$end" != 1 \]; then$/if false; then/~kills-nothing-without-the-end-grant
fleet-end.sh~s/^    --dry-run) end=0 ;;$/    --dry-run) end=1 ;;/~dry-run-kills-nothing
fleet-end.sh~s/^pid=""; end=0$/pid=""; end=1/~kills-nothing-without-the-end-grant
fleet-end.sh~s/^\[ -S "\$(fleet_sockdir)\/\$pid.sock" \] || /true || /~refuses-a-child-of-a-session
fleet-end.sh~s/^\[ "terminal_\$pane" != "terminal_\${ZELLIJ_PANE_ID:-}" \] || /true || /~refuses-its-own-pane
fleet-end.sh~s/^kill "\$pid"$/true/~end-kills-the-session-and-closes-the-pane
ENDM
  exit $?
fi

world_new "$(mktemp -d)"
# A session (pid with a socket) in pane 7 and its burl-mcp child in the same
# pane: real sleeps stand in for both, so a kill is observable. The fake /proc
# entry is the one the script reads; liveness is the fake entry, which the stub
# removes when the real process dies.
sleep 600 & SES=$!; sleep 600 & CHILD=$!
LIVEPID="$SES $CHILD"
# The script waits on "$proc/$pid" to go, so tie the fake entry to the real one.
proc_add "$SES" 7 claude -n lane-a; proc_add "$CHILD" 7 burl-mcp x.burl
sock_add "$SES"
# A zellij stub that closes nothing: it only logs, and the log says what closed.
alive() { kill -0 "$1" 2>/dev/null; }
run() { : >"$W/zellij.log"; rc=0; out=$("${TBASH:-bash}" "$S/fleet-end.sh" "$@" 2>"$W/err") || rc=$?; err=$(cat "$W/err"); }
closed() { grep -q '^action close-pane' "$W/zellij.log"; }

run "$SES"
if [ "$rc" = 0 ] && alive "$SES" && ! closed && printf '%s' "$out" | grep -q 'ending needs --end'; then ok kills-nothing-without-the-end-grant
else bad kills-nothing-without-the-end-grant "rc=$rc out='$out' err='$err'"; fi
run "$SES" --dry-run
if [ "$rc" = 0 ] && alive "$SES" && ! closed; then ok dry-run-kills-nothing; else bad dry-run-kills-nothing "rc=$rc out='$out'"; fi

run "$CHILD" --end
if [ "$rc" = 1 ] && alive "$CHILD" && alive "$SES" && ! closed && printf '%s' "$err" | grep -q 'not a claude session'; then ok refuses-a-child-of-a-session
else bad refuses-a-child-of-a-session "rc=$rc err='$err' child-alive=$(alive "$CHILD" && echo y || echo n)"; fi
run "$CHILD"
[ "$rc" = 1 ] && alive "$CHILD" && ok refuses-a-child-even-without-the-grant || bad refuses-a-child-even-without-the-grant "rc=$rc"

: >"$W/zellij.log"; rc=0; out=$(ZELLIJ_PANE_ID=7 "${TBASH:-bash}" "$S/fleet-end.sh" "$SES" --end 2>"$W/err") || rc=$?; err=$(cat "$W/err")
if [ "$rc" = 1 ] && alive "$SES" && ! closed && printf '%s' "$err" | grep -q 'this pane'; then ok refuses-its-own-pane
else bad refuses-its-own-pane "rc=$rc err='$err'"; fi

run notapid --end
[ "$rc" = 2 ] && ok usage-exits-2 || bad usage-exits-2 "rc=$rc"

# The grant, with the same session: it ends, and its pane closes. The fake
# /proc entry goes when the real process dies (a wait loop reads it).
( while alive "$SES"; do sleep 0.1; done; rm -rf "$W/proc/$SES" ) &
run "$SES" --end
if [ "$rc" = 0 ] && ! alive "$SES" && grep -q '^action close-pane --pane-id terminal_7$' "$W/zellij.log" && alive "$CHILD"; then ok end-kills-the-session-and-closes-the-pane
else bad end-kills-the-session-and-closes-the-pane "rc=$rc out='$out' err='$err' log=$(tr '\n' ';' <"$W/zellij.log")"; fi
world_end
finish
