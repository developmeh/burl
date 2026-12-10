#!/usr/bin/env bash
# One pane for the fleet: Claude usage, this box's resources, the check
# queue, the live lanes, the AWS build box, the desktop builder, and any
# other builder builders.toml lists.
#
#   ./claude-buildbox-watch.sh           # redraw every 2 s
#   ./claude-buildbox-watch.sh --once    # print once and exit
#
# Each source is polled on its own interval and cached, so the pane can
# redraw every 2 s without hammering anything:
#   Claude usage  every 300 s, through claude-usage-watch.sh --once (that
#                 endpoint rate-limits; its own cache covers failures)
#   build box     every 60 s, `aws ec2 describe-instances` with the
#                 burl-buildbox profile; its load, memory, disk and builds
#                 from the box's own kwike stream, with no ssh (below)
#   everything else (load, memory, disk, the check queue, lanes) every redraw
#
# The check queue is the holder line in ~/.claude/burl-slots/check, checked
# against /proc, plus every other check-kind burl-buildslot.sh still
# waiting. Lanes are the `claude -n <name>` processes.
#
# The box's stats come from box-stream (burl's nix/buildbox/box-stream.sh,
# plan 1272): while the box is running, this pane keeps one box-stream
# reading the box's kwike events over mTLS, and shows the newest
# buildbox.stat from it. Watching the box used to open ssh every 30 s, and
# the box's idle auto-down counts every ssh session as busy, so the pane
# kept the box awake. box-stream runs from a GC-rooted out-link, built
# once from ~/repos/burl; to take a newer one, delete the link
# (STREAM_LINK) and the next start builds it again.

set -uo pipefail

USAGE_WATCH="${USAGE_WATCH:-$HOME/repos/claude-usage-watch.sh}"
SLOTS="${BURL_SLOTS:-$HOME/.claude/burl-slots}"
BOX_PROFILE="${BOX_PROFILE:-burl-buildbox}"
BOX_REGION="${BOX_REGION:-us-east-2}"
BURL_REPO="${BURL_REPO:-$HOME/repos/burl}"
MODE=watch
[ "${1:-}" = --once ] && MODE=once

# aws is not in the system profile, so take it from nixpkgs through an
# out-link, which is a GC root: an unrooted store path is deleted by the
# next `nix-collect-garbage`, and the pane then read every poll's failure
# as "not created" (2026-11-07). Re-resolved whenever the binary is gone.
AWS_LINK="${XDG_CACHE_HOME:-$HOME/.cache}/claude-buildbox-watch/awscli2"
resolve_aws() {
    AWS_BIN="$(command -v aws || true)"
    [ -n "$AWS_BIN" ] && return 0
    mkdir -p "$(dirname "$AWS_LINK")"
    [ -x "$AWS_LINK/bin/aws" ] || nix build --out-link "$AWS_LINK" nixpkgs#awscli2 2>/dev/null
    [ -x "$AWS_LINK/bin/aws" ] && AWS_BIN="$AWS_LINK/bin/aws"
}
# Not for the spec, which sources this for its functions and sets AWS_BIN
# itself: the lookup could fetch awscli2 (burl-support, on S4d-1).
[ -n "${FLEET_WATCH_FUNCTIONS_ONLY:-}" ] || resolve_aws

# box-stream, the same way: an out-link, so a GC root, built from burl's
# packages.burl-box-stream when it is missing. Never run from the
# checkout itself: a merge there would rewrite the script under a running
# reader.
#
# The build runs in the foreground, so the first one holds the redraw for
# as long as it takes (box-stream is a script, so seconds). Its output
# goes to STREAM_BUILD_LOG, beside box-stream's own reader.log, and a
# build that fails shows one dim line in the box column naming that log,
# rather than leaving the box's lines blank with no reason.
STREAM_LINK="${XDG_CACHE_HOME:-$HOME/.cache}/claude-buildbox-watch/box-stream"
STREAM_BUILD_LOG="${XDG_CACHE_HOME:-$HOME/.cache}/claude-buildbox-watch/stream/build.log"
STREAM_UNAVAILABLE=""
resolve_stream() {
    [ -x "$STREAM_LINK/bin/box-stream" ] && { STREAM_UNAVAILABLE=""; return 0; }
    mkdir -p "$(dirname "$STREAM_LINK")" "$(dirname "$STREAM_BUILD_LOG")"
    echo "$(date -u +%FT%TZ) nix build --out-link $STREAM_LINK $BURL_REPO#burl-box-stream" >>"$STREAM_BUILD_LOG"
    nix build --out-link "$STREAM_LINK" "$BURL_REPO#burl-box-stream" >>"$STREAM_BUILD_LOG" 2>&1
    if [ -x "$STREAM_LINK/bin/box-stream" ]; then STREAM_UNAVAILABLE=""; return 0; fi
    STREAM_UNAVAILABLE=1
    return 1
}

bold() { printf '\033[1m%s\033[0m' "$1"; }
dim()  { printf '\033[90m%s\033[0m' "$1"; }
red()  { printf '\033[31m%s\033[0m' "$1"; }
grn()  { printf '\033[32m%s\033[0m' "$1"; }
yel()  { printf '\033[33m%s\033[0m' "$1"; }

