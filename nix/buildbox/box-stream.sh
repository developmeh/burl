# shellcheck shell=bash
# box-stream: holds the build box's kwike event stream open and keeps its
# newest buildbox.stat in a file, so the fleet pane can show the box
# without opening ssh (plan 1272, slice 2). Packaged as
# packages.burl-box-stream: writeShellApplication supplies the shebang,
# `set -o errexit -o nounset -o pipefail`, and curl, gawk, jq, flock,
# openssl, grep, sed and coreutils on PATH. The pane runs it from a
# GC-rooted out-link, never from a checkout, so a merge cannot rewrite it
# under a running reader (burl-coordinator).
#
#   box-stream                 hold the stream until killed
#   box-stream show            print the pane's lines for the box, from
#                              the newest stat (exit 1 when there is none)
#   box-stream --frames DIR    read SSE from stdin into DIR, then exit
#                              (the stream's output goes through this;
#                              box-stream-spec.sh drives it directly)
#
# The pane starts it while the box is running and kills it by pid when
# the box is not. It writes, in BOX_STREAM_DIR:
#   stat.json   the newest buildbox.stat event, whole, as kwike sent it
#               (its "timestamp" and its "payload", stat.sh's object)
#   cursor      the id of the last event read to its end
#   reader.log  a line per connect and per exit, newest last
#
# Two rules from kwik-e-mart-e6's measurements (plan 1272, Does not
# decide):
#   - The cursor is committed only on the blank line that ends a frame,
#     never on its `id:` line: committing early skips an event if the
#     stream drops in between. A reconnect sends it as Last-Event-ID, so
#     a restart or a laptop asleep across one resumes with exactly what
#     it missed.
#   - About 60 s with no bytes is a dead link. The box sends a keepalive
#     every 25 s, so curl's --speed-limit 1 --speed-time 60 ends a
#     connection that missed two, and the loop connects again. A sleeping
#     laptop's half-open connection would otherwise hang it for good.
#
# The address is read again before every connect: it changes whenever
# the box starts. So is the box's name, off the certificate trusted for
# it: the first DNS name in it that is not localhost, which on EC2 is the
# instance's internal hostname, never `buildbox` (box.sh says more). curl
# is told the address for that name with --resolve, and checks the
# certificate against it.
#
# Inputs, all with defaults: BOX_STREAM_DIR
# (~/.cache/claude-buildbox-watch/stream), BOX_KWIKE_TLS (~/.kwike/tls),
# BOX_ADDR_FILE (~/.ssh/buildbox.addr), BOX_KWIKE_PORT (18472),
# BOX_STREAM_RETRY (5 s between connects), BOX_STREAM_WAIT (30 s while
# the address or a certificate is missing), BOX_STREAM_DEAD_AFTER (60 s),
# BOX_TRUST_NAME (buildbox; the trusted certificate's file name, without
# .pem), and BOX_STREAM_TRACE (a file that gets each event's id as it is
# committed; the spec counts deliveries with it).

dir="${BOX_STREAM_DIR:-$HOME/.cache/claude-buildbox-watch/stream}"

# frames DIR: SSE on stdin, one frame at a time. A frame's lines are
# collected until its blank line, and only then is anything written:
# stat.json for a buildbox.stat, and the cursor for every event, each as
# a temp file moved into place, so a reader never sees half of one. Each
# committed id is printed on stdout.
#
# A stat is an event whose top-level type is buildbox.stat, asked of jq.
# A match on the text alone took {"type":"buildbox.job","payload":
# {"type":"buildbox.stat"}} for one and replaced the stat with it
# (burl-support-2).
frames() {
  local out="$1"
  mkdir -p "$out"
  awk -v dir="$out" '
    function put(name, text,   tmp) {
      tmp = dir "/." name ".tmp"
      printf "%s\n", text > tmp
      close(tmp)
      system("mv -f \"" tmp "\" \"" dir "/" name "\"")
    }
    function is_stat(text,   tmp, rc) {
      tmp = dir "/.frame.tmp"
      printf "%s\n", text > tmp
      close(tmp)
      rc = system("jq -e \".type == \\\"buildbox.stat\\\"\" \"" tmp "\" >/dev/null 2>&1")
      return rc == 0
    }
    { sub(/\r$/, "") }
    /^$/ {
      if (id != "") {
        if (is_stat(data)) put("stat.json", data)
        put("cursor", id)
        print id
        fflush()
      }
      id = ""; data = ""; next
    }
    /^:/ { next }
    /^id:/ { id = substr($0, 4); sub(/^ /, "", id); next }
    /^data:/ {
      line = substr($0, 6); sub(/^ /, "", line)
      data = (data == "" ? line : data "\n" line)
      next
    }
  '
}

