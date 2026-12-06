#!/usr/bin/env bash
# shellcheck disable=SC2329 # cleanup runs from the EXIT trap, the predicates through until_ok
# box-stream-spec.sh: the packaged box-stream (checks.burl-buildbox-stream,
# plan 1272 slice 2) against a real kwike daemon on loopback, with box-stream
# and kwike on PATH. Like box-kwike-spec.sh, it runs itself again inside a
# user, network and UTS namespace of its own: only loopback, the hostname
# an EC2 internal name (as the real box's is: not `buildbox`), every TLS
# directory and state file under a temp dir. Exits 1
# if any case goes wrong, naming it.
set -uo pipefail

if [ -z "${BOX_STREAM_SPEC_INSIDE:-}" ]; then
  exec env BOX_STREAM_SPEC_INSIDE=1 unshare --user --map-root-user --net --uts -- bash "$0" "$@"
fi
ip link set lo up
box_host=ip-172-31-10-5.us-east-2.compute.internal
hostname "$box_host"

work="$(mktemp -d)"
failed=0
ok() { echo "ok: $1"; }
bad() { echo "FAIL: $1: $2"; failed=1; }
daemon_pid=""
reader_pid=""
cleanup() {
  # The reader's TERM trap logs into $work, so it ends before $work goes.
  [ -z "$reader_pid" ] || { kill "$reader_pid"; wait "$reader_pid"; } 2>/dev/null
  [ -z "$daemon_pid" ] || { kill -CONT "$daemon_pid"; kill "$daemon_pid"; } 2>/dev/null
  rm -rf "$work"
}
trap cleanup EXIT
# until SECONDS CONDITION...: true once the condition holds, false after
# SECONDS of checking it every 0.2 s.
until_ok() {
  local n=$(($1 * 5))
  shift
  while [ "$n" -gt 0 ]; do
    "$@" && return 0
    sleep 0.2
    n=$((n - 1))
  done
  return 1
}

# --- --frames: the cursor only on a frame's blank line (e6's rule).
f="$work/frames"
stat_ev='{"id":"01","type":"buildbox.stat","payload":{"load1":1}}'
printf 'id: 01\ndata: %s\n' "$stat_ev" | box-stream --frames "$f"
if [ ! -e "$f/cursor" ] && [ ! -e "$f/stat.json" ]; then
  ok "a frame with no blank line yet commits nothing"
else
  bad "a frame with no blank line" "cursor '$(cat "$f/cursor" 2>/dev/null)', stat '$(cat "$f/stat.json" 2>/dev/null)'"
fi
printf 'id: 01\ndata: %s\n\n: keepalive\n\n' "$stat_ev" | box-stream --frames "$f"
if [ "$(cat "$f/cursor")" = 01 ] && [ "$(cat "$f/stat.json")" = "$stat_ev" ]; then
  ok "its blank line commits the cursor and the stat; a keepalive commits nothing"
else
  bad "a whole frame" "cursor '$(cat "$f/cursor")', stat '$(cat "$f/stat.json")'"
fi
printf 'id: 02\r\ndata: {"id":"02","type":"buildbox.other",\r\ndata: "payload":{}}\r\n\r\n' | box-stream --frames "$f"
if [ "$(cat "$f/cursor")" = 02 ] && [ "$(cat "$f/stat.json")" = "$stat_ev" ]; then
  ok "a CRLF frame of another type moves the cursor and leaves the stat"
else
  bad "a CRLF frame of another type" "cursor '$(cat "$f/cursor")', stat '$(cat "$f/stat.json")'"
fi
printf 'id: 03\ndata: {"id":"03","type":"buildbox.stat",\ndata: "payload":{}}\n\n' | box-stream --frames "$f"
if [ "$(cat "$f/stat.json")" = $'{"id":"03","type":"buildbox.stat",\n"payload":{}}' ]; then
  ok "a data field on two lines is joined with a newline"
else
  bad "two data lines" "stat '$(cat "$f/stat.json")'"
fi