age() {   # seconds -> 4m / 2h05m / 3d4h
    local s=$1
    [ "$s" -lt 0 ] && s=0
    if   [ "$s" -lt 3600 ];  then printf '%dm' $(( s / 60 ))
    elif [ "$s" -lt 86400 ]; then printf '%dh%02dm' $(( s / 3600 )) $(( (s % 3600) / 60 ))
    else                          printf '%dd%dh' $(( s / 86400 )) $(( (s % 86400) / 3600 ))
    fi
}

# --- Claude usage -----------------------------------------------------
USAGE_TXT=""; USAGE_AT=0
poll_usage() {
    local t pw
    # The column width is read again at every poll: a pane (re)started
    # before zellij gives it a size reads 80, and bars sized for that were
    # cut short once the pane was wide enough for two columns.
    pw="$(tput cols 2>/dev/null || echo 80)"
    if [ "$pw" -ge 90 ]; then COL_W=$(( pw / 2 - 1 )); else COL_W=$pw; fi
    # Bars sized to one column, not the whole pane.
    t="$(COLUMNS="${COL_W:-80}" "$USAGE_WATCH" --once 2>/dev/null)"
    # --once prints its own two-line header; keep only the bars.
    [ -n "$t" ] && USAGE_TXT="$(printf '%s\n' "$t" | tail -n +3)"
    USAGE_AT=$(date +%s)
}

# --- the build box ----------------------------------------------------
BOX_LINE=""; BOX_AT=0; BOX_DISK_AT=0; BOX_STATE=""
poll_box() {
    BOX_AT=$(date +%s)
    [ -x "${AWS_BIN:-}" ] || resolve_aws
    if [ ! -x "${AWS_BIN:-}" ]; then BOX_LINE="$(red 'no aws cli')"; return; fi
    local row state type ip launch up price err
    # An aws failure must not read as "no box": only an empty answer to a
    # call that succeeded means none exists.
    if ! row="$("$AWS_BIN" ec2 describe-instances --profile "$BOX_PROFILE" --region "$BOX_REGION" \
        --filters Name=tag:Name,Values=burl-buildbox \
                  Name=instance-state-name,Values=pending,running,stopping,stopped \
        --query 'Reservations[].Instances[0].[State.Name,InstanceType,PublicIpAddress,LaunchTime]' \
        --output text 2>"${AWS_LINK}.err")"; then
        err="$(tail -1 "${AWS_LINK}.err" 2>/dev/null | cut -c1-60)"
        BOX_STATE=unknown; BOX_LINE="$(red 'aws error') $(dim "${err:-?}")"; return
    fi
    # The box worth showing, when AWS holds more than one burl-buildbox:
    # running first, then pending, stopping and stopped. Taking the first
    # row AWS lists showed a stopped orphan beside the running box on
    # 2026-11-17, and box-stream was never started for the running one
    # (plan 281 ORPHANBOX; plan 1352 S4d). box.sh names the orphan itself.
    row="$(printf '%s\n' "$row" | awk -F'\t' 'BEGIN { r["running"] = 1; r["pending"] = 2; r["stopping"] = 3; r["stopped"] = 4 }
        NF { print (($1 in r) ? r[$1] : 9) "\t" $0 }' | sort -s -t "$(printf '\t')" -k1,1n | head -1 | cut -f2-)"
    if [ -z "$row" ]; then BOX_STATE=none; BOX_LINE="$(dim 'not created')"; return; fi
    read -r state type ip launch <<<"$row"
    BOX_STATE=$state
    up=""
    if [ "$state" = running ] && [ -n "${launch:-}" ]; then
        up=" up $(age $(( $(date +%s) - $(date -d "$launch" +%s 2>/dev/null || date +%s) )))"
    fi
    price="$("$AWS_BIN" ec2 describe-spot-price-history --profile "$BOX_PROFILE" --region "$BOX_REGION" \
        --instance-types "$type" --product-descriptions Linux/UNIX \
        --start-time "$(date -u +%Y-%m-%dT%H:%M:%S)" \
        --query 'SpotPriceHistory[].SpotPrice' --output text 2>/dev/null | tr '\t' '\n' | sort -n | head -1)"
    case "$state" in
        running) BOX_LINE="$(grn running) $type ${ip:-?}$up${price:+ $(dim "~\$${price:0:5}/h")}" ;;
        stopped) BOX_LINE="$(dim stopped) $type $(dim '(disk only)')" ;;
        *)       BOX_LINE="$(yel "$state") $type" ;;
    esac
}