# show: the pane's lines for the box, as it printed them over ssh before
# (~/repos/claude-buildbox-watch.sh, poll_box_stat):
#   age <seconds since the stat was taken>
#   load <load1> <load5> <load15>        as /proc/loadavg spells them
#   mem <n>G avail of <m>G               free -g's floor of kB/1048576
#   disk <size> free (<n>% used)         df -h's own strings
#   gpu <u>% <used>/<total> GiB          the desktop's GPU, from nvidia-smi
#                                        (stat.sh); none with no gpu fields
#   job <name>[ xN]                      one per job, the pane's counting
#   login free|busy                      the desktop's only (below)
show() {
  local stat="$dir/stat.json" now
  [ -s "$stat" ] || return 1
  now="$(date -u +%s)"
  # kwike writes the time as Go marshals it, RFC 3339 with nanoseconds,
  # in the daemon's zone: Z on the box (UTC), an offset anywhere else.
  jq -r --argjson now "$now" '
    # MiB as GiB to one place, the decimal always shown: 2150 is 2.1, 12288 is 12.0.
    def gib: (. * 10 / 1024 | round) as $t | "\($t / 10 | floor).\($t % 10)";
    (.timestamp | capture("^(?<d>[0-9-]+T[0-9:]+)(\\.[0-9]+)?(?<z>.*)$")) as $c
    | (($c.d + "Z") | fromdateiso8601)
      - (if $c.z == "Z" or $c.z == "" then 0
         else (($c.z[0:1] + "1") | tonumber) * (($c.z[1:3] | tonumber) * 3600 + ($c.z[4:6] | tonumber) * 60)
         end) as $t
    | .payload as $p
    | "age \($now - $t)",
      "load \($p.load1) \($p.load5) \($p.load15)",
      "mem \($p.mem_available_kb / 1048576 | floor)G avail of \($p.mem_total_kb / 1048576 | floor)G",
      "disk \($p.store_free_h) free (\($p.store_used_pct)% used)",
      # A machine with no GPU has no gpu fields (stat.sh), and no line.
      (if ($p.gpu_util_pct | type) == "number" and ($p.gpu_mem_used_mib | type) == "number"
          and ($p.gpu_mem_total_mib | type) == "number"
       then "gpu \($p.gpu_util_pct)% \($p.gpu_mem_used_mib | gib)/\($p.gpu_mem_total_mib | gib) GiB"
       else empty end)
  ' "$stat"
  jq -r '.payload.jobs[]' "$stat" | sort | uniq -c | awk '{ print "job " ($1 > 1 ? $2 " x" $1 : $2) }'
  # The desktop builder's stat (plan 281, DESKBOX; nix/deskbox/deskbox.sh
  # stat) also says whether someone is logged in at it. The AWS box's has
  # no such field and prints no line.
  jq -r 'if .payload.login == "free" or .payload.login == "busy" then "login " + .payload.login else empty end' "$stat"
}

case "${1:-}" in
  --frames)
    frames "$2" >/dev/null
    exit 0
    ;;
  show)
    show
    exit $?
    ;;
  "") ;;
  *)
    echo "usage: box-stream [show | --frames DIR]" >&2
    exit 2
    ;;
esac

tls="${BOX_KWIKE_TLS:-$HOME/.kwike/tls}"
addr_file="${BOX_ADDR_FILE:-$HOME/.ssh/buildbox.addr}"
port="${BOX_KWIKE_PORT:-18472}"
retry="${BOX_STREAM_RETRY:-5}"
wait_missing="${BOX_STREAM_WAIT:-30}"
dead_after="${BOX_STREAM_DEAD_AFTER:-60}"
trace="${BOX_STREAM_TRACE:-/dev/null}"
# The trusted certificate is $tls/trusted/<trust>.pem: buildbox for the AWS
# box, deskbox for the desktop builder (plan 281, DESKBOX), which runs a
# second reader with its own BOX_STREAM_DIR and BOX_ADDR_FILE.
trust="$tls/trusted/${BOX_TRUST_NAME:-buildbox}.pem"

mkdir -p "$dir"
# reader.log is kept to its last 512 KB whenever it passes 1 MB. A box
# that does not answer adds a connect line and curl's error every few
# seconds, about 3.5 MB a day (burl-support-2).
log_max=1048576
log() {
  local f="$dir/reader.log"
  echo "$(date -u +%FT%TZ) $*" >>"$f"
  if [ "$(stat -c %s "$f" 2>/dev/null || echo 0)" -gt "$log_max" ]; then
    tail -c $((log_max / 2)) "$f" >"$f.tmp" && mv -f "$f.tmp" "$f"
  fi
}