# --- show: the pane's lines, from the newest stat.
s="$work/show"
mkdir -p "$s"
payload='{"load1":0.52,"load5":1.25,"load15":3.00,"mem_available_kb":48123456,"mem_total_kb":65000000,"store_free_kb":111366916,"store_free_h":"107G","store_used_pct":75,"builds":3,"jobs":["crystal-1.17.1","building","burl-spec-0.1","burl-spec-0.1"]}'
ts="$(date -u -d '@'"$(($(date -u +%s) - 12))" +%Y-%m-%dT%H:%M:%S.123456789Z)"
printf '{"id":"x","type":"buildbox.stat","payload":%s,"timestamp":"%s"}\n' "$payload" "$ts" >"$s/stat.json"
want=$'load 0.52 1.25 3.00\nmem 45G avail of 61G\ndisk 107G free (75% used)\njob building\njob burl-spec-0.1 x2\njob crystal-1.17.1'
got="$(BOX_STREAM_DIR="$s" box-stream show)"
age="$(printf '%s\n' "$got" | sed -n 's/^age //p')"
if [ "$(printf '%s\n' "$got" | sed 1d)" = "$want" ] && [ "$age" -ge 12 ] && [ "$age" -le 14 ]; then
  ok "show prints the pane's lines (load as spelled, mem floored, df's strings, jobs counted), age ${age}s"
else
  bad "show" "got: $got"
fi
# The same instant written in another zone, as a daemon off UTC writes it.
ts5="$(TZ=America/New_York date -d '@'"$(($(date -u +%s) - 12))" +%Y-%m-%dT%H:%M:%S.5%:z)"
printf '{"id":"x","type":"buildbox.stat","payload":%s,"timestamp":"%s"}\n' "$payload" "$ts5" >"$s/stat.json"
age="$(BOX_STREAM_DIR="$s" box-stream show | sed -n 's/^age //p')"
if [ -n "$age" ] && [ "$age" -ge 12 ] && [ "$age" -le 14 ]; then
  ok "a timestamp with an offset ($ts5) gives the same age, ${age}s"
else
  bad "a timestamp with an offset" "$ts5 gave age '$age'"
fi
# The desktop builder's stat carries "login" (plan 281, DESKBOX), and show
# prints it last. The box's stat above has none, and printed no login line.
for l in free busy; do
  printf '{"id":"x","type":"buildbox.stat","payload":%s,"timestamp":"%s"}\n' "${payload%\}},\"login\":\"$l\"}" "$ts" >"$s/stat.json"
  got="$(BOX_STREAM_DIR="$s" box-stream show)"
  if [ "$(printf '%s\n' "$got" | sed 1d)" = "$want"$'\n'"login $l" ]; then
    ok "show prints 'login $l' for a desktop stat, after the box's lines"
  else
    bad "show login $l" "got: $got"
  fi
done
printf '{"id":"x","type":"buildbox.stat","payload":%s,"timestamp":"%s"}\n' "${payload%\}},\"login\":\"maybe\"}" "$ts" >"$s/stat.json"
if ! BOX_STREAM_DIR="$s" box-stream show | grep -q '^login'; then
  ok "show prints no login line for a value that is neither free nor busy"
else
  bad "show login maybe" "printed a login line"
fi
# The desk's GPU (plan 281, FLEETGPU): a gpu line after disk, its memory
# in GiB to one place. The box's stat above has no gpu fields, as a
# machine with no nvidia-smi, or one whose nvidia-smi failed, sends
# (stat.sh), and printed no gpu line.
gpu=',"gpu_name":"NVIDIA GeForce RTX 3060","gpu_util_pct":37,"gpu_mem_used_mib":2150,"gpu_mem_total_mib":12288,"login":"free"}'
printf '{"id":"x","type":"buildbox.stat","payload":%s,"timestamp":"%s"}\n' "${payload%\}}$gpu" "$ts" >"$s/stat.json"
got="$(BOX_STREAM_DIR="$s" box-stream show)"
gpu_want=$'load 0.52 1.25 3.00\nmem 45G avail of 61G\ndisk 107G free (75% used)\ngpu 37% 2.1/12.0 GiB\njob building\njob burl-spec-0.1 x2\njob crystal-1.17.1\nlogin free'
if [ "$(printf '%s\n' "$got" | sed 1d)" = "$gpu_want" ]; then
  ok "show prints 'gpu 37% 2.1/12.0 GiB' after disk for a stat with gpu fields"
else
  bad "show gpu" "got: $got"
