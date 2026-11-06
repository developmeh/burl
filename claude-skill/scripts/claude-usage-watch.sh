#!/usr/bin/env bash
# Poll Claude Code subscription usage and render it for a tmux pane.
#
#   ./claude-usage-watch.sh            # refresh every 5 minutes
#   ./claude-usage-watch.sh --once     # print once and exit
#   ./claude-usage-watch.sh -n 600     # custom poll interval, in seconds
#   ./claude-usage-watch.sh --json     # raw API response, for scripting
#
# Reads the OAuth token Claude Code already stores in ~/.claude/.credentials.json
# and calls the same endpoint the in-session /usage command uses. That endpoint
# is undocumented, so treat a schema change as expected breakage, not a bug.
#
# The endpoint rate-limits aggressive polling, so the API is hit once every
# INTERVAL and failures back off from there. The pane itself redraws once a
# second to run the countdown. The last good reading is cached, so a transient
# failure shows stale numbers rather than a blank pane.

set -uo pipefail

CREDS="${CLAUDE_CREDENTIALS:-$HOME/.claude/.credentials.json}"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/claude-usage-watch.json"
ENDPOINT="https://api.anthropic.com/api/oauth/usage"
INTERVAL=300
BACKOFF_MAX=1800
MODE=watch
ESC=$(printf '\033')

while [ $# -gt 0 ]; do
    case "$1" in
        --once)        MODE=once ;;
        --json)        MODE=json ;;
        -n|--interval) INTERVAL="$2"; shift ;;
        -h|--help)     sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *)             echo "unknown option: $1" >&2; exit 2 ;;
    esac
    shift
done

# jq is not in the system profile on this box; fall back to the flake registry.
JQ_BIN="$(command -v jq || true)"
if [ -z "$JQ_BIN" ]; then
    while read -r out; do
        if [ -x "$out/bin/jq" ]; then JQ_BIN="$out/bin/jq"; break; fi
    done < <(nix build --no-link --print-out-paths nixpkgs#jq 2>/dev/null)
fi
if [ ! -x "$JQ_BIN" ]; then
    echo "need jq: brew install jq (macOS), or your distribution's jq package" >&2
    exit 3
fi
jq_run() { "$JQ_BIN" "$@"; }

# Sets FETCH_JSON on success, FETCH_ERR on failure.
FETCH_JSON=""
FETCH_ERR=""
fetch() {
    local token body status
    FETCH_JSON=""; FETCH_ERR=""
    token="$(jq_run -r '.claudeAiOauth.accessToken // empty' "$CREDS" 2>/dev/null)"
    if [ -z "$token" ]; then
        FETCH_ERR="no OAuth token in $CREDS"
        return 1
    fi
    body="$(curl -sS --max-time 10 -w '\n%{http_code}' \
        -H "Authorization: Bearer $token" \
        -H "Content-Type: application/json" \
        "$ENDPOINT" 2>/dev/null)"
    status="${body##*$'\n'}"
    body="${body%$'\n'*}"
    case "$status" in
        200)
            FETCH_JSON="$body"
            mkdir -p "$(dirname "$CACHE")" 2>/dev/null
            printf '%s' "$body" >"$CACHE.tmp" 2>/dev/null && mv -f "$CACHE.tmp" "$CACHE" 2>/dev/null
            return 0 ;;
        401) FETCH_ERR="token expired or revoked - open a claude session to refresh it" ;;
        429) FETCH_ERR="rate limited - backing off" ;;
        "")  FETCH_ERR="no response (network down?)" ;;
        *)   FETCH_ERR="HTTP $status" ;;
    esac
    return 1
}

# Seconds -> "45s" / "4m12s" / "2h05m"
duration() {
    local s="$1"
    [ "$s" -lt 0 ] && s=0
    if   [ "$s" -lt 60 ];   then printf '%ds' "$s"
    elif [ "$s" -lt 3600 ]; then printf '%dm%02ds' $(( s / 60 )) $(( s % 60 ))
    else                         printf '%dh%02dm' $(( s / 3600 )) $(( (s % 3600) / 60 ))
    fi
}

# A file's mtime and an epoch's clock time, GNU's spelling first, then
# BSD's (macOS). GNU's -r reads a file and BSD's -c is not a format, so
# each falls through to the other on the system it does not fit.
mtime_of() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1"; }
clock_of() { date -d "@$1" '+%H:%M:%S' 2>/dev/null || date -r "$1" '+%H:%M:%S' 2>/dev/null; }

pane_width() {
    local w
    w="${COLUMNS:-$(tput cols 2>/dev/null || echo 60)}"
    [ "$w" -gt 24 ] 2>/dev/null || w=60
    echo "$w"
}

