#!/usr/bin/env bash
# Selftest for scripts/fleet-pane.sh, in a stub world (see lib.sh): no real
# zellij is reachable. `bash fleet-pane.selftest.sh` checks the guarantees;
# `--mutants` removes each guarantee from a copy of the script and requires
# the matching check to fail. FLEET_SCRIPT_DIR picks the scripts under test.
set -u
here=$(cd "$(dirname "$0")" && pwd)
S=${FLEET_SCRIPT_DIR:-$here/../scripts}
# shellcheck source=lib.sh
. "$here/lib.sh"

if [ "${1-}" = --mutants ]; then
  mutants_run "$here/fleet-pane.selftest.sh" "$S" <<'ENDM'
fleet-lib.sh~s/if \[ "\$n" != 1 \]; then/if false; then/~refuses-several
fleet-lib.sh~s/if \[ "\$n" = 0 \]; then/if false; then/~refuses-none-and-names-titles
fleet-lib.sh~s/\$3 == w/index($3, w)/~exact-title-only
fleet-pane.sh~s|^fleet_pane_of "\$1"|zellij action write-chars x; fleet_pane_of "$1"|~no-side-effect-on-a-match
fleet-lib.sh~s|^fleet_panes() {|fleet_panes() { zellij action close-pane --pane-id 1;|~no-side-effect-on-a-match
zpane.sh~s/^pane=\$(fleet_pane_of "\$1") || exit 1$/pane=$(fleet_pane_of "$1")/~zpane-types-nothing-on-an-unresolved-name
fleet-lib.sh~s/^      if ! fleet_panes .*; then$/      if true; then/~a-digit-title-is-a-title-not-an-id
fleet-lib.sh~s/^    terminal_\*\[!0-9\]\* | terminal_) ;;$/    terminal_) ;;/~terminal-with-junk-is-not-an-id
ENDM
  exit $?
fi

world_new "$(mktemp -d)"
panes_add 0 "Tab #1" 0 "someone@host: ~/work/proj"
panes_add 0 "Tab #1" 120 "fleet-watch"
panes_add 3 lanes-8 127 "burl-gobuild"
panes_add 3 lanes-8 178 "burl-droid"
panes_add 4 lanes-9 159 "dup"
panes_add 5 lanes-10 161 "dup"
panes_add 5 lanes-10 162 "burl-droid-2"
panes_add 6 lanes-11 3 "554"
echo "7  7  plugin-tab  plugin_9  plugin  burl-gobuild" >>"$W/panes.txt"

run() { rc=0; out=$("${TBASH:-bash}" "$S/fleet-pane.sh" "$@" 2>"$W/err") || rc=$?; err=$(cat "$W/err"); }

run burl-gobuild
[ "$rc" = 0 ] && [ "$out" = terminal_127 ] && ok finds-one-match || bad finds-one-match "rc=$rc out='$out' err='$err'"
run "someone@host: ~/work/proj"
[ "$rc" = 0 ] && [ "$out" = terminal_0 ] && ok title-with-spaces-under-a-tab-with-a-space || bad title-with-spaces-under-a-tab-with-a-space "rc=$rc out='$out'"
run burl-droid
[ "$rc" = 0 ] && [ "$out" = terminal_178 ] && ok exact-title-only-control || bad exact-title-only-control "rc=$rc out='$out'"
run burl
if [ "$rc" = 1 ] && [ -z "$out" ] && printf '%s' "$err" | grep -q "no pane is titled 'burl'"; then ok exact-title-only
else bad exact-title-only "a prefix of several titles answered: rc=$rc out='$out' err='$err'"; fi
run nonesuch
if [ "$rc" = 1 ] && [ -z "$out" ] && printf '%s' "$err" | grep -q "no pane is titled 'nonesuch'" && printf '%s' "$err" | grep -q "burl-gobuild"; then ok refuses-none-and-names-titles
else bad refuses-none-and-names-titles "rc=$rc out='$out' err='$err'"; fi
run dup
if [ "$rc" = 1 ] && [ -z "$out" ] && printf '%s' "$err" | grep -q 'terminal_159' && printf '%s' "$err" | grep -q 'terminal_161'; then ok refuses-several
else bad refuses-several "rc=$rc out='$out' err='$err'"; fi
run
[ "$rc" = 2 ] && ok usage-exits-2 || bad usage-exits-2 "rc=$rc"
run 161
[ "$rc" = 0 ] && [ "$out" = terminal_161 ] && ok an-id-passes-through || bad an-id-passes-through "rc=$rc out='$out'"
# A plugin pane carrying the name is not a session.
run burl-gobuild
[ "$out" = terminal_127 ] && ok plugin-panes-are-not-sessions || bad plugin-panes-are-not-sessions "out='$out'"

# A pane titled with digits is found by its title, never read as that pane id.
run 554
[ "$rc" = 0 ] && [ "$out" = terminal_3 ] && ok a-digit-title-is-a-title-not-an-id || bad a-digit-title-is-a-title-not-an-id "rc=$rc out='$out' err='$err'"
run terminal_554
[ "$rc" = 0 ] && [ "$out" = terminal_554 ] && ok terminal-n-is-an-id || bad terminal-n-is-an-id "rc=$rc out='$out'"
run terminal_5x
[ "$rc" = 1 ] && [ -z "$out" ] && ok terminal-with-junk-is-not-an-id || bad terminal-with-junk-is-not-an-id "rc=$rc out='$out'"
run 12x
[ "$rc" = 1 ] && [ -z "$out" ] && ok digits-and-letters-are-a-name || bad digits-and-letters-are-a-name "rc=$rc out='$out'"
no_side_effects no-side-effect-on-a-match

# zpane.sh takes a name too, and a name that matches nothing or several types
# NOTHING: the stub zellij must see only the listing.
: >"$W/zellij.log"
for nm in nonesuch dup; do
  rc=0; "${TBASH:-bash}" "$S/zpane.sh" "$nm" --type "/clear" >/dev/null 2>&1 || rc=$?
  [ "$rc" = 1 ] && ok "zpane-refuses-name-$nm" || bad "zpane-refuses-name-$nm" "rc=$rc"
done
no_side_effects zpane-types-nothing-on-an-unresolved-name
world_end
finish
