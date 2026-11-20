#!/usr/bin/env bash
# Selftest for scripts/fleet-refresh.sh in a stub world (see lib.sh): a stub
# zellij that models one prompt and a screen, the real zpane.sh and
# fleet-brief.sh, and a stub socket tool. Nothing here reaches a real pane. The
# grants and refusals come first: no --clear and nothing is typed, no --send
# and no kickoff goes, a busy or unreadable session is refused, a clear that is
# not seen to happen is not followed by a kickoff. `--mutants` removes each
# guarantee from a copy and requires the named check to fail.
set -u
here=$(cd "$(dirname "$0")" && pwd)
S=${FLEET_SCRIPT_DIR:-$here/../scripts}
# shellcheck source=lib.sh
. "$here/lib.sh"

if [ "${1-}" = --mutants ]; then
  mutants_run "$here/fleet-refresh.selftest.sh" "$S" <<'ENDM'
fleet-refresh.sh~s/nothing was typed or sent." >\&2; exit 1 ;;/nothing." >\&2 ;;/~refuses-a-busy-session
fleet-refresh.sh~s/refusing. Nothing was typed or sent." >\&2; exit 1 ;;/refusing." >\&2 ;;/~refuses-an-unreadable-screen
fleet-refresh.sh~s/^if \[ "\$clear" = 1 \]; then$/if true; then/~no-typing-without-the-grant
fleet-refresh.sh~s/if \[ "\$seen" != 1 \]; then/if false; then/~no-kickoff-unless-the-clear-is-seen
fleet-refresh.sh~s/ || { echo "\/clear was not typed (zpane.sh refused); no kickoff sent" >\&2; exit 1; }//~no-kickoff-after-a-refused-clear
fleet-refresh.sh~s/\[ "\$send" = 1 \] || { echo "kickoff not sent: it needs --send"; exit 0; }/true/~no-kickoff-without-the-send-grant
fleet-refresh.sh~s/if \[ "\$pane" = "terminal_\${ZELLIJ_PANE_ID:-}" \]; then/if false; then/~refuses-its-own-pane
fleet-refresh.sh~s/NOT restarted by the clear/restarted by the clear/~kickoff-says-mcp-is-kept
fleet-refresh.sh~s/at Paul's request/for you/~kickoff-is-labelled
fleet-refresh.sh~s/^  before=\$(body)$/  before=$(zellij action dump-screen --pane-id "$pane" 2>\/dev\/null | cksum)/;s/    after=\$(body)/    after=$(zellij action dump-screen --pane-id "$pane" 2>\/dev\/null | cksum)/~typing-alone-is-not-the-clear
fleet-refresh.sh~s/WITHOUT a \/clear: your context was NOT cleared (nothing was typed into your pane)/after \/clear: your context was cleared/~kickoff-without-clear-says-it-was-not-cleared
fleet-refresh.sh~s/  busy) echo "\$name (\$pane) is busy: Claude Code.s own status.*$/  busy) true ;;/~refuses-when-claude-codes-status-is-busy
ENDM
  exit $?
fi

world_new "$(mktemp -d)"
cc_send_stub
panes_add 3 lanes-1 5 lane-a
panes_add 3 lanes-1 6 dup
panes_add 3 lanes-1 7 dup
panes_add 3 lanes-1 8 me
for pair in "810 5" "820 6" "830 7" "840 8"; do set -- $pair; proc_add "$1" "$2" claude -n x; sock_add "$1"; done
export FLEET_REFRESH_WAIT=2
run() { rc=0; out=$("${TBASH:-bash}" "$S/fleet-refresh.sh" "$@" 2>"$W/err") || rc=$?; err=$(cat "$W/err"); }
reset() { : >"$W/zellij.log"; : >"$W/ccsend.log"; : >"$W/typed"; rm -f "$W"/sent.*; screen_set "${1:-idle}"; screen_cleared_set idle; }
typed_clear() { grep -q '^action write-chars --pane-id terminal_5 /$' "$W/zellij.log" && grep -q '^action write-chars --pane-id terminal_5 clear$' "$W/zellij.log"; }
enters() { grep -c '^action write --pane-id terminal_5 13$' "$W/zellij.log"; }

