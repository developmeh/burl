#!/usr/bin/env bash
# Usage: bash nix/builders/boxd-parity.sh <burl-boxd> <socket-maker>
#
# Plan 1352, slices S2 and S3: burl-boxd against the bash scripts it
# ports, nix/deskbox/deskbox.sh (gate, ask, hold, idle, stat),
# nix/buildbox/stat.sh and nix/buildbox/idle.sh. Run from the repository
# root. Seven parts, each of which must pass:
#
#   A. deskbox-spec.sh runs against deskbox.sh and against burl-boxd (by
#      testdata/boxd/as-deskbox.sh), every section, idle included (S3).
#      Both must pass, and the transcripts, which
#      hold every run's arguments, exit status, stdout and stderr apart,
#      stub calls, lease file and idle tick file, must be byte-identical.
#   B. stat-spec.sh runs against stat.sh and against burl-boxd (by
#      testdata/boxd/as-stat.sh). Both must pass every case.
#   C. On this host, stat.sh and burl-boxd stat read the same fixtures and
#      the same real filesystems (df's disk fields against statfs). df's
#      reading must fall between two native ones, and every other field
#      must be byte-identical (see the part itself).
#   D. With no PS given, stat.sh reads the real `ps` and burl-boxd reads
#      /proc. Their builds and jobs must be identical.
#   E. testdata/boxd/human.tsv, the df -h renderings go test holds
#      HumanCeil to, must be what coreutils prints: each size becomes a
#      sparse file read with `du -h --apparent-size`, the same gnulib
#      human_readable as `df -h`. It includes the unit boundary, where
#      1023.6G rounds up to 1.0T. The bash side is the reference
#      (burl-coordinator's ruling (b), 2026-11-17).
#   F. idle-spec.sh runs against idle.sh and against burl-boxd
#      idle-poweroff (by testdata/boxd/as-idle.sh). Both must pass, and the
#      transcripts (each run's arguments, exit status, log lines, last-busy,
#      sshd calls, post and power-off order) must be byte-identical.
#   G. On a port of its own: a listener alone counts none; two real
#      established TCP connections count two, equal to what the real `ss`
#      counts for that port; closed, none again.
#
# C and D read a live machine, which can change between the two reads,
# so each tries ten times before it fails. Nothing here writes outside
# its own temporary directory.
set -uo pipefail
BOXD=$(cd "$(dirname "$1")" && pwd)/$(basename "$1"); MKSOCK=${2:?socket-maker}
export BURL_BOXD=$BOXD
here=nix/builders
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
failed=0
ok() { echo "ok: $1"; }
# STOP_AT_FAIL=1 (mutants.sh, MUTANT-SPEED): stop at the first FAIL, since
# one red is all a mutant needs. The control never sets it.
bad() {
  echo "FAIL: $1"; failed=1
  [ -z "${STOP_AT_FAIL:-}" ] || { echo "stopped at the first FAIL (STOP_AT_FAIL)"; exit 1; }
}

# --- A
DESKBOX_SPEC_TRANSCRIPT=$T/bash.t bash nix/deskbox/deskbox-spec.sh nix/deskbox/deskbox.sh >"$T/a-bash.log" 2>&1; ra=$?
DESKBOX_SPEC_TRANSCRIPT=$T/boxd.t bash nix/deskbox/deskbox-spec.sh "$here/testdata/boxd/as-deskbox.sh" >"$T/a-boxd.log" 2>&1; rb=$?
runs=$(grep -c '^== run' "$T/bash.t" 2>/dev/null || echo 0)
if [ $ra != 0 ]; then
  bad "A: deskbox-spec fails against deskbox.sh itself"; grep FAIL "$T/a-bash.log"
elif [ $rb != 0 ]; then
  bad "A: deskbox-spec fails against burl-boxd ($(grep -c '^FAIL' "$T/a-boxd.log") case(s))"; grep FAIL "$T/a-boxd.log"
elif [ "$runs" -lt 30 ]; then
  bad "A: only $runs runs in the transcript"
elif ! cmp -s "$T/bash.t" "$T/boxd.t"; then
  bad "A: the transcripts differ"; diff "$T/bash.t" "$T/boxd.t" | head -40
else
  ok "A: deskbox-spec, $(grep -c '^ok' "$T/a-boxd.log") cases pass on both, and $runs runs are byte-identical (stdout and stderr apart, exit statuses, stub calls, the lease and tick files)"
fi