# Renders just the limit bars. Costs one jq, so it runs per poll, not per second.
render() {
    # shellcheck disable=SC2016 # the $ names are jq variables, not the shell's
    jq_run -r --argjson w "$(pane_width)" --arg esc "$ESC" '
      def bar(pct):
        ($w - 28) as $n
        | (if $n < 6 then 6 else $n end) as $n
        | (((pct | tonumber) / 100 * $n) | floor) as $f
        | (if $f > $n then $n elif $f < 0 then 0 else $f end) as $f
        | ("=" * $f) + ("." * ($n - $f));

      def color(pct):
        $esc + (if   pct >= 90 then "[31m"
                elif pct >= 70 then "[33m"
                else                "[32m" end);

      def reset: $esc + "[0m";
      def dim:   $esc + "[90m";

      def pad(s; n): (s | tostring) as $s
        | if ($s | length) >= n then $s else $s + (" " * (n - ($s | length))) end;

      def resets_in(ts):
        if ts == null then "" else
          (((ts[0:19] + "Z") | fromdate) - now) as $s
          | if   $s <= 0     then "now"
            elif $s < 3600   then "\(($s / 60) | floor)m"
            elif $s < 86400  then "\(($s / 3600) | floor)h\((($s % 3600) / 60) | floor)m"
            else                  "\(($s / 86400) | floor)d\((($s % 86400) / 3600) | floor)h" end
        end;

      def row(name; pct; ts):
        pad(name[0:12]; 12) + " "
        + color(pct) + bar(pct) + reset
        + " " + ((pct | round | tostring) | (" " * (3 - length)) + .) + "%"
        + (resets_in(ts) | if . == "" then "" else "  " + dim + . + reset end);

      [ (.limits // [])[]
        | select(.percent != null)
        | row(
            if   .kind == "session"       then "session 5h"
            elif .kind == "weekly_all"    then "week all"
            elif .kind == "weekly_scoped" then "week " + ((.scope.model.display_name // "?") | ascii_downcase)
            else .kind end;
            .percent; .resets_at)
      ]
      + ( if (.extra_usage.is_enabled // false)
          then [ row("credits"; (.extra_usage.utilization // 0); null) ]
          else [] end )
      | .[]
    ' <<<"$1"
}

# header <reading-epoch> <seconds-to-next-poll> <stale:yes|no> <err>
header() {
    local at="$1" remain="$2" stale="$3" err="$4" left right pad width
    width="$(pane_width)"
    left="claude usage"
    if [ "$stale" = yes ]; then
        right="stale $(duration $(( $(date +%s) - at )))"
        [ "$remain" = "-" ] || right="$right - retry in $(duration "$remain")"
    else
        right="$(clock_of "$at")"
        [ "$remain" = "-" ] || right="$right - next in $(duration "$remain")"
    fi
    pad=$(( width - ${#left} - ${#right} ))
    [ "$pad" -lt 1 ] && pad=1

    if [ "$stale" = yes ]; then
        printf '\033[1m%s\033[0m%*s\033[33m%s\033[0m\n' "$left" "$pad" "" "$right"
        printf '\033[90m%s\033[0m\n\n' "$err"
    else
        printf '\033[1m%s\033[0m%*s\033[90m%s\033[0m\n\n' "$left" "$pad" "" "$right"
    fi
}

case "$MODE" in
    json)
        if fetch; then printf '%s\n' "$FETCH_JSON"; else echo "$FETCH_ERR" >&2; exit 1; fi
        ;;
    once)
        if fetch; then
            header "$(date +%s)" - no ""
            render "$FETCH_JSON"
        elif [ -s "$CACHE" ]; then
            header "$(mtime_of "$CACHE")" - yes "$FETCH_ERR"
            render "$(cat "$CACHE")"
            exit 1
        else
            printf '\033[1mclaude usage\033[0m\n\n\033[31m%s\033[0m\n' "$FETCH_ERR"
            exit 1
        fi
        ;;
    watch)
        trap 'printf "\033[?25h\n"; exit 0' INT TERM
        printf '\033[?25l'

        fails=0; next_at=0; got_at=0; bars=""; stale=no; err=""
        while true; do
            now="$(date +%s)"
            if [ "$now" -ge "$next_at" ]; then
                if fetch; then
                    bars="$(render "$FETCH_JSON")"
                    got_at="$now"; fails=0; stale=no; err=""
                    nap="$INTERVAL"
                else
                    fails=$(( fails + 1 )); err="$FETCH_ERR"; stale=yes
                    if [ -z "$bars" ] && [ -s "$CACHE" ]; then
                        bars="$(render "$(cat "$CACHE")")"
                        got_at="$(mtime_of "$CACHE")"
                    fi
                    # Back off so one 429 does not turn into a 429 loop.
                    nap=$(( INTERVAL * (1 << (fails < 4 ? fails : 4)) ))
                    [ "$nap" -le "$BACKOFF_MAX" ] || nap="$BACKOFF_MAX"
                fi
                next_at=$(( now + nap ))
            fi

            frame="$(header "$got_at" $(( next_at - $(date +%s) )) "$stale" "$err")"
            if [ -n "$bars" ]; then
                printf '\033[H\033[2J%s%s\n' "$frame" "$bars"
            else
                printf '\033[H\033[2J%s\033[31m%s\033[0m\n' "$frame" "$err"
            fi
            sleep 1
        done
        ;;
esac
