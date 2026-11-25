#!/usr/bin/env bash
# Parity of the two burl-mcp classifiers. The fleet board's TypeScript
# (claude-mod/hooks/mcp.ts) and fleet-lib.sh's fleet_mcp_marked cannot share code,
# so both are pinned to ONE answer: claude-mod/tests/fixtures/mcp-rows.ts holds
# the rows a fixed fleet must produce. tests/mcp.test.ts builds that fleet in
# TypeScript; this builds the same one as a fake /proc and requires the bash side
# to print the same rows. FLEET_MCP_ROWS names the fixture (default: the
# checkout's). `--mutants` runs the bash classifier broken and requires a
# difference.
set -u
here=$(cd "$(dirname "$0")" && pwd)
S=${FLEET_SCRIPT_DIR:-$here/../scripts}
# shellcheck source=lib.sh
. "$here/lib.sh"
rows_file=${FLEET_MCP_ROWS:-$here/../../claude-mod/tests/fixtures/mcp-rows.ts}

if [ "${1-}" = --mutants ]; then
  mutants_run "$here/fleet-mcp-parity.selftest.sh" "$S" <<'ENDM'
fleet-lib.sh~s/BURL_MOD_NOTEBOOK=/BURL_NOPE=/~parity-with-the-boards-rows
fleet-lib.sh~s/-gt 0 \] \&\& kind=mod/-gt 99 ] \&\& kind=mod/~parity-with-the-boards-rows
fleet-lib.sh~s/$7 + 0 > m\[k\] + 0/$7 "" > m[k] ""/~parity-with-the-boards-rows
ENDM
  exit $?
fi

[ -r "$rows_file" ] || { echo "FAIL fixture-is-readable: no $rows_file"; exit 1; }
want=$(sed -n '/^export const MCP_ROWS/,/^`/p' "$rows_file" | grep -E '^[0-9]+ ' | sort)
[ -n "$want" ] || { echo "FAIL fixture-has-rows: no rows in $rows_file"; exit 1; }
ref=$(sed -n "s/^export const MCP_REFERENCE = '\(.*\)'/\1/p" "$rows_file")

world_new "$(mktemp -d)"
cur=$(store_add aaaa 1.74.0); old=$(store_add bbbb 1.73.0)
nb=$W/lane.burl; plant=$W/plant.burl
panes_add 3 lanes-1 5 lane-a
panes_add 3 lanes-1 6 lane-b
proc_add 810 5 claude; sock_add 810
START=1000 proc_add 811 5 "$cur" "$nb"; ln -s "$cur" "$W/proc/811/exe"
START=400 proc_add 812 5 "$old" "$plant"; ln -s "$old" "$W/proc/812/exe"
START=999 proc_add 813 5 "$old" "$nb"; ln -s "$old" "$W/proc/813/exe"
proc_add 814 5 bash; ln -s /bin/bash "$W/proc/814/exe"
MODENV=1 START=50 proc_add 815 5 "$old" "$nb"; ln -s "$old" "$W/proc/815/exe"
proc_add 820 6 claude; sock_add 820
START=300 proc_add 821 6 "$cur" "$nb"; ln -s "$cur" "$W/proc/821/exe"
MODENV=1 START=10 proc_add 822 6 "$cur" "$nb"; ln -s "$cur" "$W/proc/822/exe"

# The bash side's rows, in the fixture's format. Stale is against the same
# reference version the fixture names, read off the store path like the board.
got=$(
  . "$S/fleet-lib.sh"
  fleet_mcp_marked | while IFS="$(printf '\t')" read -r _pane _title _cpid p exe nbk _st kind role; do
    v=$(fleet_mcp_version_of "$exe")
    if [ "$role" = superseded ]; then s=-
    elif [ "$v" = "$ref" ]; then s=current
    else s=stale; fi
    echo "$p $v ${nbk##*/} $kind $role $s"
  done | sort
)
if [ "$got" = "$want" ]; then ok parity-with-the-boards-rows
else bad parity-with-the-boards-rows "fleet-lib.sh printed:
$got
the board's fixture wants:
$want"; fi

world_end
finish
