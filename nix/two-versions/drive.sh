#!/usr/bin/env bash
# Two versions of burl against each other, on 127.0.0.1, every file and every HOME under a new scratch directory.
# OLD_BE, OLD_PEER, NEW_BE and NEW_PEER name the binaries of each version (run.nix sets them).
#
# Each round starts one version's router and serve, and has a computer and a phone of the same or the other version pair,
# pull, send and sync with them. The rounds where both sides are one version say whether this script is right.
# From 1.85 on burls talk on an encrypted connection only (plan 2622), so where one side is older nothing goes through:
# each command must say which burl to update, and never that a key needs signing. Once the other side is updated too,
# everything works, with the files the older version wrote and no new pairing where there was one.
set -uo pipefail
root=$(mktemp -d) || exit 1
fails=0 host_pids=()
stop_host() { for p in "${host_pids[@]}"; do kill "$p" 2>/dev/null; wait "$p" 2>/dev/null; done; host_pids=(); }
trap 'stop_host; rm -rf "${root:?}"' EXIT
unset SSH_AUTH_SOCK
ok() { echo "  ok    $1"; }
bad() { echo "  FAIL  $1"; fails=$((fails + 1)); }
be() { local v=$1; shift; if [ "$v" = old ]; then "$OLD_BE" "$@"; else "$NEW_BE" "$@"; fi; }
# The same, in place of the shell that calls it, so that $! of a background call is burl itself.
in_place() { local v=$1; shift; if [ "$v" = old ]; then exec "$OLD_BE" "$@"; else exec "$NEW_BE" "$@"; fi; }
peer() { local v=$1; shift; if [ "$v" = old ]; then "$OLD_PEER" "$@"; else "$NEW_PEER" "$@"; fi; }
# as WHO COMMAND...: with a home of WHO's own; WHO is host or desk. The phone's home is its store (PhoneEngine.home!).
as() {
  local who=$1; shift
  HOME="$t/$who" XDG_CONFIG_HOME="$t/$who/config" XDG_CACHE_HOME="$t/$who/cache" XDG_STATE_HOME="$t/$who/state" \
    XDG_DATA_HOME="$t/$who/data" XDG_RUNTIME_DIR="$t/$who/run" BURL_ROUTER_SOCKET="$t/$who/run/router.sock" "$@"
}
await() { local i; for i in $(seq 1 60); do "$@" && return 0; sleep 0.5; done; return 1; }
# says WANT WHAT COMMAND...: the command succeeds and its words hold WANT; both are printed.
says() {
  local want=$1 what=$2 out rc=0; shift 2
  out=$("$@" 2>&1) || rc=$?
  if [ "$rc" = 0 ] && [[ $out == *"$want"* ]]; then ok "$what: $(tail -n 1 <<<"$out")"
  else bad "$what (exit $rc, wanted \"$want\")"; sed 's/^/          /' <<<"$out"; fi
}
# told WANT WHAT COMMAND...: the command's words hold WANT, and do not send the person to sign a key.
told() {
  local want=$1 what=$2 out; shift 2
  out=$("$@" 2>&1)
  if [[ $out == *"$want"* && $out != *"has not signed its key"* ]]; then ok "$what is told: $(grep -F -m 1 -- "$want" <<<"$out")"
  else bad "$what is told (wanted \"$want\")"; sed 's/^/          /' <<<"$out"; fi
}
has() { as "$1" peer "$2" body "$3" "$4" 2>&1 | grep -qF -- "$5"; }
holds() { if has "$1" "$2" "$3" "$4" "$5"; then ok "$6"; else bad "$6"; as "$1" peer "$2" body "$3" "$4" 2>&1 | sed 's/^/          /'; fi; }

