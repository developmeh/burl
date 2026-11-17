#!/usr/bin/env bash
# shellcheck disable=SC1090,SC2034,SC2016
# buildbox-watch-spec.sh WATCH_SH [--mutants]: the fleet pane's build-box
# line (nix/fleetwatch/claude-buildbox-watch.sh, poll_box and
# stream_ctl; plan 1352 S4d-1, checks.burl-fleetwatch). The
# script is sourced for its functions only (FLEET_WATCH_FUNCTIONS_ONLY),
# under a HOME and XDG_CACHE_HOME of the spec's own, with aws a stub that
# prints a canned describe-instances answer and box-stream a stub that
# marks it ran: nothing reaches AWS, a box or nix.
#
#   - 2026-11-17's case: AWS lists the stopped m7a.2xlarge orphan before
#     the running box. The line shows the running box, and box-stream is
#     started for it.
#   - one running box, one stopped box: the line as before the fix.
#   - pending listed after stopped: pending wins.
#   - no box, and an aws error: as before.
# With --mutants, the ranking is replaced by the old `head -1` in a copy,
# and today's case must fail.
set -uo pipefail
watch_sh="$(readlink -f "${1:?claude-buildbox-watch.sh}")"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

spec() { # watch.sh -> 0 when every case holds
  (
    failed=0
    ok() { echo "ok: $1"; }
    bad() { echo "FAIL: $1: $2"; failed=1; }
    export HOME="$work/home" XDG_CACHE_HOME="$work/cache"
    mkdir -p "$HOME" "$work/cache/claude-buildbox-watch/box-stream/bin" "$work/bin"
    # aws: describe-instances prints $work/rows (or fails with AWS_FAIL);
    # spot prices print nothing.
    cat >"$work/bin/aws" <<A
#!$BASH
case "\$*" in
  *describe-instances*) [ ! -e "$work/fail" ] || { echo "An error occurred (RequestLimitExceeded)" >&2; exit 254; }; cat "$work/rows" ;;
esac
A
    printf '#!%s\ntouch "%s/stream.ran"; exec sleep 30\n' "$BASH" "$work" >"$work/cache/claude-buildbox-watch/box-stream/bin/box-stream"
    chmod +x "$work/bin/aws" "$work/cache/claude-buildbox-watch/box-stream/bin/box-stream"
    FLEET_WATCH_FUNCTIONS_ONLY=1 source "$1"
    set +e
    AWS_BIN="$work/bin/aws"
    plain() { sed 's/\x1b\[[0-9;]*m//g'; }
    box() { # rows -> BOX_STATE, $work/line
      printf '%b' "$1" >"$work/rows"
      rm -f "$work/fail"
      [ -z "${2:-}" ] || touch "$work/fail"
      BOX_STATE=""; BOX_LINE=""
      poll_box
      printf '%s\n' "$BOX_LINE" | plain >"$work/line"
    }
    up=2026-11-17T21:20:00+00:00

    # 2026-11-17: the stopped orphan listed first, the running box second.
    box "stopped\tm7a.2xlarge\tNone\t2026-11-17T11:08:00+00:00\nrunning\tm7a.4xlarge\t13.58.80.159\t$up\n"
    rm -f "$work/stream.ran"; STREAM_PID=""
    stream_ctl
    for _ in $(seq 50); do [ -e "$work/stream.ran" ] && break; sleep 0.1; done
    if [ "$BOX_STATE" = running ] && grep -q '^running m7a.4xlarge 13.58.80.159 up ' "$work/line" && [ -e "$work/stream.ran" ]; then
      ok "a stopped orphan listed before the running box: the line shows the running box, and box-stream starts"
    else
      bad "a stopped orphan listed first" "state $BOX_STATE, line [$(cat "$work/line")], box-stream $([ -e "$work/stream.ran" ] && echo started || echo 'not started')"
    fi
    [ -z "$STREAM_PID" ] || { kill "$STREAM_PID" 2>/dev/null; wait "$STREAM_PID" 2>/dev/null; STREAM_PID=""; }

    # One box, running, then stopped: the lines they had before the fix.
    box "running\tm7a.8xlarge\t13.58.80.159\t$up\n"
    if [ "$BOX_STATE" = running ] && grep -q '^running m7a.8xlarge 13.58.80.159 up ' "$work/line"; then ok "one running box: running, its type, address and age"; else bad "one running box" "[$(cat "$work/line")]"; fi
    box "stopped\tm7a.8xlarge\tNone\t$up\n"
    if [ "$BOX_STATE" = stopped ] && [ "$(cat "$work/line")" = "stopped m7a.8xlarge (disk only)" ]; then ok "one stopped box: stopped (disk only)"; else bad "one stopped box" "[$(cat "$work/line")]"; fi

    # Pending listed after stopped: the one starting is the one to show.
    box "stopped\tm7a.2xlarge\tNone\t$up\npending\tm7a.8xlarge\tNone\t$up\n"
    if [ "$BOX_STATE" = pending ]; then ok "a pending box listed after a stopped one: pending"; else bad "pending after stopped" "state $BOX_STATE"; fi

    # No box; an aws error.
    box ""
    if [ "$BOX_STATE" = none ] && [ "$(cat "$work/line")" = "not created" ]; then ok "no box: not created"; else bad "no box" "state $BOX_STATE, [$(cat "$work/line")]"; fi
    box "" fail
    if [ "$BOX_STATE" = unknown ] && grep -q '^aws error' "$work/line"; then ok "an aws error: says so, never no box"; else bad "an aws error" "state $BOX_STATE, [$(cat "$work/line")]"; fi
    exit $failed
  )
}

if spec "$watch_sh"; then echo "buildbox-watch-spec: every case holds"; else echo "buildbox-watch-spec: FAILED"; exit 1; fi
[ "${2:-}" = --mutants ] || exit 0

# The old ranking: the first row AWS lists.
awk '/^    row="\$\(printf .%s\\n. "\$row" \| awk -F/ { print "    row=\"$(printf '"'"'%s\\n'"'"' \"$row\" | head -1)\""; skip = 1; next }
     skip && /cut -f2-\)"$/ { skip = 0; next } !skip' "$watch_sh" >"$work/mutant.sh"
if cmp -s "$watch_sh" "$work/mutant.sh" || ! grep -q '"\$row" | head -1)"$' "$work/mutant.sh"; then echo "FAIL: mutant headone did not land"; exit 1; fi
if spec "$work/mutant.sh" >"$work/mlog" 2>&1; then echo "FAIL: mutant headone SURVIVED"; exit 1; fi
echo "ok: mutant headone: red ($(grep -m1 '^FAIL' "$work/mlog" | cut -c1-100))"