# --- no grants: plan only ---
reset idle; run lane-a 1234
[ "$rc" = 0 ] && printf '%s' "$out" | grep -q 'nothing was typed: /clear needs --clear' && printf '%s' "$out" | grep -q 'nothing was sent' && ok no-typing-without-the-grant || bad no-typing-without-the-grant "rc=$rc out='$out' err='$err'"
no_typing no-typing-without-the-grant-log
[ "$(sends)" = 0 ] && ok no-kickoff-without-the-send-grant-plan || bad no-kickoff-without-the-send-grant-plan "sends=$(sends)"

# --- refusals: busy, unreadable, own pane, several, bad id ---
reset busy; run lane-a 1234 --clear --send
if [ "$rc" = 1 ] && printf '%s' "$err" | grep -q 'is busy' && [ "$(sends)" = 0 ] && ! grep -qE '^action write' "$W/zellij.log"; then ok refuses-a-busy-session
else bad refuses-a-busy-session "rc=$rc sends=$(sends) err='$err' log=$(grep -E '^action write' "$W/zellij.log" | tr '\n' ';')"; fi
reset unknown; run lane-a 1234 --clear --send
if [ "$rc" = 1 ] && printf '%s' "$err" | grep -q 'cannot tell' && [ "$(sends)" = 0 ] && ! grep -qE '^action write' "$W/zellij.log"; then ok refuses-an-unreadable-screen
else bad refuses-an-unreadable-screen "rc=$rc sends=$(sends) err='$err'"; fi
reset idle; ZELLIJ_PANE_ID=8 run me 1234 --clear --send
[ "$rc" = 1 ] && printf '%s' "$err" | grep -q 'refusing to refresh myself' && [ "$(sends)" = 0 ] && ! grep -qE '^action write' "$W/zellij.log" && ok refuses-its-own-pane || bad refuses-its-own-pane "rc=$rc err='$err'"
reset idle; run dup 1234 --clear --send
[ "$rc" = 1 ] && [ "$(sends)" = 0 ] && ! grep -qE '^action write' "$W/zellij.log" && ok refuses-several || bad refuses-several "rc=$rc err='$err'"
run lane-a 12x4 --clear --send; [ "$rc" = 2 ] && ok refuses-a-non-numeric-handoff-id || bad refuses-a-non-numeric-handoff-id "rc=$rc"
run lane-a; [ "$rc" = 2 ] && ok usage-exits-2 || bad usage-exits-2 "rc=$rc"

# Claude Code's own status refuses too, though the screen reads idle; "shell"
# (a background shell) does not refuse.
mkdir -p "$W/sessions"; export FLEET_SESSIONS_DIR=$W/sessions
echo '{"pid":810,"status":"busy"}' >"$W/sessions/810.json"
reset idle; run lane-a 1234 --clear --send
if [ "$rc" = 1 ] && printf '%s' "$err" | grep -q "own status" && [ "$(sends)" = 0 ] && ! grep -qE '^action write' "$W/zellij.log"; then ok refuses-when-claude-codes-status-is-busy
else bad refuses-when-claude-codes-status-is-busy "rc=$rc sends=$(sends) err='$err'"; fi
echo '{"pid":810,"status":"shell"}' >"$W/sessions/810.json"
reset idle; run lane-a 1234 --clear --send
[ "$rc" = 0 ] && [ "$(sends)" = 1 ] && printf '%s' "$err" | grep -q 'background shell' && ok a-background-shell-does-not-refuse || bad a-background-shell-does-not-refuse "rc=$rc sends=$(sends) err='$err'"
echo '{"pid":810,"status":"idle"}' >"$W/sessions/810.json"