serve_port() { sed -n 's/^serving .* on http:\/\/127\.0\.0\.1:\([0-9]*\)$/\1/p' "$t/serve.log"; }
router_port() { sed -n 's/^router on http:\/\/127\.0\.0\.1:\([0-9]*\),.*/\1/p' "$t/router.log"; }
started() { [ -n "$(serve_port)" ] && [ -n "$(router_port)" ]; }
# start_host VERSION: the router with two notebooks and a serve with a third, at the ports they had before.
start_host() {
  stop_host; : >"$t/serve.log"; : >"$t/router.log"
  as host in_place "$1" router --bind=127.0.0.1 --port="${rport:-0}" >"$t/router.log" 2>&1 & host_pids+=($!)
  as host in_place "$1" serve "$t/host/plain.burl" --port="${sport:-0}" --receive=true >"$t/serve.log" 2>&1 & host_pids+=($!)
  await started || { bad "the $1 host did not start"; cat "$t/router.log" "$t/serve.log"; return 1; }
  rport=$(router_port) sport=$(serve_port)
}
router_code() { as host be "$h" code "$1" 2>&1 | sed -n 's/^code \([0-9]*\) .*/\1/p'; }
serve_code() { as host be "$h" code 2>&1 | sed -n 's/^code \([0-9]*\) .*plain\.burl.*/\1/p'; }
# Allow, on the host, for the one request waiting for NOTEBOOK.
waiting() { as host be "$h" router pairs 2>/dev/null | awk -v n="$1" '$1 == n { print $2; exit }'; }
is_waiting() { [ -n "$(waiting "$1")" ]; }
allow() { await is_waiting "$1" && as host be "$h" router accept "$(waiting "$1")"; }
# paired NOTEBOOK WHAT COMMAND...: the command asks, the host allows it, and the command hears "accepted".
paired() {
  local name=$1 what=$2; shift 2
  "$@" >"$t/asked" 2>&1 & local asked=$!
  says accepted "the host allows $what" allow "$name"
  local rc=0; wait "$asked" || rc=$?
  says accepted "$what hears it" cat "$t/asked"
  [ "$rc" = 0 ] || bad "$what exited $rc"
}

setup() { # a new scratch directory; the files are made by the host's version, copied for the desk before anything listens
  t=$(mktemp -d "$root/XXXXXX"); rport="" sport="" step=0
  for who in host desk; do mkdir -p "$t/$who/.ssh" "$t/$who/config" "$t/$who/run"; chmod 700 "$t/$who/run"; done
  mkdir -p "$t/phone"
  for k in host desk phone; do ssh-keygen -q -t ed25519 -N "" -C "$k" -f "$t/${k}_key" || exit 1; done
  as host peer "$h" identity "$t/host_key" || exit 1
  as desk peer "$c" identity "$t/desk_key" || exit 1
  for n in plain shared pocket; do
    as host be "$h" create "$t/host/$n.burl" >/dev/null && as host peer "$h" seed "$t/host/$n.burl" || { echo "cannot make $n"; exit 1; }
    cp "$t/host/$n.burl" "$t/desk/$n.burl"
  done
  for n in shared pocket; do
    as host be "$h" router attach "$t/host/$n.burl" >/dev/null && as host be "$h" router receive "$n" on >/dev/null || { echo "cannot attach $n"; exit 1; }
  done
}

