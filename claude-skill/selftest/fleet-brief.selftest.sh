#!/usr/bin/env bash
# Selftest for scripts/fleet-brief.sh in a stub world (see lib.sh): a stub
# zellij, a fake /proc, real sockets, a stub socket tool and a stub fleet-launch,
# so nothing here reaches a real pane or a real session. The grants come first:
# no --send and nothing is delivered, no --launch and nothing is launched, and
# a token is never forwarded. `--mutants` removes each guarantee from a copy
# and requires the named check to fail.
set -u
here=$(cd "$(dirname "$0")" && pwd)
S=${FLEET_SCRIPT_DIR:-$here/../scripts}
# shellcheck source=lib.sh
. "$here/lib.sh"

if [ "${1-}" = --mutants ]; then
  mutants_run "$here/fleet-brief.selftest.sh" "$S" <<'ENDM'
fleet-brief.sh~s/if \[ "\$send" != 1 \]; then/if false; then/~no-send-without-the-grant
fleet-brief.sh~s/env -u CLAUDE_CODE_MESSAGING_TOKEN //~never-forwards-a-token
fleet-brief.sh~s/ --no-auth; then/; then/~sends-with-the-no-auth-flag
fleet-brief.sh~s/^echo "cc-send failed/"$ccs" "$sock" "$text" --no-auth; echo "cc-send failed/~delivers-at-most-once
fleet-brief.sh~s/\[ "\$waited" -lt "\$wait" \] ||/[ "$waited" -lt 5 ] ||/~gives-up-at-the-deadline
fleet-brief.sh~s/if \[ "\$pane" = "terminal_\${ZELLIJ_PANE_ID:-}" \]; then/if false; then/~refuses-its-own-pane
fleet-brief.sh~s/if \[ -n "\$kind" \]; then/if true; then/~no-launch-without-the-grant
fleet-brief.sh~s/(brief it without --launch)" >&2; exit 1/(brief it without --launch)" >\&2/~no-second-launch
fleet-brief.sh~s/"\$size" -gt 0/"$size" -ge 0/~refuses-an-empty-brief
fleet-brief.sh~s/fleet_pane_of "\$name" >\/dev\/null; exit 1; fi/true; fi/~ambiguous-name-fails-at-once
ENDM
  exit $?
fi

world_new "$(mktemp -d)"
cc_send_stub
panes_add 3 lanes-1 5 lane-a
panes_add 3 lanes-1 6 lane-b
panes_add 4 lanes-2 7 dup
panes_add 4 lanes-2 8 dup
panes_add 4 lanes-2 9 me
panes_add 5 lanes-3 10 lane-late
for pair in "810 5" "820 6" "830 7" "840 8" "850 9"; do set -- $pair; proc_add "$1" "$2" claude -n x; sock_add "$1"; done
proc_add 860 10 claude -n lane-late   # its socket appears later
# A launch stub: records its call, then makes pane 11 'lane-new' with a session.
cat >"$W/launch.sh" <<ENDL
#!$BASH
echo "\$*" >> "$W/launch.log"
echo "5  5  lanes-3  terminal_11  terminal  \$2" >> "$W/panes.txt"
mkdir -p "$W/proc/870"; printf 'ZELLIJ_PANE_ID=11\0' > "$W/proc/870/environ"
perl -MIO::Socket::UNIX -e 'IO::Socket::UNIX->new(Local => \$ARGV[0], Listen => 1) or die; sleep 600' "$W/socks/870.sock" >/dev/null 2>&1 &
echo \$! >> "$W/launch.sockpid"
ENDL
chmod +x "$W/launch.sh"; export FLEET_LAUNCH=$W/launch.sh
brief=$W/brief.md
printf '%s\n' 'You are lane-a.' "Quote \"x\" and 'y', \$HOME, \`id\`, a backslash \\ done." '' 'Second paragraph.' >"$brief"
export FLEET_BRIEF_WAIT=1 FLEET_BRIEF_POLL=1
run() { rc=0; out=$("${TBASH:-bash}" "$S/fleet-brief.sh" "$@" 2>"$W/err") || rc=$?; err=$(cat "$W/err"); }

