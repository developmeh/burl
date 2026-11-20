#!/usr/bin/env bash
# fleet-pane.sh <session-name>
#
# Prints the zellij pane id (terminal_<n>) of the session with that name, so
# zpane.sh, fleet-end.sh and a person need not ask a lane for its
# $ZELLIJ_PANE_ID. The name is the pane's title, which fleet-launch.sh sets.
#
# Grants: none. It only reads `zellij action list-panes --tab`, so it moves
# no focus and types nothing. It refuses on zero matches and on several, and
# names them: it never picks one.
#
# Exit: 0 one match (printed), 1 no match or several, 2 usage.
set -uo pipefail
case ${1:-} in '' | -h | --help) echo "usage: fleet-pane.sh <session-name>" >&2; exit 2 ;; esac
[ $# = 1 ] || { echo "usage: fleet-pane.sh <session-name>" >&2; exit 2; }
# shellcheck source=/dev/null
. "$(dirname "$0")/fleet-lib.sh"
fleet_pane_of "$1"