# With a code, as burl-backend pull and send do.
by_code() {
  local url="http://127.0.0.1:$sport" code
  step=$((step + 1))
  as host peer "$h" edit "$t/host/plain.burl" "host by code $step"
  code=$(serve_code)
  says "shared root" "related, with a code" as desk be "$c" related "$t/desk/plain.burl" "$url" --code="$code"
  says "to apply it" "pull, with a code" as desk be "$c" pull "$t/desk/plain.burl" "$url" "$t/desk/plain-$step.burl" --code="$code"
  says "" "merge what came" as desk be "$c" merge "$t/desk/plain.burl" "$t/desk/plain-$step.burl"
  holds desk "$c" "$t/desk/plain.burl" Active "host by code $step" "the desk holds the host's line"
  as desk peer "$c" edit "$t/desk/plain.burl" "desk by code $step"
  says "" "send, with a code" as desk be "$c" send "$t/desk/plain.burl" "$url" --code="$(serve_code)"
  holds host "$h" "$t/host/plain.burl" Active "desk by code $step" "the host holds the desk's line"
  says "sha256 verified" "fetch the whole file, with a code" as desk be "$c" fetch "$url" "$t/desk/whole-$step.burl" --code="$(serve_code)"
}
# Signed, as the Serve panel does once two computers are paired.
by_key() {
  local url="http://127.0.0.1:$rport/n/shared"
  step=$((step + 1))
  as host peer "$h" edit "$t/host/shared.burl" "host by key $step"
  says pulled "pull, signed" as desk peer "$c" pull "$t/desk/shared.burl" "$url" "$t/desk/shared-$step.burl" "$t/desk_key"
  says "" "merge what came" as desk be "$c" merge "$t/desk/shared.burl" "$t/desk/shared-$step.burl"
  holds desk "$c" "$t/desk/shared.burl" Active "host by key $step" "the desk holds the host's line"
  as desk peer "$c" edit "$t/desk/shared.burl" "desk by key $step"
  says sent "send, signed" as desk peer "$c" send "$t/desk/shared.burl" "$url" "$t/desk_key"
  holds host "$h" "$t/host/shared.burl" Active "desk by key $step" "the host holds the desk's line"
}
# The phone answers a question (OPTION 0 is Yes, 1 is No) and syncs, then syncs again with nothing new.
by_phone() {
  local url="http://127.0.0.1:$rport/n/pocket" option=$1 line="- [x] Yes"
  [ "$option" = 0 ] || line="- [x] No"
  step=$((step + 1))
  as host peer "$h" edit "$t/host/pocket.burl" "host for the phone $step"
  says ", pulled" "the phone answers and syncs" as desk peer "$c" phone "$t/phone" "$url" "$t/phone_key" "$option"
  holds host "$h" "$t/host/pocket.burl" Question "$line" "the host holds the phone's answer"
  holds desk "$c" "$t/phone/notebook/phone.burl" Active "host for the phone $step" "the phone holds the host's line"
  says "sent 0 answer(s)" "the phone syncs again" as desk peer "$c" phone "$t/phone" "$url" "$t/phone_key"
}
# Home got another address with the update, and the phone is told before its first sync there. Its pairing goes on.
moved_first() {
  local url="http://localhost:$rport/n/pocket"
  says "address: Same" "the phone takes home's new address" as desk peer "$c" move "$t/phone" "$url" "$t/phone_key"
  says "sent 0 answer(s)" "the phone syncs there" as desk peer "$c" phone "$t/phone" "$url" "$t/phone_key"
}
everything() { by_code; by_key; by_phone "$1"; }

# What an older side is told, or is the reason for: h and c are of different versions. PAIRED says whether they paired before.
apart() {
  local paired=$1 plain="http://127.0.0.1:$sport" shared="http://127.0.0.1:$rport/n/shared" pocket="http://127.0.0.1:$rport/n/pocket"
  local pull="Your burl is too old for " send="Your burl is too old for " add="Your burl is too old for " sync="Your burl is too old for "
  if [ "$c" = new ]; then
    pull="Update burl on 127.0.0.1, then pull again." send="Update burl on 127.0.0.1, then send again."
    add="Update burl on 127.0.0.1, then add it again." sync=", then sync again. Nothing was sent or fetched."
  fi
  step=$((step + 1))
  as desk peer "$c" edit "$t/desk/plain.burl" "desk apart $step"
  told "$pull" "pull, with a code" as desk be "$c" pull "$t/desk/plain.burl" "$plain" "$t/desk/apart-$step.burl" --code="$(serve_code)"
  told "$send" "send, with a code" as desk be "$c" send "$t/desk/plain.burl" "$plain" --code="$(serve_code)"
  if [ -e "$t/desk/apart-$step.burl" ]; then bad "a file came all the same"; else ok "no file came"; fi
  if has host "$h" "$t/host/plain.burl" Active "desk apart $step"; then bad "the desk's line reached the host"; else ok "the desk's line stayed on the desk"; fi
  if [ "$paired" = paired ]; then
    told "$sync" "pull, signed," as desk peer "$c" pull "$t/desk/shared.burl" "$shared" "$t/desk/apart-signed-$step.burl" "$t/desk_key"
    told "$sync" "send, signed," as desk peer "$c" send "$t/desk/shared.burl" "$shared" "$t/desk_key"
    told "$sync" "the phone's sync" as desk peer "$c" phone "$t/phone" "$pocket" "$t/phone_key"
  else
    told "$pull" "Pair" as desk peer "$c" pair "$t/desk/shared.burl" "$shared" "$(router_code shared)" "$t/desk_key"
    told "$add" "the phone's add" as desk peer "$c" add "$t/phone" "$pocket" "$(router_code pocket)" Active "$t/phone_key"
    if [ -n "$(waiting shared)$(waiting pocket)" ]; then bad "a request waits on the host"; else ok "no request waits on the host"; fi
  fi
}