# --- the grants first ---
run lane-a "$brief"
[ "$rc" = 0 ] && [ "$(sends)" = 0 ] && printf '%s' "$out" | grep -q 'nothing was sent: delivery needs --send' && ok no-send-without-the-grant || bad no-send-without-the-grant "rc=$rc sends=$(sends) out='$out' err='$err'"
printf '%s' "$out" | grep -q '810.sock' && ok finds-the-socket-by-the-claude-pid || bad finds-the-socket-by-the-claude-pid "out='$out'"
[ ! -e "$W/launch.log" ] && ok no-launch-without-the-grant || bad no-launch-without-the-grant "fleet-launch ran: $(cat "$W/launch.log")"
no_typing never-types-into-a-pane

CLAUDE_CODE_MESSAGING_TOKEN=secret0123 run lane-a "$brief" --send
[ "$rc" = 0 ] && [ "$(sends)" = 1 ] && ok delivers-once-with-the-grant || bad delivers-once-with-the-grant "rc=$rc sends=$(sends) err='$err'"
cmp -s "$W/sent.0" <(printf '%s' "$(cat "$brief")") && ok delivers-the-brief-byte-for-byte || bad delivers-the-brief-byte-for-byte "differs: $(cat "$W/sent.0" 2>/dev/null)"
grep -q 'sock=.*/810.sock ' "$W/ccsend.log" && ok delivers-to-the-right-session || bad delivers-to-the-right-session "$(cat "$W/ccsend.log")"
grep -q -- '--no-auth' "$W/ccsend.log" && ok sends-with-the-no-auth-flag || bad sends-with-the-no-auth-flag "$(cat "$W/ccsend.log")"
grep -q 'token=none' "$W/ccsend.log" && ! grep -q -- '--token' "$W/ccsend.log" && ok never-forwards-a-token || bad never-forwards-a-token "$(cat "$W/ccsend.log")"
printf '%s' "$out" | grep -q 'not confirmed read' && ok says-delivery-is-not-a-read-receipt || bad says-delivery-is-not-a-read-receipt "out='$out'"

# --- a failing send is not retried, and does not claim delivery ---
: >"$W/ccsend.log"; FLEET_CC_SEND_REAL=$FLEET_CC_SEND
printf '%s\n' "#!$BASH" 'echo "sock=$1" >> "$W_DIR/ccsend.log"' 'exit 1' >"$W/bin/cc-fail"; chmod +x "$W/bin/cc-fail"
FLEET_CC_SEND=$W/bin/cc-fail run lane-a "$brief" --send
if [ "$rc" = 1 ] && [ "$(sends)" = 1 ] && printf '%s' "$err" | grep -q 'may NOT have been delivered'; then ok delivers-at-most-once
else bad delivers-at-most-once "rc=$rc sends=$(sends) err='$err'"; fi
: >"$W/ccsend.log"; rm -f "$W"/sent.*; export FLEET_CC_SEND=$FLEET_CC_SEND_REAL