fi
# An idle GPU is a line too: zero is a reading, not an absence.
printf '{"id":"x","type":"buildbox.stat","payload":%s,"timestamp":"%s"}\n' "${payload%\}},\"gpu_util_pct\":0,\"gpu_mem_used_mib\":0,\"gpu_mem_total_mib\":12288}" "$ts" >"$s/stat.json"
if [ "$(BOX_STREAM_DIR="$s" box-stream show | grep '^gpu')" = "gpu 0% 0.0/12.0 GiB" ]; then
  ok "an idle GPU prints 'gpu 0% 0.0/12.0 GiB'"
else
  bad "show idle gpu" "got: $(BOX_STREAM_DIR="$s" box-stream show | grep '^gpu')"
fi
# A gpu field that is not a number (an older or broken writer) is no line.
printf '{"id":"x","type":"buildbox.stat","payload":%s,"timestamp":"%s"}\n' "${payload%\}},\"gpu_util_pct\":null,\"gpu_mem_used_mib\":2150,\"gpu_mem_total_mib\":12288}" "$ts" >"$s/stat.json"
got="$(BOX_STREAM_DIR="$s" box-stream show)"
if [ "$(printf '%s\n' "$got" | sed 1d)" = "$want" ]; then
  ok "show prints no gpu line when a gpu field is not a number"
else
  bad "show gpu null" "got: $got"
fi
if ! BOX_STREAM_DIR="$work/empty" box-stream show >/dev/null 2>&1; then
  ok "show with no stat exits non-zero"
else
  bad "show with no stat" "exit 0"
fi
printf '{"id":"x","type":"buildbox.stat","payl\n' >"$s/stat.json"
if ! BOX_STREAM_DIR="$s" box-stream show >/dev/null 2>&1; then
  ok "show with a corrupt stat exits non-zero"
else
  bad "show with a corrupt stat" "exit 0"
fi

# --- A stat is the event's own type, not text inside its payload
# (burl-support-2, 3).
f2="$work/frames2"
printf 'id: 01\ndata: %s\n\n' "$stat_ev" | box-stream --frames "$f2"
printf 'id: 02\ndata: {"id":"02","type":"buildbox.job","payload":{"type":"buildbox.stat"}}\n\n' | box-stream --frames "$f2"
if [ "$(cat "$f2/stat.json")" = "$stat_ev" ] && [ "$(cat "$f2/cursor")" = 02 ]; then
  ok "an event with buildbox.stat only inside its payload leaves the stat, and moves the cursor"
else
  bad "a stat inside a payload" "stat '$(cat "$f2/stat.json")', cursor '$(cat "$f2/cursor")'"
fi

# --- A real daemon, as the box runs it, and the laptop's side of trust.
box="$work/box"
lap="$work/laptop/tls"
mkdir -p "$box"
kwike cert init --tls-dir "$box/tls" >/dev/null
kwike cert init --tls-dir "$lap" >/dev/null
install -m 644 "$lap/cert.pem" "$box/tls/trusted/laptop.pem"
mkdir -p "$lap/trusted"
cp "$box/tls/cert.pem" "$lap/trusted/buildbox.pem"
addr="$work/addr"
echo 127.0.0.2 >"$addr"
port=18472
start_daemon() {
  (cd "$box" && HOME="$box" XDG_CONFIG_HOME="$work/xdg-none" exec kwike daemon --tls-dir "$box/tls" --tls-addr "127.0.0.2:$port" >>"$work/daemon.log" 2>&1) &
  daemon_pid=$!
  until_ok 10 test -S "$box/.kwike/daemon.sock"
}
start_daemon || { echo "FAIL: the daemon did not start: $(cat "$work/daemon.log")"; exit 1; }
post() { # type marker: posts an event, prints its id
  curl -sS --unix-socket "$box/.kwike/daemon.sock" -X POST -H 'Content-Type: application/json' \
    -d "{\"type\":\"$1\",\"payload\":{\"marker\":\"$2\"}}" http://localhost/events \
    | sed -n 's/.*"id":"\([^"]*\)".*/\1/p'
}

st="$work/stream"
trace="$work/trace"
start_reader() {
  BOX_STREAM_DIR="$st" BOX_KWIKE_TLS="$lap" BOX_ADDR_FILE="$addr" BOX_KWIKE_PORT="$port" \
    BOX_STREAM_RETRY=1 BOX_STREAM_WAIT="${WAIT:-1}" BOX_STREAM_TRACE="$trace" box-stream &
  reader_pid=$!
}
has_marker() { grep -q "\"marker\":\"$1\"" "$st/stat.json" 2>/dev/null; }
cursor_is() { [ "$(cat "$st/cursor" 2>/dev/null)" = "$1" ]; }
traced() { grep -qx "$1" "$trace" 2>/dev/null; }

