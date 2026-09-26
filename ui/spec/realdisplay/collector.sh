#!/usr/bin/env bash
# realdisplay: helper
# #569 S0: a minimal OTLP/HTTP collector for the slow-resolver control.
#
#   collector.sh PORT OUTDIR
#
# Every request body burl posts is written to OUTDIR/<receive ms>-<pid>.json,
# and every response carries `Connection: close`. That second part is the
# control: Crystal's HTTP::Client closes a connection the server declines
# to keep, and the next export opens a new one, and opening one resolves
# the endpoint's host again. So with a HOSTNAME endpoint, every export
# batch after the first is a fresh `getaddrinfo` -- the reconnect ADR-0044
# names as the residual it could not fix -- without having to stop and
# restart anything mid-run.
#
# Bound to 127.0.0.1 only. Needs `socat` on PATH.
set -euo pipefail

if [ "${1:-}" = "--handle" ]; then
  out=$2
  len=0
  while IFS= read -r line; do
    line=${line%$'\r'}
    [ -z "$line" ] && break
    case "${line,,}" in
      content-length:*) len=${line#*:}; len=${len// /} ;;
    esac
  done
  head -c "$len" > "$out/$(date +%s%3N)-$$.json"
  printf 'HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}'
  exit 0
fi

port=${1:?usage: collector.sh PORT OUTDIR}
out=${2:?usage: collector.sh PORT OUTDIR}
mkdir -p "$out"
exec socat "TCP-LISTEN:$port,bind=127.0.0.1,fork,reuseaddr" "EXEC:$0 --handle $out"