# --- the refresh itself (the presence the refusals are controls for) ---
reset idle; run lane-a 1234 --clear --send
if [ "$rc" = 0 ] && typed_clear && [ "$(enters)" = 1 ] && [ "$(sends)" = 1 ]; then ok clears-once-then-sends-one-kickoff
else bad clears-once-then-sends-one-kickoff "rc=$rc enters=$(enters) sends=$(sends) err='$err' out='$out'"; fi
clr=$(grep -n '^action write --pane-id terminal_5 13$' "$W/zellij.log" | head -1 | cut -d: -f1); snd=$(grep -n '^CCSEND$' "$W/zellij.log" | head -1 | cut -d: -f1)
[ -n "$clr" ] && [ -n "$snd" ] && [ "$clr" -lt "$snd" ] && ok kickoff-follows-the-clear || bad kickoff-follows-the-clear "enter at line '$clr', send at '$snd'"
k=$(cat "$W/sent.0" 2>/dev/null)
printf '%s' "$k" | grep -q "burl note 1234" && printf '%s' "$k" | grep -q 'complete:true' && ok kickoff-points-at-the-handoff || bad kickoff-points-at-the-handoff "$k"
printf '%s' "$k" | grep -q "at Paul's request" && ok kickoff-is-labelled || bad kickoff-is-labelled "$k"
printf '%s' "$k" | grep -q 'NOT restarted by the clear' && printf '%s' "$k" | grep -q 'fleet-mcp.sh' && ok kickoff-says-mcp-is-kept || bad kickoff-says-mcp-is-kept "$k"
grep -q '810.sock' "$W/ccsend.log" && ok kickoff-goes-to-the-named-session || bad kickoff-goes-to-the-named-session "$(cat "$W/ccsend.log")"

# --- a clear that is not seen is not followed by a kickoff ---
reset idle; rm -f "$W/screen_cleared.txt"; run lane-a 1234 --clear --send
[ "$rc" = 1 ] && typed_clear && [ "$(sends)" = 0 ] && printf '%s' "$err" | grep -q 'did not see the screen change' && ok no-kickoff-unless-the-clear-is-seen || bad no-kickoff-unless-the-clear-is-seen "rc=$rc sends=$(sends) err='$err'"
reset idle; screen_cleared_set busy; run lane-a 1234 --clear --send
[ "$rc" = 1 ] && [ "$(sends)" = 0 ] && ok no-kickoff-while-the-session-is-busy-after-the-clear || bad no-kickoff-while-the-session-is-busy-after-the-clear "rc=$rc sends=$(sends)"
# zpane refusing (a draft in the prompt): nothing is sent and Enter never goes.
reset idle; printf draft >"$W/typed"; run lane-a 1234 --clear --send
[ "$rc" = 1 ] && [ "$(sends)" = 0 ] && [ "$(enters)" = 0 ] && printf '%s' "$err" | grep -q 'zpane.sh refused' && ok no-kickoff-after-a-refused-clear || bad no-kickoff-after-a-refused-clear "rc=$rc sends=$(sends) enters=$(enters) err='$err'"

# Typing alone is not the clear: Enter never lands, so "/clear" just sits in the
# prompt. The screen differs from before (the typed text), the footer is idle,
# and still no kickoff may go.
reset idle; touch "$W/noenter"; run lane-a 1234 --clear --send
[ "$rc" = 1 ] && [ "$(sends)" = 0 ] && printf '%s' "$err" | grep -q 'did not see the screen change' && ok typing-alone-is-not-the-clear || bad typing-alone-is-not-the-clear "rc=$rc sends=$(sends) err='$err'"
rm -f "$W/noenter"
# --- one grant alone does only its half ---
reset idle; run lane-a 1234 --clear
[ "$rc" = 0 ] && typed_clear && [ "$(sends)" = 0 ] && printf '%s' "$out" | grep -q 'kickoff not sent' && ok --clear-alone-sends-nothing || bad no-kickoff-without-the-send-grant "rc=$rc sends=$(sends) out='$out'"
reset idle; run lane-a 1234 --send
[ "$rc" = 0 ] && [ "$(sends)" = 1 ] && ! grep -qE '^action write' "$W/zellij.log" && printf '%s' "$out" | grep -q 'NOT cleared' && ok --send-alone-types-nothing || bad no-typing-without-the-grant "rc=$rc sends=$(sends) out='$out'"
# The kickoff says what happened: cleared only when /clear was typed.
k=$(cat "$W/sent.0" 2>/dev/null)
if printf '%s' "$k" | grep -q 'WITHOUT a /clear' && printf '%s' "$k" | grep -q 'NOT cleared' && ! printf '%s' "$k" | grep -q 'your context was cleared'; then ok kickoff-without-clear-says-it-was-not-cleared
else bad kickoff-without-clear-says-it-was-not-cleared "$k"; fi
reset idle; run lane-a 1234 --clear --send
k=$(cat "$W/sent.0" 2>/dev/null)
printf '%s' "$k" | grep -q 'your context was cleared' && ok kickoff-with-clear-says-it-was-cleared || bad kickoff-with-clear-says-it-was-cleared "$k"

world_end
finish