# --- other burl boxes (plan 281: the v1.75.0 mutation box) ------------
# Every instance AWS holds tagged `burl-*` other than the build box, while
# it is pending, running or stopping: one line each under the build box's
# section. Its own call, so the build box's line, its state and its
# box-stream are exactly as before. box.sh's name_orphans asks only for
# `burl-buildbox`, so it never sees these. Read over AWS only: an ssh
# session counts as busy to that box's idle auto-down and would keep it
# up. An aws failure says so, as poll_box's does, and never reads as none.
OTHER_LINES=""
poll_other_boxes() {
    [ -x "${AWS_BIN:-}" ] || return
    local rows name state type launch up price lines=()
    if ! rows="$("$AWS_BIN" ec2 describe-instances --profile "$BOX_PROFILE" --region "$BOX_REGION" \
        --filters 'Name=tag:Name,Values=burl-*' Name=instance-state-name,Values=pending,running,stopping \
        --query 'Reservations[].Instances[].[Tags[?Key==`Name`]|[0].Value,State.Name,InstanceType,LaunchTime]' \
        --output text 2>/dev/null)"; then
        OTHER_LINES="$(red 'other boxes: aws error')"; return
    fi
    while IFS=$'\t' read -r name state type launch; do
        [ -n "$name" ] || continue
        [ "$name" != burl-buildbox ] || continue # rule:otherskipbuildbox
        up=""
        if [ "$state" = running ] && [ -n "${launch:-}" ]; then
            up=" up $(age $(( $(date +%s) - $(date -d "$launch" +%s 2>/dev/null || date +%s) )))"
        fi
        price="$("$AWS_BIN" ec2 describe-spot-price-history --profile "$BOX_PROFILE" --region "$BOX_REGION" \
            --instance-types "$type" --product-descriptions Linux/UNIX \
            --start-time "$(date -u +%Y-%m-%dT%H:%M:%S)" \
            --query 'SpotPriceHistory[].SpotPrice' --output text 2>/dev/null | tr '\t' '\n' | sort -n | head -1)"
        case "$state" in
            running) lines+=("$(bold "$name") $(grn running) $type$up${price:+ $(dim "~\$${price:0:5}/h")}") ;;
            *)       lines+=("$(bold "$name") $(yel "$state") $type") ;;
        esac
    done <<<"$rows"
    OTHER_LINES="$(printf '%s\n' "${lines[@]+"${lines[@]}"}")"
}

# The reader of the box's kwike stream: one box-stream while the box is
# running, killed by its pid when it is not. Called after every poll_box.
STREAM_PID=""
stream_ctl() {
    if [ "$BOX_STATE" = running ]; then
        [ -n "$STREAM_PID" ] && [ -e "/proc/$STREAM_PID" ] && return 0
        resolve_stream || return 0
        "$STREAM_LINK/bin/box-stream" >/dev/null 2>&1 &
        STREAM_PID=$!
    elif [ -n "$STREAM_PID" ]; then
        kill "$STREAM_PID" 2>/dev/null
        wait "$STREAM_PID" 2>/dev/null
        STREAM_PID=""
    fi
}

# The box's own load, memory, store disk and running build jobs, every
# 30 s, from the newest buildbox.stat box-stream holds (`box-stream show`
# prints them as this pane printed them over ssh). No ssh. A stat older
# than 90 s says so: the box posts one every 30 s.
BOX_STAT=""; BOX_JOBS=""
poll_box_stat() {
    BOX_DISK_AT=$(date +%s); BOX_STAT=""; BOX_JOBS=""
    [ "$BOX_STATE" = running ] || return 0
    if [ -n "$STREAM_UNAVAILABLE" ]; then
        BOX_STAT="$(dim "box-stream unavailable, see $STREAM_BUILD_LOG")"
        return 0
    fi
    [ -x "$STREAM_LINK/bin/box-stream" ] || return 0
    local raw age
    # No stat yet (a box that has not posted one, or before it ran kwike),
    # or one that cannot be read: one dim line, not blanks.
    if ! raw="$("$STREAM_LINK/bin/box-stream" show 2>/dev/null)"; then
        BOX_STAT="$(dim 'box: no stat yet')"
        return 0
    fi
    age="$(printf '%s\n' "$raw" | sed -n 's/^age //p')"
    BOX_STAT="$(printf '%s\n' "$raw" | grep -E '^(load|mem|disk|gpu) ')"
    if [ -n "$age" ] && [ "$age" -gt 90 ]; then
        BOX_STAT="$(printf '%s\n' "$BOX_STAT" | sed "1s/\$/ $(dim "(stale ${age}s)")/")"
    fi
    BOX_JOBS="$(printf '%s\n' "$raw" | sed -n 's/^job //p')"
}

