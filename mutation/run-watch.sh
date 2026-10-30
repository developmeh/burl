#!/usr/bin/env bash
# Ask a burl question when an unattended mutation run stops (plan 310).
#
#   mutation/run-watch.sh            one probe; meant to run on a timer
#
# A supervised run on another box stops in one of three ways: the
# supervisor logs `STOP: ...` or `DONE: ...` and exits, or it is killed
# or the box reboots and nothing is logged at all. Its watchdog sees the
# group go and exits, writing only to a log on that box. The 2026-10-18
# stop sat unseen for 12 days that way. This probes the run from here
# over ssh and, when the run has stopped, raises ONE burl question per
# stopped run, asking what to do next.
#
# ## What one probe reads
#
# Two things the run already writes, so the run box needs no change:
# the supervisor's process group, which the watchdog logs as
# `watching pgid N`, and the last line of `supervisor.log`. A dead group
# whose last line is neither STOP nor DONE is a run that died without a
# word.
#
# ## Which way this fails
#
# A probe that cannot reach the box, or cannot read the run, is counted.
# After MUTWATCH_TRIES of them in a row it asks its own question, so an
# unreachable run never reads as a healthy one. Each question is
# recorded as asked only after burl-mcp says the write succeeded, so a
# failed write is retried on the next tick rather than lost. The cost is
# the other direction: a burl-mcp that commits the question and is then
# killed by its timeout before it replies has the question asked again
# next tick. Asking twice is the failure chosen over never asking. It is
# blind while this box sleeps (Paul accepted that, 2026-10-30, plan 310).
#
# ## Settings, from the environment
#
#   MUTWATCH_HOST    the run box, as ssh names it (default lenovo-server)
#   MUTWATCH_RUN     the run dir on it; default: the dir of the newest
#                    */supervisor.log under MUTWATCH_ROOT (default ~/mutation-run)
#   MUTWATCH_BURL    the notebook to ask in (default ~/repos/burl/burl.burl)
#   MUTWATCH_NOTE    the note the question goes on (default 310, the plan)
#   MUTWATCH_MCP     burl-mcp, at least 1.65.1 (default burl-mcp on PATH)
#   MUTWATCH_TRIES   failed probes in a row before asking (default 3)
#   MUTWATCH_STATE   where asked questions are recorded
#                    (default ${XDG_STATE_HOME:-~/.local/state}/burl-mutation-watch)
set -uo pipefail
HOST="${MUTWATCH_HOST:-lenovo-server}"
RUN="${MUTWATCH_RUN:-}"
ROOT="${MUTWATCH_ROOT:-mutation-run}"
BURL="${MUTWATCH_BURL:-$HOME/repos/burl/burl.burl}"
NOTE="${MUTWATCH_NOTE:-310}"
MCP="${MUTWATCH_MCP:-burl-mcp}"
TRIES="${MUTWATCH_TRIES:-3}"
STATE="${MUTWATCH_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/burl-mutation-watch}"
MCP_MIN=1.65.1
mkdir -p "$STATE"
say() { printf 'run-watch: %s\n' "$*"; }

# The remote half, sent to `bash -s` so the run box's login shell does
# not matter. It prints `run`, `pgid`, `group` and `last` lines, or
# `error` when it cannot find the run.
remote_probe() {
  cat <<EOF
r='$RUN'
# The newest supervisor.log, not the newest dir: a live run appends to
# its log, which leaves its dir's mtime alone, while writing any file
# into an older run's dir (its survivors.tsv) moves that dir's mtime.
if [ -z "\$r" ]; then
  r="\$(ls -t "\$HOME/$ROOT"/*/supervisor.log 2>/dev/null | head -n 1)"; r="\${r%/supervisor.log}"
fi
[ -n "\$r" ] && [ -f "\$r/supervisor.log" ] || { echo "error no supervisor.log under \${r:-\$HOME/$ROOT}"; exit 0; }
pg="\$(sed -n 's/.* watching pgid \([0-9][0-9]*\),.*/\1/p' "\$r/watchdog.log" 2>/dev/null | tail -n 1)"
[ -n "\$pg" ] || { echo "error no 'watching pgid' line in \$r/watchdog.log"; exit 0; }
echo "run \$r"
echo "pgid \$pg"
if kill -0 -- "-\$pg" 2>/dev/null; then echo "group alive"; else echo "group dead"; fi
echo "last \$(tail -n 1 "\$r/supervisor.log")"
EOF
}

json_str() {
  local s
  s="$(printf '%s' "$1" | tr -d '\000-\010\013\014\016-\037')"
  s="${s//\\/\\\\}"; s="${s//\"/\\\"}"; s="${s//$'\t'/\\t}"; s="${s//$'\r'/}"; s="${s//$'\n'/\\n}"
  printf '"%s"' "$s"
}