# --- Live: a stat posted on the box reaches stat.json and the cursor.
start_reader
until_ok 10 grep -q connecting "$st/reader.log" 2>/dev/null
sleep 1
a="$(post buildbox.stat A)"
if until_ok 5 has_marker A && until_ok 2 cursor_is "$a" && grep -q "connecting to $box_host:$port" "$st/reader.log"; then
  ok "a stat posted on the box reaches stat.json, and the cursor is its id (the reader connected as $box_host, the name in the trusted certificate)"
else
  bad "a live stat" "stat '$(cat "$st/stat.json" 2>/dev/null)', cursor '$(cat "$st/cursor" 2>/dev/null)', id '$a'; log: $(tail -3 "$st/reader.log")"
fi
o="$(post other.type O)"
sleep 2
if ! traced "$o" && has_marker A; then
  ok "an event outside buildbox.* is not sent down the stream"
else
  bad "an event outside buildbox.*" "trace has it, or the stat moved"
fi

# --- A second reader on the same directory leaves at once.
out="$(BOX_STREAM_DIR="$st" BOX_KWIKE_TLS="$lap" BOX_ADDR_FILE="$addr" timeout 5 box-stream 2>&1)"
rc=$?
if [ "$rc" = 0 ] && [[ $out == *"another reader holds"* ]] && kill -0 "$reader_pid" 2>/dev/null; then
  ok "a second reader on the same directory leaves, and the first runs on"
else
  bad "a second reader" "rc $rc: $out"
fi

# --- TERM, by pid: the reader and its children end, the fifo goes.
kids="$(pgrep -P "$reader_pid" | tr '\n' ' ')"
kill -TERM "$reader_pid"
wait "$reader_pid" 2>/dev/null
reader_pid=""
left=""
for k in $kids; do [ -e "/proc/$k" ] && left="$left $k"; done
if [ -n "$kids" ] && [ -z "$left" ] && [ ! -e "$st/.stream.fifo" ] && tail -1 "$st/reader.log" | grep -q stopped; then
  ok "TERM by pid ends the reader and its children ($kids), and removes the fifo"
else
  bad "TERM by pid" "children '$kids', still alive '$left', fifo $([ -e "$st/.stream.fifo" ] && echo present || echo gone)"
fi

# --- Resume: two stats posted while no reader runs arrive once each,
# and nothing read before arrives again.
b="$(post buildbox.stat B)"
c="$(post buildbox.stat C)"
c_at=$SECONDS
start_reader
until_ok 10 traced "$c"
sleep 1
if [ "$(grep -cx "$a" "$trace")" = 1 ] && [ "$(grep -cx "$b" "$trace")" = 1 ] && [ "$(grep -cx "$c" "$trace")" = 1 ] && has_marker C; then
  ok "after a restart, the two missed stats arrive once each, A not again, and stat.json is the newest"
else
  bad "resume" "trace: $(tr '\n' ' ' <"$trace"); a $a b $b c $c"
fi

# --- No address: the reader waits and opens nothing, then connects when
# the address appears.
kill -TERM "$reader_pid"; wait "$reader_pid" 2>/dev/null; reader_pid=""
mv "$addr" "$addr.away"
: >"$st/reader.log"
start_reader
sleep 2
curls=0
for k in $(pgrep -P "$reader_pid"); do grep -q curl "/proc/$k/comm" 2>/dev/null && curls=$((curls + 1)); done
waiting="$(grep -c waiting "$st/reader.log")"
mv "$addr.away" "$addr"
until_ok 10 grep -q connecting "$st/reader.log"
sleep 1
post buildbox.stat D >/dev/null
if [ "$curls" = 0 ] && [ "$waiting" -ge 1 ] && until_ok 5 has_marker D; then
  ok "with no address it waits ($waiting waiting lines, no curl), then connects and reads"
else
  bad "no address" "curls $curls, waiting lines $waiting, stat '$(cat "$st/stat.json")'"
fi

