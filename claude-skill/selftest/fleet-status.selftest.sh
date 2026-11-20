#!/usr/bin/env bash
# Selftest for scripts/fleet-status.sh in a stub world (see lib.sh). It is a
# read-only script, so the guarantees are what it must NOT do (no zellij call
# but the pane listing, in particular no screen read and no focus move; no
# signal; no burl-mcp run), then what it must read: state from the session's
# own file, a seat file only while its procStart matches, the MCP column from
# the live servers only. `--mutants` removes each guarantee from a copy and
# requires the named check to fail.
set -u
here=$(cd "$(dirname "$0")" && pwd)
S=${FLEET_SCRIPT_DIR:-$here/../scripts}
# shellcheck source=lib.sh
. "$here/lib.sh"

if [ "${1-}" = --mutants ]; then
  mutants_run "$here/fleet-status.selftest.sh" "$S" <<'ENDM'
fleet-status.sh~s|^installed=\$(fleet_mcp_installed)|installed=$(fleet_mcp_installed); zellij action dump-screen --pane-id terminal_5|~reads-no-pane-screens
fleet-lib.sh~s|^      case \$exe in \*/bin/burl-mcp\*) ;; \*) continue ;; esac|&; kill "$p" 2>/dev/null|~never-signals-a-process
fleet-status.sh~s/ \&\& \[ "\$(jq -r '.procStart \/\/ empty' "\$seatdir\/\$cpid.json" 2>\/dev\/null)" = "\$sproc" \]//~stale-seat-file-is-ignored
fleet-status.sh~s/\.status \/\/ "?"/.name \/\/ "?"/~state-is-claude-codes-status
fleet-status.sh~s/\[ "\$role" != superseded \]/true/~superseded-servers-are-not-counted
fleet-status.sh~s/\[ "\$exe" != "\$installed" \]/false/~flags-stale-mcp
fleet-lib.sh~s/-S "\$sd\/\$p.sock"/-e "$sd\/$p.sock"/~omits-panes-without-a-session
ENDM
  exit $?
fi

command -v jq >/dev/null 2>&1 || { echo "jq is required for this selftest"; exit 3; }
world_new "$(mktemp -d)"
cur=$(store_add aaaa 1.74.0); old=$(store_add bbbb 1.73.0)
ln -s "$cur" "$W/profile/bin/burl-mcp"; export FLEET_MCP_INSTALLED=$W/profile/bin/burl-mcp
mkdir -p "$W/sessions" "$W/seats"; export FLEET_SESSIONS_DIR=$W/sessions FLEET_SEATS_DIR=$W/seats
nb=$W/lane.burl
panes_add 3 lanes-1 5 lane-a
panes_add 3 lanes-1 6 lane-b
panes_add 4 lanes-2 7 lane-c
panes_add 4 lanes-2 8 shellpane
sleep 300 & LIVEPID=$!
# lane-a: busy, a matching seat, one current server.
proc_add 810 5 claude; sock_add 810
START=300 proc_add 811 5 "$cur" "$nb"; ln -s "$cur" "$W/proc/811/exe"
echo '{"pid":810,"procStart":"P810","status":"busy","name":"idle-sounding-name"}' >"$W/sessions/810.json"
echo '{"pid":810,"procStart":"P810","model":"claude-sonnet-5-5","binding":{"noteId":1599},"worktree":"~/repos/x-lane-a"}' >"$W/seats/810.json"
# lane-b: idle, a seat file from an EARLIER session (different procStart), one stale live server and
# an older superseded one, which is a real process so a kill would be seen.
proc_add 820 6 claude; sock_add 820
START=300 proc_add "$LIVEPID" 6 "$old" "$nb"; ln -s "$old" "$W/proc/$LIVEPID/exe"
START=100 proc_add 822 6 "$old" "$nb"; ln -s "$old" "$W/proc/822/exe"
echo '{"pid":820,"procStart":"P820","status":"idle","name":"busy-sounding-name"}' >"$W/sessions/820.json"
echo '{"pid":820,"procStart":"EARLIER","model":"claude-opus-5-5","binding":{"noteId":7777},"worktree":"~/repos/earlier-session"}' >"$W/seats/820.json"
# lane-c: a background shell, no seat file at all, no servers.
proc_add 830 7 claude; sock_add 830
echo '{"pid":830,"procStart":"P830","status":"shell","name":"c"}' >"$W/sessions/830.json"
# shellpane (8): no session socket: not a session.
proc_add 840 8 bash; : >"$W/socks/840.sock"   # a plain file named like a socket

run() { rc=0; out=$("${TBASH:-bash}" "$S/fleet-status.sh" "$@" 2>"$W/err") || rc=$?; err=$(cat "$W/err"); }
row() { printf '%s\n' "$out" | grep "^$1 " | head -1; }
run

no_side_effects reads-no-pane-screens
kill -0 "$LIVEPID" 2>/dev/null && ok never-signals-a-process || bad never-signals-a-process "pid $LIVEPID is gone"
[ ! -e "$W/burl-mcp-ran" ] && ok never-executes-burl-mcp || bad never-executes-burl-mcp "burl-mcp was run"
[ "$rc" = 0 ] && ok exits-0 || bad exits-0 "rc=$rc err='$err'"
run x; [ "$rc" = 2 ] && ok takes-no-arguments || bad takes-no-arguments "rc=$rc"
run

r=$(row lane-a); case $r in *busy*sonnet-5-5*1599*"ok (1)"*x-lane-a) ok matching-seat-gives-model-note-worktree ;; *) bad matching-seat-gives-model-note-worktree "row: '$r'" ;; esac
case $r in *busy*) ok state-is-claude-codes-status ;; *) bad state-is-claude-codes-status "row: '$r'" ;; esac
r=$(row lane-b)
case $r in *earlier-session* | *7777* | *opus-5-5*) bad stale-seat-file-is-ignored "an earlier session's seat was shown: '$r'" ;; *idle*) ok stale-seat-file-is-ignored ;; *) bad stale-seat-file-is-ignored "row: '$r'" ;; esac
case $r in *"STALE 1/1 1.73.0"*) ok superseded-servers-are-not-counted ;; *) bad superseded-servers-are-not-counted "row: '$r'" ;; esac
case $r in *STALE*) ok flags-stale-mcp ;; *) bad flags-stale-mcp "row: '$r'" ;; esac
r=$(row lane-c); case $r in *shell*none*) ok shows-a-background-shell-and-no-servers ;; *) bad shows-a-background-shell-and-no-servers "row: '$r'" ;; esac
printf '%s\n' "$out" | grep -q '^shellpane ' && bad omits-panes-without-a-session "a pane with no session was listed" || ok omits-panes-without-a-session
has3=$(printf '%s\n' "$out" | grep -c '^lane-'); [ "$has3" = 3 ] && ok one-row-per-session || bad one-row-per-session "rows: $has3"

# --- absence control: every server current, every session idle -> no STALE anywhere ---
for d in "$LIVEPID" 822; do rm -rf "${W:?}/proc/$d"; done
run
printf '%s\n' "$out" | grep -q '^lane-.*STALE' && bad no-stale-when-all-current "STALE shown: $out" || ok no-stale-when-all-current

world_end
finish