INIT='{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"run-watch","version":"1"}}}'

# The writer must be 1.65.1 or later, the release that fixed burl-mcp's
# save lock: an older one writing beside Paul's app could lose a write.
# A version that is not three numbers, such as `dev`, is refused too.
mcp_version_or_refuse() {
  local v
  v="$(printf '%s\n' "$INIT" | timeout 30 "$MCP" "$BURL" 2>/dev/null \
       | sed -n 's/.*"serverInfo":{[^}]*"version":"\([^"]*\)".*/\1/p' | head -n 1)"
  if ! printf '%s' "$v" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+$' \
     || [ "$(printf '%s\n' "$MCP_MIN" "$v" | sort -V | head -n 1)" != "$MCP_MIN" ]; then
    say "REFUSING -- $MCP reports version '${v:-none}', and asking needs $MCP_MIN or later."
    return 3
  fi
}

ask() {                            # ask <title> <option>...
  local title="$1" opts="" o out; shift
  for o in "$@"; do opts="$opts${opts:+,}$(json_str "$o")"; done
  mcp_version_or_refuse || return $?
  out="$(printf '%s\n' "$INIT" '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
    "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":{\"name\":\"burl_question_ask\",\"arguments\":{\"note_id\":$NOTE,\"kind\":\"single\",\"other\":true,\"title\":$(json_str "$title"),\"options\":[$opts]}}}" \
    | timeout 60 "$MCP" "$BURL" 2>&1)"
  if ! printf '%s\n' "$out" | grep '"id":2' | grep '"result"' | grep -qv '"isError":true'; then
    say "the question was not written; it is asked again next tick. burl-mcp said:"
    printf '%s\n' "$out" | grep '"id":2' | cut -c1-400
    return 4
  fi
  say "asked on note $NOTE: $title"
}

# A key is a file name, so one stopped run asks once however many ticks
# see it stopped.
key_of() { printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '_'; }

probe="$(remote_probe | ssh -o BatchMode=yes -o ConnectTimeout=20 "$HOST" bash -s 2>&1)"; rc=$?
field() { printf '%s\n' "$probe" | sed -n "s/^$1 //p" | head -n 1; }
failure=""
if [ "$rc" -ne 0 ]; then failure="ssh to $HOST exited $rc: $(printf '%s' "$probe" | tail -n 1)"
elif [ -n "$(field error)" ]; then failure="$(field error)"
elif [ -z "$(field group)" ]; then failure="the probe printed no group line: $(printf '%s' "$probe" | tail -n 1)"
fi

if [ -n "$failure" ]; then
  n=$(( $(cat "$STATE/failures" 2>/dev/null || echo 0) + 1 ))
  echo "$n" > "$STATE/failures"
  say "probe $n of $TRIES failed: $failure"
  [ "$n" -ge "$TRIES" ] || exit 0
  [ -e "$STATE/asked-unreachable" ] && exit 0
  ask "The mutation run on $HOST could not be read for $n probes in a row ($failure). What next?" \
      "Investigate: check that $HOST is up and the run dir is right" \
      "Leave it; the watch keeps probing and asks again after it next reads the run" \
    && : > "$STATE/asked-unreachable"
  exit $?
fi
# A probe that reads the run ends the outage, so a later one asks again.
rm -f "$STATE/failures" "$STATE/asked-unreachable"

run="$(field run)"; pgid="$(field pgid)"; last="$(field last)"
[ "$(field group)" = alive ] && { say "$run is running (pgid $pgid)"; exit 0; }

case "$last" in
  *" STOP: "*) kind=stopped ;;
  *" DONE: "*) kind=finished ;;
  *) kind=died ;;
esac
key="$STATE/asked-$(key_of "$HOST:$run:$pgid")"
[ -e "$key" ] && { say "$run $kind (pgid $pgid); already asked"; exit 0; }
case "$kind" in
  stopped) ask "The mutation run $run on $HOST stopped (pgid $pgid): \`$last\`. What next?" \
             "Resume it from the next mutant (START_AT)" "Investigate before deciding" "Leave it stopped" ;;
  finished) ask "The mutation run $run on $HOST finished (pgid $pgid): \`$last\`. What next?" \
             "Write survivors.tsv from its chunks and land it (slice 3)" "Investigate before deciding" "Leave it" ;;
  died) ask "The mutation run $run on $HOST died without a STOP or DONE line (pgid $pgid is gone; last line: \`$last\`), so it was killed or the box rebooted. What next?" \
             "Resume it from the next mutant (START_AT)" "Investigate before deciding" "Leave it stopped" ;;
esac && : > "$key"