# --- TERM while the reader naps (no address, a 30 s wait): the nap ends
# with it, and a reader started at once takes the lock (burl-support-2, 2).
kill -TERM "$reader_pid"; wait "$reader_pid" 2>/dev/null; reader_pid=""
mv "$addr" "$addr.away"
: >"$st/reader.log"
WAIT=30 start_reader
until_ok 10 grep -q waiting "$st/reader.log"
naps="$(pgrep -P "$reader_pid" | tr '\n' ' ')"
kill -TERM "$reader_pid"; wait "$reader_pid" 2>/dev/null; reader_pid=""
left=""
for k in $naps; do [ -e "/proc/$k" ] && left="$left $k"; done
out="$(BOX_STREAM_DIR="$st" BOX_KWIKE_TLS="$lap" BOX_ADDR_FILE="$addr" BOX_STREAM_WAIT=1 timeout 3 box-stream 2>&1)"
rc=$?
if [ -n "$naps" ] && [ -z "$left" ] && [ "$rc" = 124 ] && [[ $out != *"another reader holds"* ]]; then
  ok "TERM during a nap ends the nap ($naps) too, and a reader started at once runs"
else
  bad "TERM during a nap" "nap pids '$naps', still alive '$left', next reader rc $rc: $out"
fi
mv "$addr.away" "$addr"

# --- reader.log is capped (burl-support-2, 4): past 1 MB it keeps its
# last 512 KB, newest line last.
head -c 1500000 /dev/zero | tr '\0' 'x' | fold -w 100 >"$st/reader.log"
start_reader
until_ok 10 grep -q connecting "$st/reader.log"
size="$(stat -c %s "$st/reader.log")"
if [ "$size" -le 1048576 ] && [ "$size" -ge 500000 ] && tail -1 "$st/reader.log" | grep -q connecting; then
  ok "a 1.5 MB reader.log is cut to ${size} bytes, the newest lines kept"
else
  bad "reader.log's cap" "size $size, last line: $(tail -1 "$st/reader.log")"
fi

# --- A dead link: the box stops sending (its daemon stopped), and after
# about 60 s with no bytes the reader gives up on the connection and
# connects again (e6's second rule). The real 60 s, not a shortened one.
: >"$st/reader.log"
kill -STOP "$daemon_pid"
t0=$SECONDS
until_ok 100 grep -q 'curl exit 28' "$st/reader.log"
took=$((SECONDS - t0))
kill -CONT "$daemon_pid"
until_ok 30 grep -q connecting "$st/reader.log"
sleep 2
post buildbox.stat E >/dev/null
if [ "$took" -ge 55 ] && [ "$took" -le 80 ] && grep -q 'a dead link' "$st/reader.log" && until_ok 10 has_marker E; then
  ok "a silent box: curl gave up after ${took}s with no bytes, the reader reconnected and read the next stat"
else
  bad "a silent box" "took ${took}s; log: $(tr '\n' '|' <"$st/reader.log")"
fi

# --- Cursors (burl-support-2, 1, as it retracted it): with no cursor, or a
# malformed one, the reader asks for the events after one dated 90 s ago,
# so it replays the last few stats, not the box's whole history; and a
# cursor ahead of the box's ids is kept, since live events reach it all
# the same. Stats A, B and C are older than 90 s by now (the wait below
# makes sure), so none of them may come down the stream again.
while [ $((SECONDS - c_at)) -lt 95 ]; do sleep 1; done
future_id() { # a UUIDv7 an hour from now
  local h
  h="$(printf '%012x' $((($(date -u +%s) + 3600) * 1000)))"
  echo "${h:0:8}-${h:8:4}-7abc-8def-0123456789ab"
}
fut="$(future_id)"
for case in none not-a-cursor future; do
  kill -TERM "$reader_pid"; wait "$reader_pid" 2>/dev/null; reader_pid=""
  case $case in
    none) rm -f "$st/cursor" ;;
    not-a-cursor) echo not-a-cursor >"$st/cursor" ;;
    future) echo "$fut" >"$st/cursor" ;;
  esac
  : >"$st/reader.log"
  before="$(wc -l <"$trace")"
  start_reader
  until_ok 10 grep -q connecting "$st/reader.log"
  sleep 2
  m="P$RANDOM"
  t1=$SECONDS
  post buildbox.stat "$m" >/dev/null
  until_ok 5 has_marker "$m"
  took=$((SECONDS - t1))
  replayed="$(tail -n +$((before + 1)) "$trace" | grep -cxE "$a|$b|$c")"
  case $case in
    none) logged="$(grep -c 'no cursor; asking for the events after' "$st/reader.log")" ;;
    not-a-cursor) logged="$(grep -c "dropping cursor 'not-a-cursor'" "$st/reader.log")" ;;
    future) logged="$(grep -c "after $fut" "$st/reader.log")" ;;
  esac
  if has_marker "$m" && [ "$took" -le 3 ] && [ "$replayed" = 0 ] && [ "$logged" -ge 1 ]; then
    ok "cursor $case: the next stat arrives in ${took}s, and none of A, B, C is replayed"
  else
    bad "cursor $case" "stat $(has_marker "$m" && echo arrived || echo missing) after ${took}s, $replayed of A/B/C replayed, log: $(tr '\n' '|' <"$st/reader.log")"
  fi