# --- B
bash nix/buildbox/stat-spec.sh nix/buildbox/stat.sh "$MKSOCK" >"$T/b-bash.log" 2>&1; ra=$?
bash nix/buildbox/stat-spec.sh "$here/testdata/boxd/as-stat.sh" "$MKSOCK" >"$T/b-boxd.log" 2>&1; rb=$?
names() { sed -n 's/^\(ok\|FAIL\): \([^:]*\).*/\1: \2/p' "$1"; }
if [ $ra != 0 ] || [ $rb != 0 ]; then
  bad "B: stat-spec: stat.sh exit $ra, burl-boxd exit $rb"; grep FAIL "$T/b-bash.log" "$T/b-boxd.log"
elif [ "$(names "$T/b-bash.log")" != "$(names "$T/b-boxd.log")" ]; then
  bad "B: stat-spec passed different cases"; diff <(names "$T/b-bash.log") <(names "$T/b-boxd.log")
else
  ok "B: stat-spec, all $(grep -c '^ok' "$T/b-boxd.log") cases pass on both"
fi

# --- C and D
"$MKSOCK" "$T/sock"
printf '0.52 1.25 3.00 4/321 9999\n' >"$T/loadavg"
printf 'MemTotal:       65000000 kB\nMemAvailable:   48123456 kB\n' >"$T/meminfo"
h=0123456789abcdfghijklmnpqrsvwxyz
printf 'nixbld2        /nix/store/%s-burl-ui-1.0/bin/x\n' "$h" >"$T/ps"
# A fixed GPU reading, so a machine with a real nvidia-smi on PATH cannot
# move the gpu fields between the two reads below.
printf '#!%s\necho "NVIDIA GeForce RTX 3060, 37, 2150, 12288"\n' "$BASH" >"$T/smi"; chmod +x "$T/smi"
sh_stat() { env LOADAVG="$T/loadavg" MEMINFO="$T/meminfo" KWIKE_SOCKET="$T/sock" NVIDIA_SMI="$T/smi" "$@" bash -e nix/buildbox/stat.sh 2>&1; }
go_stat() { env LOADAVG="$T/loadavg" MEMINFO="$T/meminfo" KWIKE_SOCKET="$T/sock" NVIDIA_SMI="$T/smi" "$@" "$BOXD" stat 2>&1; }
disk() { sed -n 's/.*"store_free_kb":\([0-9]*\),"store_free_h":"\([^"]*\)","store_used_pct":\([0-9]*\),.*/\1 \2 \3/p' <<<"$1"; }
rest() { sed 's/"store_free_kb":[0-9]*,"store_free_h":"[^"]*","store_used_pct":[0-9]*,//' <<<"$1"; }
# C: a live disk moves between any two reads (another lane building here
# writes kilobytes a second), so df is read BETWEEN two native reads. Its
# free KiB must lie between theirs, its -h and Use% must each equal one of
# theirs, and every other field must match exactly. Ten tries, for a disk
# whose free space went up and down inside the window.
bracket() { # extra env...
  local i b1 a b2 kb h p kb1 h1 p1 kb2 h2 p2 lo hi
  for i in 1 2 3 4 5 6 7 8 9 10; do
    b1=$(go_stat "$@"); a=$(sh_stat "$@"); b2=$(go_stat "$@")
    read -r kb h p <<<"$(disk "$a")"; read -r kb1 h1 p1 <<<"$(disk "$b1")"; read -r kb2 h2 p2 <<<"$(disk "$b2")"
    if [ -n "$kb" ] && [ -n "$kb1" ] && [ -n "$kb2" ] && [ "$(rest "$a")" = "$(rest "$b1")" ] && [ "$(rest "$a")" = "$(rest "$b2")" ]; then
      lo=$kb1; hi=$kb2; [ "$lo" -le "$hi" ] || { lo=$kb2; hi=$kb1; }
      if [ "$lo" -le "$kb" ] && [ "$kb" -le "$hi" ] && { [ "$h" = "$h1" ] || [ "$h" = "$h2" ]; } && { [ "$p" = "$p1" ] || [ "$p" = "$p2" ]; }; then
        echo "df $kb KiB $h $p% between native $kb1 and $kb2"; return 0
      fi
    fi
    sleep 0.3
  done
  printf 'burl-boxd: %s\nstat.sh:   %s\nburl-boxd: %s\n' "$b1" "$a" "$b2"; return 1
}
for dir in "$T" /nix/store /; do
  [ -d "$dir" ] || continue
  if out=$(bracket STORE="$dir" PS="cat $T/ps"); then
    ok "C: native disk reading agrees with df on $dir: $out"
  else
    bad "C: $dir: native and df disagree"; echo "$out"
  fi
done
# D: only builds and jobs, which processes starting and ending can move.
jobs_of() { sed -n 's/.*\("builds":.*\)}$/\1/p' <<<"$1"; }
for i in 1 2 3 4 5 6 7 8 9 10; do
  a=$(sh_stat STORE="$T"); b=$(go_stat STORE="$T")
  [ -n "$(jobs_of "$a")" ] && [ "$(jobs_of "$a")" = "$(jobs_of "$b")" ] && break
  sleep 0.3