begin() { # HOST CLIENT: new files, the host serving, its key signed
  h=$1 c=$2
  echo; echo "== host $h, desk and phone $c"
  setup; start_host "$h" || return
  says "Signed this computer's key" "the host signs its key" as host be "$h" router sign-key
}
pair_both() {
  paired shared "the desk" as desk peer "$c" pair "$t/desk/shared.burl" "http://127.0.0.1:$rport/n/shared" "$(router_code shared)" "$t/desk_key"
  paired pocket "the phone" as desk peer "$c" add "$t/phone" "http://127.0.0.1:$rport/n/pocket" "$(router_code pocket)" Active "$t/phone_key"
}
update_host() { h=new; echo "-- the host is updated"; start_host new; }
# A code an older burl sent is used up, so the next one is waited for.
update_client() { c=new; echo "-- the desk and the phone are updated"; sleep 61; }

# Both sides go back to the older version, with the files the newer one wrote.
go_back() { h=old c=old; echo "-- the host, the desk and the phone go back"; start_host old; }
pins() { echo "$t/desk/config/burl/known_hosts"; }
pinned() { # WANT: how the desk's one line for the host begins, after its name
  if grep -q "^127\.0\.0\.1 $1" "$(pins)"; then ok "the desk keeps the host by a key that begins $1"
  else bad "the desk keeps the host by a key that begins $1"; sed 's/^/          /' "$(pins)"; fi
}
# The desk met the host by its new key, which the older version does not compare: it says so, names the line, and with
# the line out one pull with a code is a first meeting. PAIRED says whether they are paired.
line_out() {
  local paired=$1 plain="http://127.0.0.1:$sport"
  step=$((step + 1))
  pinned v2:
  if [ "$paired" = paired ]; then
    told "this machine's signature was refused here" "pull, signed," as desk peer "$c" pull "$t/desk/shared.burl" \
      "http://127.0.0.1:$rport/n/shared" "$t/desk/back-signed-$step.burl" "$t/desk_key"
  fi
  told "remove the 127.0.0.1 line from $(pins)" "pull, with a code" as desk be "$c" pull "$t/desk/plain.burl" "$plain" \
    "$t/desk/back-$step.burl" --code="$(serve_code)"
  if [ -e "$t/desk/back-$step.burl" ]; then bad "a file came all the same"; else ok "no file came"; fi
  sed -i '/^127\.0\.0\.1 /d' "$(pins)"; echo "-- the line is taken out"
}
# The phone's app is removed, with its key and all it kept, and the older one is installed.
new_phone() {
  rm -rf "${t:?}/phone" "${t:?}/phone_key" "${t:?}/phone_key.pub"; mkdir -p "$t/phone"
  ssh-keygen -q -t ed25519 -N "" -C phone -f "$t/phone_key" || exit 1
  echo "-- the phone starts anew"
  paired pocket "the phone" as desk peer "$c" add "$t/phone" "http://127.0.0.1:$rport/n/pocket" "$(router_code pocket)" Active "$t/phone_key"
}

echo "old: $OLD_BE"; echo "new: $NEW_BE"
begin old old && pair_both && everything 0
update_host && apart paired
update_client && everything 1
begin old old && pair_both && everything 0
update_client && apart paired
update_host && everything 1
begin old old && pair_both && update_host && update_client && moved_first
begin old new && apart unpaired
update_host && pair_both && everything 0
begin new old && apart unpaired
update_client && pair_both && everything 0
begin new new && pair_both && everything 0 && everything 1
# Going back, in the order of the release notes: met before the update, met or paired after it, and a line with an old key
# alone (as 1.83 left it) that the update replaced when a code was typed.
begin old old && pair_both && everything 0 && update_host && update_client && everything 1
go_back && pinned SHA256: && by_code && by_key
begin new new && pair_both && everything 0
go_back && line_out paired && by_code && by_key && new_phone && by_phone 1
begin old old && by_code && rm "$t/desk/config/burl/known_host_keys"
pinned SHA256: && update_host && update_client
says "has a new key, kept now." "related, with a code" as desk be "$c" related "$t/desk/plain.burl" "http://127.0.0.1:$sport" --code="$(serve_code)"
go_back && line_out unpaired && by_code
echo; echo "$fails failure(s)"
[ "$fails" = 0 ]