done
if grep -q dropping "$st/reader.log"; then
  bad "a future cursor" "it was dropped: $(grep dropping "$st/reader.log")"
else
  ok "a cursor ahead of the box's ids is kept, not dropped"
fi

# --- SIGKILL (burl-support-2, 2): the reader's curl and frame reader
# outlive it and still hold the lock, so a second reader leaves rather
# than writing the same files beside them.
kids="$(pgrep -P "$reader_pid" | tr '\n' ' ')"
kill -KILL "$reader_pid"; wait "$reader_pid" 2>/dev/null; reader_pid=""
out="$(BOX_STREAM_DIR="$st" BOX_KWIKE_TLS="$lap" BOX_ADDR_FILE="$addr" BOX_KWIKE_PORT="$port" timeout 5 box-stream 2>&1)"
rc=$?
alive=""
for k in $kids; do [ -e "/proc/$k" ] && alive="$alive $k"; done
if [ -n "$alive" ] && [ "$rc" = 0 ] && [[ $out == *"another reader holds"* ]]; then
  ok "after a SIGKILL, its children ($alive) hold the lock, and a second reader leaves"
else
  bad "after a SIGKILL" "children alive '$alive', second reader rc $rc: $out"
fi
for k in $kids; do kill "$k" 2>/dev/null; done

# --- BOX_TRUST_NAME (plan 281, DESKBOX): the desktop's reader trusts
# trusted/deskbox.pem. With only that file, a reader left at the default
# (buildbox.pem) waits, and one told the name connects and reads.
lap2="$work/laptop2/tls"
mkdir -p "$lap2/trusted"
cp "$lap/cert.pem" "$lap/key.pem" "$lap2/"
cp "$box/tls/cert.pem" "$lap2/trusted/deskbox.pem"
st2="$work/stream-default"
BOX_STREAM_DIR="$st2" BOX_KWIKE_TLS="$lap2" BOX_ADDR_FILE="$addr" BOX_KWIKE_PORT="$port" BOX_STREAM_WAIT=1 box-stream &
r2=$!
until_ok 5 grep -q 'no trusted certificate' "$st2/reader.log" 2>/dev/null
if grep -q "no trusted certificate $lap2/trusted/buildbox.pem" "$st2/reader.log" && ! grep -q connecting "$st2/reader.log"; then
  ok "with only deskbox.pem trusted, a reader at the default name waits and never connects"
else
  bad "default trust name" "log: $(tail -3 "$st2/reader.log" 2>/dev/null)"
fi
kill "$r2" 2>/dev/null; wait "$r2" 2>/dev/null
st3="$work/stream-deskbox"
BOX_STREAM_DIR="$st3" BOX_KWIKE_TLS="$lap2" BOX_ADDR_FILE="$addr" BOX_KWIKE_PORT="$port" BOX_STREAM_RETRY=1 BOX_TRUST_NAME=deskbox box-stream &
r3=$!
until_ok 10 grep -q connecting "$st3/reader.log" 2>/dev/null
sleep 1
z="$(post buildbox.stat Z)"
if until_ok 5 grep -q '"marker":"Z"' "$st3/stat.json" 2>/dev/null; then
  ok "BOX_TRUST_NAME=deskbox trusts deskbox.pem: the reader connects and reads a stat"
else
  bad "BOX_TRUST_NAME=deskbox" "stat '$(cat "$st3/stat.json" 2>/dev/null)', id '$z'; log: $(tail -3 "$st3/reader.log" 2>/dev/null)"
fi
kill "$r3" 2>/dev/null; wait "$r3" 2>/dev/null

exit "$failed"