# A cursor kwike will take: a UUIDv7. kwike refuses anything else ("want
# a canonical UUID"), and the reader would retry it for good. One ahead of
# the box's ids is kept: kwike resumes after a cursor by id order, so its
# replay is empty, but live events still arrive (burl-support-2, which
# retracted the opposite reading).
usable_cursor() { # cursor
  [[ $1 =~ ^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$ ]]
}

# The cursor sent when there is no usable one: a UUIDv7 dated 90 s ago, so
# kwike replays only the last few stats. kwike keeps every event
# (events.jsonl is never pruned at 080e8d1: 2,880 stats a day of uptime),
# and a replay from the start took 73 s for 3,000 of them, with stat.json
# walking through old stats all the while (burl-support-2).
recent_cursor() {
  local h
  h="$(printf '%012x' $((($(date -u +%s) - 90) * 1000)))"
  echo "${h:0:8}-${h:8:4}-7000-8000-000000000000"
}

# One reader per directory: a second pane, or a second start, leaves.
exec 9>"$dir/reader.lock"
if ! flock -n 9; then
  echo "box-stream: another reader holds $dir/reader.lock" >&2
  exit 0
fi

# curl and the frame reader run as two children with known pids, joined
# by a fifo, so a TERM to this process (the pane kills it by pid) ends
# both, rather than leaving curl holding the connection. Sleeps run as
# children too, so a TERM is not held until one ends, and stop() kills
# the one running: a sleep left behind held the lock for the rest of
# its nap, and a reader started meanwhile left at once with nothing to
# retry it (burl-support-2). The sleep is the one child that does not
# keep the lock's fd 9. curl and the frame reader do keep it, so if this
# process is killed outright (SIGKILL), they still hold the lock while
# they run: a second reader started beside them wrote the same temp
# files and left stat.json half-written (burl-support-2).
fifo="$dir/.stream.fifo"
rm -f "$fifo"
mkfifo "$fifo"
curl_pid=""
frames_pid=""
nap_pid=""
nap() {
  sleep "$1" 9>&- &
  nap_pid=$!
  wait "$nap_pid" || true
  nap_pid=""
}
stop() {
  [ -z "$curl_pid" ] || kill "$curl_pid" 2>/dev/null || true
  [ -z "$frames_pid" ] || kill "$frames_pid" 2>/dev/null || true
  [ -z "$nap_pid" ] || kill "$nap_pid" 2>/dev/null || true
  rm -f "$fifo"
  log "stopped"
  exit 0
}
trap stop TERM INT HUP

log "started, pid $$"
while true; do
  if [ ! -s "$addr_file" ] || [ ! -s "$tls/cert.pem" ] || [ ! -s "$tls/key.pem" ] || [ ! -s "$trust" ]; then
    log "waiting: no address in $addr_file, or no kwike identity in $tls, or no trusted certificate $trust"
    nap "$wait_missing"
    continue
  fi
  addr="$(cat "$addr_file")"
  cursor="$(cat "$dir/cursor" 2>/dev/null || true)"
  if [ -n "$cursor" ] && ! usable_cursor "$cursor"; then
    log "dropping cursor '$cursor': not a UUIDv7"
    rm -f "$dir/cursor"
    cursor=""
  fi
  if [ -z "$cursor" ]; then
    cursor="$(recent_cursor)"
    log "no cursor; asking for the events after $cursor (90 s ago)"
  fi
  name="$({ openssl x509 -noout -ext subjectAltName -in "$trust" 2>/dev/null || true; } \
    | { grep -o 'DNS:[^,]*' || true; } | sed 's/^DNS://' | { grep -vx localhost || true; } | head -1)"
  if [ -z "$name" ]; then
    log "waiting: the trusted certificate $trust names no host"
    nap "$wait_missing"
    continue
  fi
  log "connecting to $name:$port at $addr, after $cursor"
  frames "$dir" <"$fifo" >>"$trace" &
  frames_pid=$!
  curl -sS -N --resolve "$name:$port:$addr" \
    --cert "$tls/cert.pem" --key "$tls/key.pem" --cacert "$trust" \
    --connect-timeout 10 --speed-limit 1 --speed-time "$dead_after" \
    -H "Last-Event-ID: $cursor" "https://$name:$port/events/stream?types=buildbox.*" \
    >"$fifo" 2>>"$dir/reader.log" &
  curl_pid=$!
  rc=0
  wait "$curl_pid" || rc=$?
  wait "$frames_pid" || true
  curl_pid=""
  frames_pid=""
  if [ "$rc" = 28 ]; then
    log "curl exit 28: no bytes for $dead_after s, a dead link; reconnecting"
  else
    log "curl exit $rc; reconnecting"
  fi
  nap "$retry"
done