# --- the desktop builder ------------------------------------------------
# Paul's desktop, a second nix builder used only while nobody is logged in
# at it (burl plan 281, DESKBOX). Its kwike posts a buildbox.stat every
# 30 s with one more field, "login": free or busy. A second box-stream
# reads it, with its own directory, the desktop's address, and the
# certificate trusted as deskbox.pem (BOX_TRUST_NAME). No ssh: watching
# must not touch the desktop. So "asleep" is read as no fresh stat. A
# desktop that is off, or whose kwike has stopped, looks the same, and the
# line says so.
#
# It needs a box-stream that knows BOX_TRUST_NAME and the login line
# (burl's lane-deskbox, once merged). An older out-link is rebuilt by
# poll_desk once master has the newer one. DESK_STREAM_BIN overrides the
# binary, as the --once tests do.
DESK_STREAM_DIR="${DESK_STREAM_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/claude-buildbox-watch/deskbox-stream}"
DESK_ADDR_FILE="${DESK_ADDR_FILE:-${XDG_CACHE_HOME:-$HOME/.cache}/claude-buildbox-watch/deskbox.addr}"
DESK_ADDR="${DESK_ADDR:-192.168.1.44}"
DESK_TRUST="${BOX_KWIKE_TLS:-$HOME/.kwike/tls}/trusted/deskbox.pem"
DESK_STATE=""; DESK_LINE=""; DESK_STAT=""; DESK_JOBS=""; DESK_NEXT=""; DESK_PID=""; DESK_REBUILT=""
# Until lane-deskbox merges, the desktop's reader comes from its own
# out-link, built from that branch (DESK_LINK). Once master's box-stream
# knows BOX_TRUST_NAME, the shared one is used and DESK_LINK can be deleted.
DESK_LINK="${XDG_CACHE_HOME:-$HOME/.cache}/claude-buildbox-watch/deskbox-box-stream"
desk_bin() {
    if [ -n "${DESK_STREAM_BIN:-}" ]; then printf '%s' "$DESK_STREAM_BIN"
    elif ! grep -q BOX_TRUST_NAME "$STREAM_LINK/bin/box-stream" 2>/dev/null && [ -x "$DESK_LINK/bin/box-stream" ]; then printf '%s' "$DESK_LINK/bin/box-stream"
    else printf '%s' "$STREAM_LINK/bin/box-stream"
    fi
}
desk_ready() { # the reader can run: a new enough box-stream and a trusted certificate
    local b; b="$(desk_bin)"
    [ -x "$b" ] && grep -q BOX_TRUST_NAME "$b" 2>/dev/null && [ -s "$DESK_TRUST" ]
}
desk_ctl() {
    desk_ready || return 0
    [ -n "$DESK_PID" ] && [ -e "/proc/$DESK_PID" ] && return 0
    mkdir -p "$(dirname "$DESK_ADDR_FILE")"
    [ -s "$DESK_ADDR_FILE" ] || echo "$DESK_ADDR" >"$DESK_ADDR_FILE"
    BOX_STREAM_DIR="$DESK_STREAM_DIR" BOX_ADDR_FILE="$DESK_ADDR_FILE" BOX_TRUST_NAME=deskbox \
        "$(desk_bin)" >/dev/null 2>&1 &
    DESK_PID=$!
}
poll_desk() {
    DESK_STAT=""; DESK_JOBS=""
    local b raw age login
    b="$(desk_bin)"
    # An out-link older than the desktop is rebuilt here, once, as soon as
    # burl's master has the newer box-stream: nobody should have to delete
    # it by hand. The box's running reader keeps the store path it started
    # from, so the rebuild does not disturb it.
    if [ -z "${DESK_STREAM_BIN:-}" ] && [ -z "$DESK_REBUILT" ] && [ -x "$b" ] \
        && ! grep -q BOX_TRUST_NAME "$b" 2>/dev/null \
        && grep -q BOX_TRUST_NAME "$BURL_REPO/nix/buildbox/box-stream.sh" 2>/dev/null; then
        DESK_REBUILT=1
        echo "$(date -u +%FT%TZ) rebuilding for the desktop: nix build --out-link $STREAM_LINK $BURL_REPO#burl-box-stream" >>"$STREAM_BUILD_LOG"
        nix build --out-link "$STREAM_LINK" "$BURL_REPO#burl-box-stream" >>"$STREAM_BUILD_LOG" 2>&1
    fi
    # One plain reason when the desktop cannot be shown, the setup first:
    # until note 1347's steps are done there is nothing to read, whatever
    # the reader's version.
    if [ ! -s "$DESK_TRUST" ]; then
        DESK_STATE=none; DESK_LINE="$(dim "not set up yet")"
    elif [ -x "$b" ] && ! grep -q BOX_TRUST_NAME "$b" 2>/dev/null; then
        DESK_STATE=none; DESK_LINE="$(dim "not set up yet (waiting on a burl merge)")"
    elif ! raw="$(BOX_STREAM_DIR="$DESK_STREAM_DIR" "$b" show 2>/dev/null)"; then
        DESK_STATE=asleep; DESK_LINE="$(dim "no stat: asleep or off")"
    else
        age="$(printf '%s\n' "$raw" | sed -n 's/^age //p')"
        login="$(printf '%s\n' "$raw" | sed -n 's/^login //p')"
        if [ -z "$age" ] || [ "$age" -gt 90 ]; then
            DESK_STATE=asleep; DESK_LINE="$(dim "asleep (last stat $(age "${age:-0}") ago)")"
        elif [ "$login" = free ]; then
            DESK_STATE=free; DESK_LINE="$(grn free) $(dim 'nobody logged in, taking work')"
        elif [ "$login" = busy ]; then
            DESK_STATE=busy; DESK_LINE="$(yel 'logged in') $(dim 'taking no work')"
        else
            DESK_STATE=unknown; DESK_LINE="$(yel awake) $(dim "no login field")"
        fi
        if [ "$DESK_STATE" != asleep ]; then
            DESK_STAT="$(printf '%s\n' "$raw" | grep -E '^(load|mem|disk|gpu) ')"
            DESK_JOBS="$(printf '%s\n' "$raw" | sed -n 's/^job //p')"
        fi
    fi
    # Which builder the next check would use, as the wrapper decides it
    # (burl-buildslot.sh asks the desktop over ssh at each dispatch; this
    # is the same rule read off the stream, so up to 30 s old).
    case $DESK_STATE in
        free)   DESK_NEXT="$(grn desktop)" ;;
        busy)   DESK_NEXT="build box $(dim '(Paul is logged in at the desktop)')" ;;
        asleep) DESK_NEXT="desktop after a wake $(dim '(build box if it does not answer in 2 min)')" ;;
        *)      DESK_NEXT="build box" ;;
    esac
}

