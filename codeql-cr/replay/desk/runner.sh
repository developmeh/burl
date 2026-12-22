#!/usr/bin/env bash
# CodeQL runs on another machine, over ssh: one job at a time, nice 19,
# --threads=12, --ram=8000, with a memory floor (job.sh). Set DESK_HOST
# (user@host), DESK_KEY (an ssh key) and, for setup, DESK_STORE (a nix store
# URL of that machine), CODEQL_STORE and PACK_STORE (store paths of the CLI
# and the extractor pack). DESK_LEASE, if set, is the file job.sh stamps.
#
#   runner.sh check                 read-only: what the desk has, free memory, the queue
#   runner.sh setup                 copy the CodeQL CLI (4 GB) and root it and the pack.
#   runner.sh push LOCALDIR NAME    copy a scratch folder to ~/codeql-desk/work/NAME (sources are only read there); folders named db are left out unless DB=1
#   runner.sh run NAME SCRIPT ARGS  run SCRIPT (a local bash file) on the desk in work/NAME, as one user unit
#   runner.sh status [NAME]         the unit's state, the log's tail, the lowest free memory seen
#   runner.sh fetch NAME LOCALDIR   copy work/NAME back, databases left out (add DB=1 to take them)
#   runner.sh stop NAME             stop that unit, and only that unit
#
# SCRIPT runs with: $CODEQL (the CLI), $PACK (the extractor pack), $QLFLAGS
# ("--threads=12 --ram=8000"), $WORK (its folder). It must pass $QLFLAGS to every
# `codeql database create|analyze|query run`, and run one CodeQL command at a time.
# Nothing of a scanned project is built or run: the extractor and the queries only.
set -euo pipefail
CODEQL_STORE=${CODEQL_STORE:-}; PACK_STORE=${PACK_STORE:-}
KEY=${DESK_KEY:?set DESK_KEY}
HOST=${DESK_HOST:?set DESK_HOST}
STORE=${DESK_STORE:-}
R=codeql-desk                        # under the remote user's home
desk() { ssh -o BatchMode=yes -o ConnectTimeout=10 -i "$KEY" "$HOST" "$@"; }
name_ok() { [[ $1 =~ ^[a-z0-9][a-z0-9-]{0,40}$ ]] || { echo "NAME is lowercase letters, digits and -: $1" >&2; exit 2; }; }
cmd=${1:-}; shift || true
case $cmd in
check)
  desk "for p in $CODEQL_STORE $PACK_STORE; do [ -e \$p ] && echo \"have \$p\" || echo \"missing \$p\"; done
        ls -l ~/$R/roots 2>/dev/null; free -g | sed -n 1,2p; df -h ~ | tail -1
        systemctl --user list-units 'codeql-*' --no-legend 2>/dev/null; ls ~/$R/work 2>/dev/null" ;;
setup)
  [ -n "$STORE" ] && [ -e "$CODEQL_STORE" ] && [ -e "$PACK_STORE" ] || { echo "set DESK_STORE, CODEQL_STORE and PACK_STORE to things in this store" >&2; exit 2; }
  nix copy --no-check-sigs --to "$STORE" "$CODEQL_STORE" "$PACK_STORE"
  desk "mkdir -p ~/$R/roots ~/$R/work && N=/nix/var/nix/profiles/default/bin/nix-store &&
        \$N --add-root ~/$R/roots/codeql --indirect -r $CODEQL_STORE >/dev/null &&
        \$N --add-root ~/$R/roots/pack --indirect -r $PACK_STORE >/dev/null && ls -l ~/$R/roots &&
        ~/$R/roots/codeql/bin/codeql version --format=terse"
  desk "cat > ~/$R/job.sh && chmod +x ~/$R/job.sh" < "$(dirname "$(readlink -f "$0")")/job.sh" ;;
push)
  src=$1; name=$2; name_ok "$name"; [ -d "$src" ] || { echo "no folder $src" >&2; exit 2; }
  desk "mkdir -p ~/$R/work/$name"
  ex=(--exclude 'db'); [ "${DB:-0}" = 1 ] && ex=()
  rsync -a --delete "${ex[@]}" --exclude 'home' --exclude '.job.log' --exclude '.mem.log' -e "ssh -o BatchMode=yes -i $KEY" "$src"/ "$HOST:$R/work/$name/" ;;
run)
  name=$1; script=$2; shift 2; name_ok "$name"; [ -f "$script" ] || { echo "no script $script" >&2; exit 2; }
  desk "mkdir -p ~/$R/work/$name && cat > ~/$R/work/$name/.script.sh" < "$script"
  args=$(printf ' %q' "$@")
  desk "systemd-run --user --unit=codeql-$name --collect -p Nice=19 -p MemoryMax=12G -p MemorySwapMax=0 ${DESK_LEASE:+--setenv=DESK_LEASE=$DESK_LEASE} \
        ~/$R/job.sh $name$args" ;;
status)
  name=${1:-}; [ -z "$name" ] && { desk "systemctl --user list-units 'codeql-*' --no-legend; cat ~/$R/lock.who 2>/dev/null"; exit 0; }
  name_ok "$name"
  desk "systemctl --user is-active codeql-$name; tail -n ${LINES_OUT:-15} ~/$R/work/$name/.job.log 2>/dev/null;
        sort -n ~/$R/work/$name/.mem.log 2>/dev/null | head -1 | sed 's/^/lowest MemAvailable MiB: /'" ;;
fetch)
  name=$1; dst=$2; name_ok "$name"; mkdir -p "$dst"
  ex=(--exclude 'db'); [ "${DB:-0}" = 1 ] && ex=()
  rsync -a "${ex[@]}" -e "ssh -o BatchMode=yes -i $KEY" "$HOST:$R/work/$name/" "$dst"/ ;;
stop)
  name=$1; name_ok "$name"; desk "systemctl --user stop codeql-$name; systemctl --user is-active codeql-$name || true" ;;
*) sed -n 2,20p "$0"; exit 2 ;;
esac
