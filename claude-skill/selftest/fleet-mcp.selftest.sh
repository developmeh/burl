#!/usr/bin/env bash
# Selftest for scripts/fleet-mcp.sh in a stub world (see lib.sh). It checks the
# safety guarantees first (read-only: no zellij call but the listing, no kill,
# no burl-mcp ever executed, notebooks opened read-only), then the reading.
# `--mutants` removes each guarantee from a copy and requires its check to fail.
set -u
here=$(cd "$(dirname "$0")" && pwd)
S=${FLEET_SCRIPT_DIR:-$here/../scripts}
# shellcheck source=lib.sh
. "$here/lib.sh"

if [ "${1-}" = --mutants ]; then
  mutants_run "$here/fleet-mcp.selftest.sh" "$S" <<'ENDM'
fleet-mcp.sh~s|^installed=\$(fleet_mcp_installed)|installed=$(fleet_mcp_installed); zellij action write-chars x|~no-zellij-side-effect
fleet-mcp.sh~s|^iv=\(.*\)$|iv=\1; "$installed" --version >/dev/null 2>\&1|~never-executes-burl-mcp
fleet-lib.sh~s|^      case \$exe in \*/bin/burl-mcp\*) ;; \*) continue ;; esac|&; kill "$p" 2>/dev/null|~never-signals-a-process
fleet-mcp.sh~s/ -readonly//~notebooks-opened-read-only
fleet-mcp.sh~s/\[ "\$exe" != "\$installed" \]/false/~flags-a-stale-server
fleet-mcp.sh~s/\[ "\$role" = superseded \]/false/~superseded-is-not-stale
fleet-mcp.sh~s/^  exit 1$/  exit 0/~exit-1-on-stale
fleet-lib.sh~s/BURL_MOD_NOTEBOOK=/BURL_NOPE=/~mod-server-is-classified-by-environ
fleet-lib.sh~s|^      st=.*$|      st=$(ls -ld --time-style=+%s "$proc/$p" \| awk '{print $6}')|~newest-is-by-start-time-not-directory-mtime
fleet-lib.sh~s/-S "\$sd\/\$p.sock"/-e "$sd\/$p.sock"/~session-is-the-pid-with-a-socket
ENDM
  exit $?
fi

world_new "$(mktemp -d)"
cur=$(store_add aaaa 1.74.0); old=$(store_add bbbb 1.73.0)
ln -s "$cur" "$W/profile/bin/burl-mcp"
export FLEET_MCP_INSTALLED=$W/profile/bin/burl-mcp
nb=$W/lane.burl; plant=$W/plant.burl
sqlite3 "$nb" 'PRAGMA user_version=34; create table t(x);' ; sqlite3 "$plant" 'PRAGMA user_version=34; create table t(x);'
: >"$W/sqlite.log"
before=$(cksum "$nb" "$plant")

panes_add 3 lanes-1 5 lane-a
panes_add 3 lanes-1 6 lane-b
panes_add 4 lanes-2 7 lane-c
# lane-a: claude 810; burl.burl 1.74.0 (live), plantuml 1.73.0 (stale), an older
# burl.burl 1.73.0 left by a Reconnect (superseded); also a non-server child.
# The stale server is a REAL process, so a kill of it would be seen.
sleep 300 & LIVEPID=$!
proc_add 810 5 claude -n lane-a;                 sock_add 810
START=500 proc_add 811 5 "$cur" "$nb";           ln -s "$cur" "$W/proc/811/exe"
START=400 proc_add "$LIVEPID" 5 "$old" "$plant"; ln -s "$old" "$W/proc/$LIVEPID/exe"
START=100 proc_add 813 5 "$old" "$nb";           ln -s "$old" "$W/proc/813/exe"
MODENV=1 START=50 proc_add 815 5 "$old" "$nb"; ln -s "$old" "$W/proc/815/exe"
# /proc directory mtimes in the OPPOSITE order to start times: 813 (started first)
# looks newest by mtime, 811 (started last) oldest. Start time decides.
touch -d '2001-01-01' "$W/proc/811"; touch -d '2030-01-01' "$W/proc/813"
proc_add 814 5 bash;                             ln -s /bin/bash "$W/proc/814/exe"
# lane-b: one current server.
proc_add 820 6 claude -n lane-b;                 sock_add 820
START=300 proc_add 821 6 "$cur" "$nb";           ln -s "$cur" "$W/proc/821/exe"
# A mod server (BURL_MOD_NOTEBOOK in its environment) whose argv is exactly a
# burl-burl server's and which started BEFORE it: the oldest of its notebook, yet
# never superseded. Current binary here, stale one in lane-a.
MODENV=1 START=10 proc_add 822 6 "$cur" "$nb";  ln -s "$cur" "$W/proc/822/exe"
# lane-c: a stale server in a pane that runs no session (no socket).
START=300 proc_add 831 7 "$old" "$nb";           ln -s "$old" "$W/proc/831/exe"
: >"$W/socks/831.sock"   # a plain file named like a socket: not a session

