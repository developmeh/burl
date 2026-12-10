# shellcheck shell=bash disable=SC2034
# right-col-world.sh: the fixed worlds the fleet pane's right column is
# drawn in by buildbox-watch-spec.sh, each a set of the globals right_col
# reads (plan 1352 S4d-2). Sourced after the watch script's functions.
# `world NAME` sets one; `WORLDS` lists them. The goldens in testdata/
# are right_col's bytes in each, captured from master's script before
# S4d-2 changed it (0689d465), so "today's pane is unchanged" is a
# comparison, not a claim.
WORLDS="free busy asleep unset"
world() {
  BOX_AT=1763414400 # 2025-11-17T21:20:00Z, drawn under TZ=UTC
  BOX_LINE="running m7a.4xlarge 13.58.80.159 up 2h05m"
  BOX_STAT="$(printf 'load 3.10 2.80 2.50\nmem 41G avail of 61G\ndisk 120G free (40%% used)')"
  BOX_JOBS="$(printf 'burl-backend-spec\nburl-coverage')"
  DESK_STAT=""; DESK_JOBS=""
  case $1 in
    free)
      DESK_STATE=free; DESK_LINE="$(grn free) $(dim 'nobody logged in, taking work')"
      DESK_STAT="$(printf 'load 1.20 0.90 0.70\nmem 25G avail of 31G\ndisk 300G free (35%% used)')"
      DESK_JOBS="burl-lint"; DESK_NEXT="$(grn desktop)" ;;
    busy)
      DESK_STATE=busy; DESK_LINE="$(yel 'logged in') $(dim 'taking no work')"
      DESK_STAT="$(printf 'load 4.00 3.00 2.00\nmem 10G avail of 31G\ndisk 300G free (35%% used)')"
      DESK_NEXT="build box $(dim '(Paul is logged in at the desktop)')" ;;
    asleep)
      DESK_STATE=asleep; DESK_LINE="$(dim "asleep (last stat 4m ago)")"
      DESK_NEXT="desktop after a wake $(dim '(build box if it does not answer in 2 min)')" ;;
    unset)
      DESK_STATE=none; DESK_LINE="$(dim "not set up yet")"; DESK_NEXT="build box" ;;
  esac
}
