#!/usr/bin/env bash
# Two versions of burl against each other, on 127.0.0.1, every file and every HOME under a new scratch directory.
# Written for one pair and kept for it: an OLD before 1.85 against a NEW that is 1.85 (run.sh v1.84.0 v1.85.0). Its
# expectations are not true of 1.86; for a later pair record a table (run.sh --table, table.sh).
# OLD_BE, OLD_PEER, NEW_BE and NEW_PEER name the binaries of each version (run.nix sets them).
#
# Each round starts one version's router and serve, and has a computer and a phone of the same or the other version pair,
# pull, send and sync with them. The rounds where both sides are one version say whether this script is right.
# From 1.85 on burls talk on an encrypted connection only (plan 2622), so where one side is older nothing goes through:
# each command must say which burl to update, and never that a key needs signing. Once the other side is updated too,
# everything works, with the files the older version wrote and no new pairing where there was one.
. "$LIB"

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

update_host() { h=new; echo "-- the host is updated"; start_host new; }
# A code an older burl sent is used up, so the next one is waited for: the one shown changes within 30 seconds.
other_code() { local now; now=$(serve_code); [ -n "$now" ] && [ "$now" != "$1" ]; }
next_code() { local was i; was=$(serve_code); for i in $(seq 1 180); do other_code "$was" && return 0; sleep 0.5; done; bad "no new code in 90 s"; }
update_client() { c=new; echo "-- the desk and the phone are updated"; next_code; }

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
