#!/usr/bin/env bash
# Selftest for scripts/zpane.sh, in a stub world (see lib.sh): no real zellij.
# The guarantee: it reaches a pane in ANY tab (a fifth, a fourteenth) by pane
# id alone. It never walks tabs and never moves focus: every zellij call it
# makes is list-panes, or dump-screen/write-chars/write carrying --pane-id.
# `--mutants` restores a fixed tab walk, or drops the pane id, and requires
# the matching check to fail.
set -u
here=$(cd "$(dirname "$0")" && pwd)
S=${FLEET_SCRIPT_DIR:-$here/../scripts}
# shellcheck source=lib.sh
. "$here/lib.sh"

if [ "${1-}" = --mutants ]; then
  mutants_run "$here/zpane.selftest.sh" "$S" <<'ENDM'
zpane.sh~s|^dump() { zellij action dump-screen|dump() { for t in 1 2 3 4; do zellij action go-to-tab $t; done; zellij action dump-screen|~reaches-a-fourteenth-tab-without-moving-focus
zpane.sh~s|^zellij action write-chars --pane-id "\$pane" "\$first"|zellij action focus-next-pane; zellij action write-chars --pane-id "$pane" "$first"|~types-in-a-fourteenth-tab-without-moving-focus
zpane.sh~s|dump-screen --pane-id "\$pane"|dump-screen|~dump-is-by-pane-id
zpane.sh~s|write-chars --pane-id "\$pane" "\${text:1}"|write-chars "${text:1}"|~typing-is-by-pane-id
zpane.sh~s|write --pane-id "\$pane" 13|write 13|~typing-is-by-pane-id
zpane.sh~s/^  @dump) text=@dump ;;$/  @dump) text=@dump ;;\n  *) mode=--type; text=$2 ;;/;s/^  \*) echo "zpane.sh types nothing without.*$//~types-nothing-without-the-flag
zpane.sh~s/^if \[ "\$mode" = --type \] \&\& \[ "\$pane" = .*; then$/if false; then/~refuses-to-type-into-its-own-pane
ENDM
  exit $?
fi

world_new "$(mktemp -d)"
panes_add 1 lanes-1 5 "burl-first"
panes_add 14 lanes-14 91 "burl-audit2"
screen_set idle
run() { : >"$W/zellij.log"; : >"$W/typed"; rc=0; out=$("${TBASH:-bash}" "$S/zpane.sh" "$@" 2>"$W/err") || rc=$?; err=$(cat "$W/err"); }
# Every call is the listing, or an action carrying --pane-id for this pane.
only_by_id() {
  stray=$(grep -v '^action list-panes --tab$' "$W/zellij.log" | grep -v -- "--pane-id terminal_$2" || true)
  if [ -z "$stray" ] && grep -q -- "--pane-id terminal_$2" "$W/zellij.log"; then ok "$1"
  else bad "$1" "calls: $(tr '\n' ';' <"$W/zellij.log")"; fi
}

run 91 @dump
if [ "$rc" = 0 ] && printf '%s' "$out" | grep -q 'old conversation line'; then ok dumps-a-fourteenth-tab-pane
else bad dumps-a-fourteenth-tab-pane "rc=$rc out='$out' err='$err'"; fi
only_by_id reaches-a-fourteenth-tab-without-moving-focus 91
run burl-audit2 @dump
if [ "$rc" = 0 ] && printf '%s' "$out" | grep -q 'old conversation line'; then ok dumps-by-name-in-a-fourteenth-tab
else bad dumps-by-name-in-a-fourteenth-tab "rc=$rc out='$out' err='$err'"; fi
only_by_id dump-is-by-pane-id 91
if grep -q '^action dump-screen --pane-id terminal_91' "$W/zellij.log" && ! grep -qE 'go-to-tab|focus|query-tab|list-tabs' "$W/zellij.log"; then ok no-tab-walk
else bad no-tab-walk "calls: $(tr '\n' ';' <"$W/zellij.log")"; fi

run 91 --type "/clear"
if [ "$rc" = 0 ] && grep -q '^action write-chars --pane-id terminal_91 /' "$W/zellij.log" && grep -q '^action write --pane-id terminal_91 13' "$W/zellij.log" && grep -q '^action write-chars --pane-id terminal_91 clear' "$W/zellij.log"; then ok typing-is-by-pane-id
else bad typing-is-by-pane-id "rc=$rc err='$err' calls: $(tr '\n' ';' <"$W/zellij.log")"; fi
only_by_id types-in-a-fourteenth-tab-without-moving-focus 91

# Grants: typing needs --type. Bare text types nothing, and says so.
run 91 "/clear"
if [ "$rc" = 2 ] && ! grep -qE '^action write' "$W/zellij.log" && printf '%s' "$err" | grep -q -- '--type'; then ok types-nothing-without-the-flag
else bad types-nothing-without-the-flag "rc=$rc err='$err' calls: $(tr '\n' ';' <"$W/zellij.log")"; fi
run 91 --type
[ "$rc" = 2 ] && ! grep -qE '^action write' "$W/zellij.log" && ok type-flag-needs-text || bad type-flag-needs-text "rc=$rc"
# It will not type into its own pane (it may still read it).
: >"$W/zellij.log"; : >"$W/typed"; rc=0; out=$(ZELLIJ_PANE_ID=91 "${TBASH:-bash}" "$S/zpane.sh" 91 --type "/clear" 2>"$W/err") || rc=$?; err=$(cat "$W/err")
if [ "$rc" = 1 ] && ! grep -qE '^action write' "$W/zellij.log" && printf '%s' "$err" | grep -q 'this pane'; then ok refuses-to-type-into-its-own-pane
else bad refuses-to-type-into-its-own-pane "rc=$rc err='$err' calls: $(tr '\n' ';' <"$W/zellij.log")"; fi
: >"$W/zellij.log"; rc=0; out=$(ZELLIJ_PANE_ID=91 "${TBASH:-bash}" "$S/zpane.sh" 91 @dump 2>/dev/null) || rc=$?
[ "$rc" = 0 ] && printf '%s' "$out" | grep -q 'old conversation line' && ok may-still-read-its-own-pane || bad may-still-read-its-own-pane "rc=$rc"
world_end
finish
