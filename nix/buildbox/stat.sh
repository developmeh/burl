# shellcheck shell=bash disable=SC2153
# (No shebang: the box's NixOS configuration wraps this with
# writeShellScript. SC2153: the upper-case names are inputs, below.)
#
# One buildbox.stat for `kwike watch` (plan 1272, slice 1). The box's
# kwike-buildbox-stat unit runs this every 30 s, and kwike stores what it
# prints as the event's payload, so the laptop can read the box's load,
# memory, disk and builds without opening ssh. It carries everything the
# fleet pane (~/repos/claude-buildbox-watch.sh) shows of the box, so the
# pane's lines can stay the same when it reads this instead (slice 2).
#
# Prints one JSON object on one line:
#   load1, load5, load15   /proc/loadavg
#   mem_available_kb       MemAvailable in /proc/meminfo
#   mem_total_kb           MemTotal
#   store_free_kb          free space under /nix/store (df -Pk)
#   store_free_h           the same as df -h prints it ("112G")
#   store_used_pct         df's use% of that filesystem, as a number
#   builds                 distinct nixbld users with a process: each
#                          running build has its own
#   jobs                   one name per such user, in user order: the
#                          first store path its processes name, other
#                          than stdenv's own scripts, as <name> from
#                          /nix/store/<hash>-<name>, or "building" (the
#                          pane's jobs_from_ps rule, unchanged)
#
# Any probe that fails fails the script, so kwike stores no event for that
# tick rather than one with a hole in it.
#
# Written without a dollar-brace or two single quotes in a row: main.tf
# puts this text into the box's NixOS configuration inside a Nix
# indented string, as it does idle.sh, and refuses the plan if either
# appears.
#
# Inputs, replaceable by the spec (stat-spec.sh): LOADAVG and MEMINFO
# (files), STORE (the directory df reads), PS (a command printing one
# `user args...` line per process, as `ps -eo user:14,args --no-headers`
# does), and KWIKE_SOCKET (the daemon's socket, which must exist). No
# `set -u`, as in idle.sh: an input left unset is the normal case on the
# box, and testing for one needs the dollar-brace form ruled out above.
set -eo pipefail

loadavg="$LOADAVG"
[ -n "$loadavg" ] || loadavg=/proc/loadavg
meminfo="$MEMINFO"
[ -n "$meminfo" ] || meminfo=/proc/meminfo
store="$STORE"
[ -n "$store" ] || store=/nix/store
ps_cmd="$PS"
[ -n "$ps_cmd" ] || ps_cmd="ps -eo user:14,args --no-headers"
socket="$KWIKE_SOCKET"
[ -n "$socket" ] || socket=.kwike/daemon.sock

# With no daemon socket, `kwike watch` would print this tick's event to
# its stdout and report nothing wrong. Failing here makes it log a poll
# error and store nothing instead.
[ -S "$socket" ] || { echo "buildbox-stat: no kwike daemon socket at $socket" >&2; exit 1; }

read -r load1 load5 load15 _ <"$loadavg"
mem="$(awk '$1 == "MemAvailable:" { print $2 }' "$meminfo")"
total="$(awk '$1 == "MemTotal:" { print $2 }' "$meminfo")"
free="$(df -Pk "$store" | awk 'NR == 2 { print $4 }')"
read -r free_h used_pct < <(df -h --output=avail,pcent "$store" | awk 'NR == 2 { sub(/%/, "", $2); print $1, $2 }')

# One line per nixbld user, its job's name: the pane's jobs_from_ps,
# without its counting, which the pane still does.
jobs="$($ps_cmd | awk '$1 ~ /^nixbld/ {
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
END { for (i = 1; i <= n; i++) print (job[order[i]] == "" ? "building" : job[order[i]]) }')"
builds=0
jobs_json=""
sep=""
while IFS= read -r j; do
  [ -n "$j" ] || continue
  # A store path name is letters, digits and + - . _ ? =, none of which
  # needs escaping in a JSON string. Anything else is not trusted to be.
  [[ $j =~ ^[A-Za-z0-9+._?=-]+$ ]] || j=building
  builds=$((builds + 1))
  jobs_json="$jobs_json$sep\"$j\""
  sep=","
done <<<"$jobs"
jobs_json="[$jobs_json]"

for v in "$load1" "$load5" "$load15" "$mem" "$total" "$free" "$used_pct"; do
  [[ $v =~ ^[0-9]+(\.[0-9]+)?$ ]] || { echo "buildbox-stat: not a number: '$v'" >&2; exit 1; }
done
[[ $free_h =~ ^[0-9.,]+[A-Za-z]?$ ]] || { echo "buildbox-stat: not a size: '$free_h'" >&2; exit 1; }

printf '{"load1":%s,"load5":%s,"load15":%s,"mem_available_kb":%s,"mem_total_kb":%s,"store_free_kb":%s,"store_free_h":"%s","store_used_pct":%s,"builds":%s,"jobs":%s}\n' \
  "$load1" "$load5" "$load15" "$mem" "$total" "$free" "$free_h" "$used_pct" "$builds" "$jobs_json"