run() { rc=0; out=$("${TBASH:-bash}" "$S/fleet-mcp.sh" "$@" 2>"$W/err") || rc=$?; err=$(cat "$W/err"); }
has() { printf '%s\n' "$out" | grep -q "$1"; }
row() { printf '%s\n' "$out" | grep " $1 " | head -1; }

# --- safety first ---
run
no_side_effects no-zellij-side-effect
[ ! -e "$W/burl-mcp-ran" ] && ok never-executes-burl-mcp || bad never-executes-burl-mcp "a burl-mcp binary was run"
kill -0 "$LIVEPID" 2>/dev/null && ok never-signals-a-process || bad never-signals-a-process "the stale server (pid $LIVEPID) is gone"
if [ -s "$W/sqlite.log" ] && ! grep -qv -- '-readonly' "$W/sqlite.log"; then ok notebooks-opened-read-only
else bad notebooks-opened-read-only "sqlite3 calls: $(tr '\n' ';' <"$W/sqlite.log")"; fi
[ "$(cksum "$nb" "$plant")" = "$before" ] && ok notebooks-unchanged || bad notebooks-unchanged "bytes changed"
run extra-arg
[ "$rc" = 2 ] && ok takes-no-arguments || bad takes-no-arguments "rc=$rc"

# --- the reading ---
run
[ "$rc" = 1 ] && ok exit-1-on-stale || bad exit-1-on-stale "rc=$rc"
r=$(row "$LIVEPID"); case $r in *STALE*) ok flags-a-stale-server ;; *) bad flags-a-stale-server "row: '$r'" ;; esac
r=$(row 811); case $r in *STALE* | *SUPERSEDED*) bad current-server-unflagged "row: '$r'" ;; *1.74.0*) ok current-server-unflagged ;; *) bad current-server-unflagged "row: '$r'" ;; esac
r=$(row 813); case $r in *SUPERSEDED*) case $r in *STALE*) bad superseded-is-not-stale "row: '$r'" ;; *) ok superseded-is-not-stale ;; esac ;; *) bad superseded-is-not-stale "not marked: '$r'" ;; esac
# A mod server with a burl-burl server's argv, older than it, is never superseded
# and is named as the mod's; a stale one is flagged and its fix names the mod's
# own server, not burl-burl's.
r=$(row 822); case $r in *SUPERSEDED*) bad mod-server-is-classified-by-environ "superseded by a burl-burl-identical argv: '$r'" ;; *"burl mod"*) ok mod-server-is-classified-by-environ ;; *) bad mod-server-is-classified-by-environ "not named as the mod's: '$r'" ;; esac
r=$(row 815); case $r in *"STALE MOD SERVER"*) ok flags-a-stale-mod-server ;; *) bad flags-a-stale-mod-server "row: '$r'" ;; esac
has "plugin:burl:notebook" && ok stale-mod-fix-names-the-mods-server || bad stale-mod-fix-names-the-mods-server "no plugin:burl:notebook in the fix"
# Start time, not directory mtime: 811 started last (mtime oldest), 813 first (mtime newest).
r=$(row 811); case $r in *SUPERSEDED*) bad newest-is-by-start-time-not-directory-mtime "811, started last, was superseded: '$r'" ;; *) ok newest-is-by-start-time-not-directory-mtime ;; esac
printf '%s\n' "$out" | grep -q ' 814 ' && bad lists-only-burl-mcp "a bash child was listed" || ok lists-only-burl-mcp
printf '%s\n' "$out" | grep -q ' 831 ' && bad session-is-the-pid-with-a-socket "a pane with no session socket was listed" || ok session-is-the-pid-with-a-socket
has "lane-a.*terminal_5.*Reconnect" && ok prints-the-fix-with-pane || bad prints-the-fix-with-pane "$out"
has "2 stale" && ok counts-live-stale-only || bad counts-live-stale-only "$(printf '%s\n' "$out" | tail -4)"
has "v34" && ok shows-user-version || bad shows-user-version "no v34"

# --- absence control: a fleet with nothing stale reports clean ---
for d in 811 "$LIVEPID" 813 814 815 810 831 ; do rm -rf "${W:?}/proc/$d"; done
rm -f "$W/socks/810.sock"
run
if [ "$rc" = 0 ] && ! has STALE && has "0 stale"; then ok clean-fleet-exits-0; else bad clean-fleet-exits-0 "rc=$rc out: $out"; fi

# --- no /proc: refuse and say so ---
rc=0; out=$(BURL_PROC_DIR=$W/none "${TBASH:-bash}" "$S/fleet-mcp.sh" 2>&1) || rc=$?
[ "$rc" = 1 ] && printf '%s' "$out" | grep -q '/proc' && ok refuses-without-proc || bad refuses-without-proc "rc=$rc $out"

world_end
finish