done
if [ -n "$(jobs_of "$a")" ] && [ "$(jobs_of "$a")" = "$(jobs_of "$b")" ]; then
  ok "D: the same builds and jobs from /proc as from ps: $(jobs_of "$b")"
else
  bad "D: /proc and ps differ"; echo "stat.sh:   $a"; echo "burl-boxd: $b"
fi

# --- E
n=0
while IFS=$'\t' read -r bytes want; do
  case $bytes in '' | '#'*) continue ;; esac
  n=$((n + 1))
  truncate -s "$bytes" "$T/sparse" || { bad "E: cannot make a $bytes-byte sparse file here"; continue; }
  got=$(du -h --apparent-size "$T/sparse" | cut -f1)
  [ "$got" = "$want" ] || bad "E: $bytes bytes: coreutils prints $got, human.tsv says $want"
  rm -f "$T/sparse"
done <"$here/testdata/boxd/human.tsv"
[ "$n" -ge 20 ] || bad "E: only $n sizes in human.tsv"
[ $failed = 1 ] || ok "E: all $n df -h renderings in human.tsv are coreutils' own"

# --- F
IDLE_SPEC_TRANSCRIPT=$T/idle-bash.t bash nix/buildbox/idle-spec.sh nix/buildbox/idle.sh >"$T/f-bash.log" 2>&1; ra=$?
IDLE_SPEC_TRANSCRIPT=$T/idle-boxd.t bash nix/buildbox/idle-spec.sh "$here/testdata/boxd/as-idle.sh" >"$T/f-boxd.log" 2>&1; rb=$?
runs=$(grep -c '^== run' "$T/idle-bash.t" 2>/dev/null || echo 0)
if [ $ra != 0 ]; then
  bad "F: idle-spec fails against idle.sh itself"; grep FAIL "$T/f-bash.log"
elif [ $rb != 0 ]; then
  bad "F: idle-spec fails against burl-boxd ($(grep -c '^FAIL' "$T/f-boxd.log") case(s))"; grep FAIL "$T/f-boxd.log"
elif [ "$runs" -lt 20 ]; then
  bad "F: only $runs runs in the transcript"
elif ! cmp -s "$T/idle-bash.t" "$T/idle-boxd.t"; then
  bad "F: the transcripts differ"; diff "$T/idle-bash.t" "$T/idle-boxd.t" | head -40
else
  ok "F: idle-spec, $(grep -c '^ok' "$T/f-boxd.log") cases pass on both, and $runs runs are byte-identical (logs, last-busy, sshd calls, post and power-off order)"
fi

# --- G
# A listener on a free port: a listening socket is not a session, so
# none. Then two clients connected to it: two established sockets whose
# local port is the listener's (the count must not merely equal ss's by
# counting the listener instead). Then closed: none.
cat >"$T/conn.py" <<'PY'
import os, socket, sys, time
def until(f):
    end = time.time() + 20
    while not os.path.exists(f):
        if time.time() > end: sys.exit("timed out waiting for " + f)
        time.sleep(0.05)
s = socket.socket(); s.bind(("127.0.0.1", 0)); s.listen(2)
open(sys.argv[1], "w").write(str(s.getsockname()[1]))
until(sys.argv[2])
cs = [socket.create_connection(s.getsockname()) for _ in range(2)]
acc = [s.accept()[0] for _ in range(2)]
open(sys.argv[3], "w").write("up")
until(sys.argv[4])
PY
python3 "$T/conn.py" "$T/port" "$T/go" "$T/up" "$T/done" & cp=$!
for _ in $(seq 50); do [ -s "$T/port" ] && break; sleep 0.1; done
port=$(cat "$T/port" 2>/dev/null)
native_listen=$("$BOXD" established "$port")
touch "$T/go"
for _ in $(seq 50); do [ -s "$T/up" ] && break; sleep 0.1; done
sleep 0.2
native=$("$BOXD" established "$port"); real=$(ss -Htn state established "( sport = :$port )" | wc -l)
touch "$T/done"; wait $cp 2>/dev/null
native_after=$("$BOXD" established "$port")
if [ -z "$port" ] || [ ! -s "$T/up" ]; then
  bad "G: the test connections did not come up"
elif [ "$native_listen" = 0 ] && [ "$native" = "$real" ] && [ "$native" = 2 ] && [ "$native_after" = 0 ]; then
  ok "G: port $port: listening only, native $native_listen; two established, native $native, ss $real; closed, native $native_after"
else
  bad "G: port $port: listening only, native $native_listen (want 0); two established, native $native, ss $real (want 2); closed, native $native_after (want 0)"
fi

exit $failed
