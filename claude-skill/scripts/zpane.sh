#!/usr/bin/env bash
# zpane.sh <pane-id> [text | @dump]      (dump goes to ZPANE_DUMP, default stdout)
#
# Types <text> + Enter into another zellij pane, or dumps its screen, without
# moving anyone's focus. Needs zellij 0.45 or later (`--pane-id` on
# write-chars, write and dump-screen). <pane-id> is the number in
# terminal_<n>; a session's pane is ZELLIJ_PANE_ID in /proc/<pid>/environ.
#
# Use it only for what a message cannot do: `/clear`, `/rename <name>`,
# `/mcp`. Anything a session should READ goes over cross-session messaging.
#
# It refuses unless the target's prompt is empty. Text already in a prompt
# (a draft, or keys the owner typed) would be prefixed to ours: measured,
# "ok" + "/clear" arrived as the chat message "ok/clear" and nothing was
# cleared. And an empty prompt cannot be read directly, because Claude Code
# draws a greyed SUGGESTION in it and dump-screen drops the colour, so a
# suggestion reads exactly like typed text. So it PROBES: type the first
# character, and the line must then read as exactly that character (typing
# replaces a suggestion; a real draft reads "<draft><char>"). Otherwise it
# deletes its character and refuses.
#
# Not exercised against a live pane in this form: the probe logic is carried
# over from the zellij 0.43 version (which walked focus to the pane), and
# of the new calls only `dump-screen --pane-id` has been run (on the author's own pane). Try the
# typing path on a scratch pane first.
set -u
[ $# -ge 1 ] || { echo "usage: zpane.sh <pane-id> [text | @dump]" >&2; exit 2; }
pane="terminal_${1#terminal_}"
text="${2-}"

dump() { zellij action dump-screen --pane-id "$pane" ${1:+--path "$1"}; }

if [ "$text" = "@dump" ]; then
  dump "${ZPANE_DUMP:-}"
  exit $?
fi
[ -n "$text" ] || { echo "nothing to type" >&2; exit 2; }

prompt_line() {
  # The prompt glyph is followed by a NO-BREAK SPACE (U+00A0), which tr's
  # [:space:] does not strip: drop it explicitly. Its bytes come from
  # printf, because BSD sed reads `\xc2` as two letters.
  local nbsp
  nbsp=$(printf '\302\240')
  dump | grep "^❯" | tail -1 | sed "s/^❯//; s/$nbsp//g" | tr -d '[:space:]'
}

first=${text:0:1}
zellij action write-chars --pane-id "$pane" "$first" || { echo "REFUSED: no pane $pane" >&2; exit 1; }
sleep 0.4
got=$(prompt_line)
if [ "$got" != "$(printf %s "$first" | tr -d '[:space:]')" ]; then
  zellij action write --pane-id "$pane" 127
  echo "REFUSED: prompt in $pane was not empty (read \"$got\" after typing \"$first\")" >&2
  exit 1
fi
zellij action write-chars --pane-id "$pane" "${text:1}"
sleep 0.5
zellij action write --pane-id "$pane" 13
echo "typed into $pane"