# --- every other builder, from builders.toml ----------------------------
# The right column draws one section per remote builder in builders.toml
# (plan 1352 S4d-2), in the file's order (Paul, REVIEW note 1452: "today's
# pane stays as it is, build box then desktop"). The builder whose
# `wake = "aws"` is the build box, and the one gated on a login
# (`gate = "login"`) is the desktop; both keep their sections above.
# Each other one is drawn in the desktop's form (Paul, 1452: "its own
# section in the desktop's form"), read from its own kwike stats stream
# the same way, so watching it never opens ssh to it: a box-stream with
# its own directory, BOX_TRUST_NAME set to the builder's `host`, as the
# build box's certificate is buildbox.pem and the desktop's deskbox.pem,
# and the address `ssh -G <host>` gives, which reads ssh's config and
# nothing on the network.
#
# The file is read by the awk below, not by burl-route's TOML decoder,
# which is not installed where the pane runs. It reads `[[builder]]`
# tables (inner spaces and a trailing comment allowed) and the string
# keys in them: bare, "quoted" or 'quoted' keys, "basic" or 'literal'
# values, which is every key this pane needs. A table it cannot read
# (no kind, or a remote one with no name, as from a multi-line string or
# an inline table) is a row of its own, role `unread`, and is drawn as
# one line saying so: a builder the router uses must never vanish from
# the pane in silence (burl-support's F1 on S4d-2). No file, or no remote
# builder in it, draws today's two sections.
#
# Only the first `wake = "aws"` builder is the build box, and only the
# first `gate = "login"` one the desktop: their sections draw the one
# box's and the one desktop's state (BOX_*, DESK_*). burl-route's config
# lets either repeat, and a second is drawn as `plain`, from its own
# stream, never under another builder's state (F2).
BUILDERS_TOML="${BURL_BUILDERS:-${XDG_CONFIG_HOME:-$HOME/.config}/burl/builders.toml}"
# A missing host is printed as "-": tab is whitespace to `IFS=$'\t' read`,
# so an empty middle field would collapse, and the role would be read as
# the host.
builders_remote() { # -> "name<TAB>host<TAB>role" per remote builder, in file order
    local rows=""
    [ -r "$BUILDERS_TOML" ] && rows="$(tr -d '\r' <"$BUILDERS_TOML" | awk -v q="'" '
        BEGIN { kv = "^[[:space:]]*(\"[a-z_]+\"|" q "[a-z_]+" q "|[a-z_]+)[[:space:]]*=[[:space:]]*(\"([^\"\\\\]|\\\\.)*\"|" q "[^" q "]*" q ")" }
        function flush(   role) {
            if (inb && kind == "remote" && name != "") {
                role = "plain"
                if (wake == "aws" && !had_aws) { role = "aws"; had_aws = 1 }
                else if (gate == "login" && !had_login) { role = "login"; had_login = 1 }
                print name "\t" (host == "" ? "-" : host) "\t" role
            } else if (inb && kind != "local") print "builder " tables "\t-\tunread"
            name = host = kind = gate = wake = "" }
        /^[[:space:]]*\[\[[[:space:]]*builder[[:space:]]*\]\][[:space:]]*(#.*)?$/ { flush(); inb = 1; tables++; next }
        /^[[:space:]]*\[/ { flush(); inb = 0; next }
        inb && match($0, kv) {
            line = substr($0, RSTART, RLENGTH); key = line; sub(/[[:space:]]*=.*/, "", key)
            gsub(/[[:space:]"]/, "", key); gsub(q, "", key)
            val = line; sub(/^[^=]*=[[:space:]]*/, "", val)
            # A basic string unescapes \" and \\; a tab in any value becomes a
            # space, since the rows printed below are tab-separated.
            if (substr(val, 1, 1) == "\"") { val = substr(val, 2, length(val) - 2); gsub(/\\"/, "\"", val); gsub(/\\\\/, "\\", val) }
            else val = substr(val, 2, length(val) - 2)
            gsub(/\t/, " ", val)
            if (key == "name") name = val; else if (key == "host") host = val; else if (key == "kind") kind = val
            else if (key == "gate") gate = val; else if (key == "wake") wake = val
        }
        END { flush() }')"
    if [ -z "$rows" ]; then printf 'aws\tbuildbox\taws\ndesktop\tdeskbox\tlogin\n'; else printf '%s\n' "$rows"; fi
}
declare -A XB_LINE=() XB_STAT=() XB_JOBS=() XB_UP=() XB_PID=()
xb_dir() { printf '%s' "${XDG_CACHE_HOME:-$HOME/.cache}/claude-buildbox-watch/builder-$1"; }
xb_trust() { printf '%s' "${BOX_KWIKE_TLS:-$HOME/.kwike/tls}/trusted/$1.pem"; }
xb_ctl() { # start a reader for each plain builder that has none
    local name host role dir
    while IFS=$'\t' read -r name host role; do
        [ "$role" = plain ] && [ "$host" != - ] || continue
        desk_ready_for "$host" || continue
        [ -n "${XB_PID[$name]:-}" ] && [ -e "/proc/${XB_PID[$name]}" ] && continue
        dir="$(xb_dir "$name")"; mkdir -p "$dir"
        [ -s "$dir.addr" ] || ssh -G "$host" 2>/dev/null | awk '$1 == "hostname" { print $2 }' >"$dir.addr"
        BOX_STREAM_DIR="$dir" BOX_ADDR_FILE="$dir.addr" BOX_TRUST_NAME="$host" \
            "$(desk_bin)" >/dev/null 2>&1 &
        XB_PID[$name]=$!
    done < <(builders_remote)
}
desk_ready_for() { # a reader can run for the builder whose certificate is <host>.pem
    local b; b="$(desk_bin)"
    [ -x "$b" ] && grep -q BOX_TRUST_NAME "$b" 2>/dev/null && [ -s "$(xb_trust "$1")" ]
}
poll_xb() { # every plain builder: XB_LINE, XB_STAT, XB_JOBS, XB_UP by name
    local name host role raw age
    while IFS=$'\t' read -r name host role; do
        [ "$role" = plain ] || continue
        XB_STAT[$name]=""; XB_JOBS[$name]=""; XB_UP[$name]=""
        if [ "$host" = - ]; then
            XB_LINE[$name]="$(dim "not set up yet (no host in builders.toml)")"
        elif [ ! -s "$(xb_trust "$host")" ]; then
            XB_LINE[$name]="$(dim "not set up yet (no $host.pem trusted)")"
        elif ! raw="$(BOX_STREAM_DIR="$(xb_dir "$name")" "$(desk_bin)" show 2>/dev/null)"; then
            XB_LINE[$name]="$(dim "no stat: down or off")"
        else
            age="$(printf '%s\n' "$raw" | sed -n 's/^age //p')"
            if [ -z "$age" ] || [ "$age" -gt 90 ]; then
                XB_LINE[$name]="$(dim "down or off (last stat $(age "${age:-0}") ago)")"
            else
                XB_UP[$name]=1
                XB_LINE[$name]="$(grn up) $(dim 'taking work')"
                XB_STAT[$name]="$(printf '%s\n' "$raw" | grep -E '^(load|mem|disk|gpu) ')"
                XB_JOBS[$name]="$(printf '%s\n' "$raw" | sed -n 's/^job //p')"
            fi
        fi
    done < <(builders_remote)
}

# Turn `ps` lines of nixbld builders into one job name per builder: the
# first store path its commands name, other than stdenv's own scripts,
# read as `<name>` from /nix/store/<hash>-<name>. A build user with only
# stdenv lines shows as "building".
jobs_from_ps() {
    awk '{
        u = $1; $1 = ""
        if (!(u in seen)) { seen[u] = 1; order[++n] = u; job[u] = "" }
        if (job[u] != "") next
        line = $0
        while (match(line, /\/nix\/store\/[a-z0-9]{32}-[^ \/]+/)) {
            p = substr(line, RSTART + 44, RLENGTH - 44)
            line = substr(line, RSTART + RLENGTH)
            if (p ~ /^(source-stdenv\.sh|default-builder\.sh|bash-|coreutils-|stdenv-)/) continue
            job[u] = p; break
        }
    }
    END { for (i = 1; i <= n; i++) print (job[order[i]] == "" ? "building" : job[order[i]]) }' | sort | uniq -c | awk '{ print ($1 > 1 ? $2 " x" $1 : $2) }'
}

# --- this box ---------------------------------------------------------
local_line() {
    local load mem disk
    load="$(cut -d' ' -f1-3 /proc/loadavg)"
    mem="$(free -g | awk '/^Mem:/{print $7"G avail of "$2"G"}')"
    disk="$(df -h --output=avail,pcent / | tail -1 | awk '{print $1" free ("$2" used)"}')"
    printf '%s %s   %s %s   %s %s\n' "$(dim load)" "$load" "$(dim mem)" "$mem" "$(dim disk)" "$disk"
}

# --- the check queue --------------------------------------------------
queue_lines() {
    local line hp hold_cwd="" p cwd n=0 seen=" "
    line="$(head -1 "$SLOTS/check" 2>/dev/null)"; hp="${line#check }"; hp="${hp%% *}"
    if [ -n "$hp" ] && [ -e "/proc/$hp" ]; then
        hold_cwd="$(readlink "/proc/$hp/cwd" 2>/dev/null)"
        printf '%s %s %s\n' "$(dim check)" "$(grn running)" "${hold_cwd##*/} $(dim "$(age $(( $(date +%s) - $(stat -c %Y "$SLOTS/check") )))")"
    else
        printf '%s %s\n' "$(dim check)" "$(dim 'slot free')"
    fi
    # check2.. exist only under BURL_CHECK_SLOTS>1; shown only while held,
    # so a holder there is not listed as queued.
    local ck
    for ck in "$SLOTS"/check[0-9]*; do
        [ -e "$ck" ] || continue
        line="$(head -1 "$ck" 2>/dev/null)"; hp="${line#check }"; hp="${hp%% *}"
        [ -n "$hp" ] && [ -e "/proc/$hp" ] || continue
        cwd="$(readlink "/proc/$hp/cwd" 2>/dev/null)"
        seen="$seen$cwd "
        printf '%s %s %s\n' "$(dim "${ck##*/}")" "$(grn running)" "${cwd##*/} $(dim "$(age $(( $(date +%s) - $(stat -c %Y "$ck") )))")"
    done
    # The box check locks, boxcheck1..BURL_BOX_CHECK_SLOTS (default 4):
    # whole checks whose every derivation builds on the box. A holder's
    # cwd joins `seen`, so its own wrapper is not listed as queued.
    local bn bx kind
    for bn in $(seq 1 "${BURL_BOX_CHECK_SLOTS:-4}"); do
        bx="$SLOTS/boxcheck$bn"
        line="$(head -1 "$bx" 2>/dev/null)"; hp="${line#check }"; hp="${hp%% *}"
        if [ -n "$hp" ] && [ -e "/proc/$hp" ]; then
            cwd="$(readlink "/proc/$hp/cwd" 2>/dev/null)"
            seen="$seen$cwd "
            printf '%s %s %s\n' "$(dim "boxcheck$bn")" "$(grn running)" "${cwd##*/} $(dim "$(age $(( $(date +%s) - $(stat -c %Y "$bx") )))")"
        else
            printf '%s %s\n' "$(dim "boxcheck$bn")" "$(dim 'slot free')"
        fi
    done
    # One waiter per worktree: a wrapper and its re-exec share a cwd.
    for p in $(pgrep -f '[b]url-buildslot.sh'); do
        kind="$(tr '\0' '\n' </proc/"$p"/environ 2>/dev/null | sed -n 's/^BURL_BUILD_KIND=//p')"
        case "$kind" in check | boxcheck) ;; *) continue ;; esac
        cwd="$(readlink "/proc/$p/cwd" 2>/dev/null)" || continue
        [ "$cwd" = "$hold_cwd" ] && continue
        case "$seen" in *" $cwd "*) continue ;; esac
        seen="$seen$cwd "; n=$(( n + 1 ))
        printf '%s %s\n' "$(dim "  queued $n")" "${cwd##*/}$([ "$kind" = boxcheck ] && dim ' (box)')"
    done
}

# --- lanes ------------------------------------------------------------
lane_line() {
    local names n
    # Only real sessions: their comm is the unwrapped claude binary, so a
    # shell or grep whose command line mentions `claude -n` is not counted.
    # SC2009: ps selects by comm, and grep only cuts the name out of args;
    # pgrep -f would match on the command line, the thing this avoids.
    # shellcheck disable=SC2009
    names="$(ps -C .claude-unwrapp -o args= | grep -o -E '^claude -n [^ ]+' | sed -E 's/claude -n //' | sort -u)"
    n="$(printf '%s\n' "$names" | grep -c .)"
    printf '%s\n' "$(dim "sessions $n")"
    printf '%s\n' "$names" | sed -E 's/^lane-puml-//;s/^lane-//;s/^burl-//' | tr '\n' ' ' \
        | fold -s -w "$(( ${COL_W:-80} - 2 ))" | sed 's/^/  /'
    echo
}

# --- build jobs here ----------------------------------------------------
local_jobs() { ps -eo user:14,args --no-headers | awk '$1 ~ /^nixbld/' | cut -c1-400 | jobs_from_ps; }

job_lines() {   # job_lines <jobs, one per line>
    if [ -z "$1" ]; then printf '%s\n' "$(dim '  idle')"; return; fi
    printf '%s\n' "$1" | head -8 | sed 's/^/  /'
    [ "$(printf '%s\n' "$1" | wc -l)" -gt 8 ] && printf '%s\n' "$(dim '  …')"
}

left_col() {
    printf '%s %s\n' "$(bold 'claude usage')" "$(dim "$(date -d "@$USAGE_AT" +%H:%M)")"
    printf '%s\n\n' "${USAGE_TXT:-$(dim 'no reading yet')}"
    printf '%s\n' "$(bold 'this box')"
    printf '%s %s\n' "$(dim load)" "$(cut -d' ' -f1-3 /proc/loadavg)"
    printf '%s %s\n' "$(dim mem)" "$(free -g | awk '/^Mem:/{print $7"G avail of "$2"G"}')"
    printf '%s %s\n' "$(dim disk)" "$(df -h --output=avail,pcent / | tail -1 | awk '{print $1" free ("$2" used)"}')"
    queue_lines
    lane_line
    printf '%s\n' "$(dim jobs)"
    job_lines "$(local_jobs)"
}

stat_lines() { # load/mem/disk/gpu lines, their names dimmed
    [ -n "$1" ] && printf '%s\n' "$1" | sed -E "s/^(load|mem|disk|gpu) /$(printf '\033[90m')\1$(printf '\033[0m') /"
}

# One section per remote builder, in builders.toml's order, a blank line
# between sections (see builders_remote). With today's file, or none, the
# bytes are the two sections this pane always drew: the spec compares them
# against goldens captured from the script before S4d-2.
right_col() {
    local name host role first=1
    while IFS=$'\t' read -r name host role; do
        [ -n "$first" ] || echo
        first=""
        case $role in
            aws)
                printf '%s %s\n' "$(bold 'build box')" "$(dim "$(date -d "@$BOX_AT" +%H:%M:%S)")"
                printf '%s\n' "${BOX_LINE:-$(dim 'not read yet')}"
                stat_lines "$BOX_STAT"
                printf '%s\n' "$(dim jobs)"
                job_lines "$BOX_JOBS"
                # Other burl boxes, one line each, only when there are any:
                # with none, this section is byte for byte what it was.
                [ -z "$OTHER_LINES" ] || { echo; printf '%s\n' "$OTHER_LINES"; } ;;
            login)
                printf '%s\n' "$(bold "$name")"
                printf '%s\n' "${DESK_LINE:-$(dim 'not read yet')}"
                stat_lines "$DESK_STAT"
                if [ "$DESK_STATE" = free ] || [ "$DESK_STATE" = busy ] || [ "$DESK_STATE" = unknown ]; then
                    printf '%s\n' "$(dim jobs)"
                    job_lines "$DESK_JOBS"
                fi ;;
            unread)
                printf '%s\n' "$(bold "$name")"
                printf '%s\n' "$(yel 'not read') $(dim 'write its name, kind and host as plain strings in builders.toml')" ;;
            *)
                printf '%s\n' "$(bold "$name")"
                printf '%s\n' "${XB_LINE[$name]:-$(dim 'not read yet')}"
                stat_lines "${XB_STAT[$name]:-}"
                if [ -n "${XB_UP[$name]:-}" ]; then
                    printf '%s\n' "$(dim jobs)"
                    job_lines "${XB_JOBS[$name]:-}"
                fi ;;
        esac
    done < <(builders_remote)
    printf '%s %s\n' "$(dim 'next check')" "${DESK_NEXT:-build box}"
}