# --- refusals ---
n0=$(sends)
SECONDS=0; FLEET_BRIEF_WAIT=5 run dup "$brief" --send; el=$SECONDS
[ "$rc" = 1 ] && [ "$(sends)" = "$n0" ] && printf '%s' "$err" | grep -q 'terminal_7' && printf '%s' "$err" | grep -q 'terminal_8' && ok refuses-several-and-names-them || bad refuses-several-and-names-them "rc=$rc err='$err'"
[ "$el" -le 2 ] && ok ambiguous-name-fails-at-once || bad ambiguous-name-fails-at-once "took ${el}s of a 5s wait"
SECONDS=0; FLEET_BRIEF_WAIT=1 run nonesuch "$brief" --send; el=$SECONDS
[ "$rc" = 1 ] && [ "$(sends)" = "$n0" ] && printf '%s' "$err" | grep -q 'gave up' && ok refuses-no-match-after-waiting || bad refuses-no-match-after-waiting "rc=$rc err='$err'"
[ "$el" -le 3 ] && ok gives-up-at-the-deadline || bad gives-up-at-the-deadline "took ${el}s for a 1s deadline"
ZELLIJ_PANE_ID=9 run me "$brief" --send
[ "$rc" = 1 ] && [ "$(sends)" = "$n0" ] && printf '%s' "$err" | grep -q 'this pane' && ok refuses-its-own-pane || bad refuses-its-own-pane "rc=$rc sends=$(sends) err='$err'"
: >"$W/empty.md"; run lane-a "$W/empty.md" --send
[ "$rc" = 1 ] && [ "$(sends)" = "$n0" ] && ok refuses-an-empty-brief || bad refuses-an-empty-brief "rc=$rc sends=$(sends) err='$err'"
head -c 100001 /dev/zero | tr '\0' x >"$W/big.md"; run lane-a "$W/big.md" --send
[ "$rc" = 1 ] && [ "$(sends)" = "$n0" ] && ok refuses-an-oversize-brief || bad refuses-an-oversize-brief "rc=$rc sends=$(sends)"
run lane-a "$W/none.md" --send; [ "$rc" = 1 ] && [ "$(sends)" = "$n0" ] && ok refuses-an-unreadable-brief || bad refuses-an-unreadable-brief "rc=$rc"
run lane-a; [ "$rc" = 2 ] && ok usage-exits-2 || bad usage-exits-2 "rc=$rc"
run lane-a "$brief" --launch nonsense; [ "$rc" = 2 ] && ok launch-takes-a-known-kind || bad launch-takes-a-known-kind "rc=$rc"
no_typing never-types-into-a-pane-after-refusals

# --- waits for a socket that has not appeared yet (the absence is the
# refusal above; this is the presence) ---
( sleep 2; perl -MIO::Socket::UNIX -e 'IO::Socket::UNIX->new(Local => $ARGV[0], Listen => 1) or die; sleep 600' "$W/socks/860.sock" ) &
LATEPID=$!
FLEET_BRIEF_WAIT=10 run lane-late "$brief" --send
[ "$rc" = 0 ] && grep -q '860.sock' "$W/ccsend.log" && ok waits-for-a-late-socket || bad waits-for-a-late-socket "rc=$rc err='$err' log=$(cat "$W/ccsend.log")"
[ ! -e "$W/launch.log" ] && ok no-launch-without-the-grant-after-misses || bad no-launch-without-the-grant "a miss (no such pane, no --launch) ran fleet-launch: $(cat "$W/launch.log")"

# --- --launch: only on its grant, once, and then briefs the new session ---
run lane-a "$brief" --launch lane --send
[ "$rc" = 1 ] && [ ! -e "$W/launch.log" ] && printf '%s' "$err" | grep -q 'already titled' && ok no-second-launch || bad no-second-launch "rc=$rc launch.log=$(cat "$W/launch.log" 2>/dev/null) err='$err'"
FLEET_BRIEF_WAIT=10 run lane-new "$brief" --launch lane --send
[ "$rc" = 0 ] && [ "$(wc -l <"$W/launch.log" | tr -d ' ')" = 1 ] && grep -q '^lane lane-new$' "$W/launch.log" && grep -q '870.sock' "$W/ccsend.log" && ok launches-once-then-briefs-the-new-session || bad launches-once-then-briefs-the-new-session "rc=$rc launch=$(cat "$W/launch.log" 2>/dev/null) log=$(cat "$W/ccsend.log") err='$err'"

kill "$LATEPID" 2>/dev/null; [ -f "$W/launch.sockpid" ] && kill $(cat "$W/launch.sockpid") 2>/dev/null
world_end
finish