# Side by side when the pane is wide enough, else stacked. Every line is
# clipped to its column, colour codes kept, so a long line can never wrap:
# a wrapped line pushes every row under it out of line with the other
# column (a 168-character desktop line did, 2026-11-16).
frame() {
    local w half
    w="$(tput cols 2>/dev/null || echo 80)"
    local clip='
        function clip(s, n,   out, v) {
            out = ""; v = 0
            while (s != "") {
                if (match(s, /^\033\[[0-9;]*m/)) { out = out substr(s, 1, RLENGTH); s = substr(s, RLENGTH + 1); continue }
                if (v >= n) { return out "\033[0m" }
                out = out substr(s, 1, 1); s = substr(s, 2); v++
            }
            return out
        }
        function vis(s) { gsub(/\033\[[0-9;]*m/, "", s); return length(s) }'
    if [ "$w" -lt 90 ]; then
        { left_col; echo; right_col; } | awk -v w="$w" "$clip"' { print clip($0, w - 1) }'
        return
    fi
    half=$(( w / 2 ))
    local l r
    l="$(left_col)"; r="$(right_col)"
    awk -v half="$half" -v w="$w" -v R="$r" "$clip"'
        BEGIN { nr = split(R, rr, "\n"); rw = w - half - 1 }
        { left = clip($0, half - 1); pad = half - vis(left); if (pad < 1) pad = 1
          printf "%s%*s%s\n", left, pad, "", (NR <= nr ? clip(rr[NR], rw) : "") }
        END { for (i = NR + 1; i <= nr; i++) printf "%*s%s\n", half, "", clip(rr[i], rw) }
    ' <<<"$l"
}

# Its functions alone, for nix/fleetwatch/buildbox-watch-spec.sh: nothing below
# runs, no aws call and no reader started.
[ -z "${FLEET_WATCH_FUNCTIONS_ONLY:-}" ] || return 0

# One column's width: half the pane when it's wide enough for two.
pane_w="$(tput cols 2>/dev/null || echo 80)"
if [ "$pane_w" -ge 90 ]; then COL_W=$(( pane_w / 2 - 1 )); else COL_W=$pane_w; fi

poll_usage; poll_box; poll_other_boxes
# --once shows what the stream already holds; it starts no reader.
if [ "$MODE" = once ]; then resolve_stream; poll_box_stat; poll_desk; poll_xb; frame; exit 0; fi
stream_ctl; poll_box_stat
desk_ctl; poll_desk
xb_ctl; poll_xb

trap '[ -z "$STREAM_PID" ] || kill "$STREAM_PID" 2>/dev/null; [ -z "$DESK_PID" ] || kill "$DESK_PID" 2>/dev/null; for p in "${XB_PID[@]}"; do kill "$p" 2>/dev/null; done; printf "\033[?25h\n"; exit 0' INT TERM
printf '\033[?25l'
while true; do
    now=$(date +%s)
    # A width change (a pane that starts before zellij sizes it reads 80)
    # redraws the bars at once rather than at the next 300 s poll.
    cur_w="$(tput cols 2>/dev/null || echo 80)"
    if [ $(( now - USAGE_AT )) -ge 300 ] || [ "$cur_w" != "${LAST_W:-}" ]; then LAST_W=$cur_w; poll_usage; fi
    [ $(( now - BOX_AT )) -ge 60 ] && { poll_box; poll_other_boxes; stream_ctl; }
    [ $(( now - BOX_DISK_AT )) -ge 30 ] && { poll_box_stat; desk_ctl; poll_desk; xb_ctl; poll_xb; }
    out="$(frame)"
    printf '\033[H\033[2J%s\n' "$out"
    sleep 2
done
