#!/usr/bin/env bash
# Usage: bash nix/deskbox/buildslot-desktop-harness.sh <wrapper>, where the
# wrapper is ~/.claude/burl-buildslot.sh with burl-buildslot-desktop.patch
# applied (plan 281, DESKBOX: the desktop route and its watcher).
# Every side effect is stubbed: the desktop's ask and build path, the WoL
# packet, the AWS box's answer and its wake, and the command (a stub
# `just`). Its own BURL_SLOT_DIR, never ~/.claude/burl-slots. PATH is the
# stub dir plus coreutils, util-linux, sed and grep, so nothing real runs.
set -uo pipefail
W=${1:?wrapper}; H=$(mktemp -d); trap 'rm -rf "$H"' EXIT
failed=0; ok() { echo "ok: $1"; }; bad() { echo "FAIL: $1: $2"; failed=1; }
mkdir -p "$H/bin" "$H/slots"; touch "$H/key"
B=$(command -v bash)
cat >"$H/bin/ask" <<A
#!$B
echo ask >>"$H/calls"
n=\$(grep -c '^ask' "$H/calls")
s=\$(cat "$H/desk" 2>/dev/null)
case \$s in asleep-then-free) [ "\$n" -gt 2 ] && echo free ;; asleep) ;; hang) sleep 30 ;; *) echo "\$s" ;; esac
A
printf '#!%s\necho path >>"%s/calls"\n[ -e "%s/path-broken" ] && { echo "Failed to inhibit: Access denied"; exit 1; }\necho "Trusted: 1"\n' "$B" "$H" "$H" >"$H/bin/path"
printf '#!%s\necho wol >>"%s/calls"\n' "$B" "$H" >"$H/bin/wol"
printf '#!%s\n[ -e "%s/aws-up" ]\n' "$B" "$H" >"$H/bin/boxanswers"
printf '#!%s\necho boxup >>"%s/calls"\n[ -n "${BOXUP_FAILS:-}" ] || touch "%s/aws-up"\n' "$B" "$H" "$H" >"$H/bin/boxup"
cat >"$H/bin/just" <<J
#!$B
echo "just \$* BURL_CHECK_JOBS=\$BURL_CHECK_JOBS" >>"$H/calls"
[ -z "\${FLIP_AFTER:-}" ] || { sleep "\$FLIP_AFTER"; echo "\$FLIP_TO" >"$H/desk"; }
sleep "\${RUN_FOR:-0}"
exit \${JUST_RC:-0}
J
chmod +x "$H/bin/"*
P="$H/bin:$(dirname "$(command -v flock)"):$(dirname "$(command -v seq)"):$(dirname "$(command -v sed)"):$(dirname "$(command -v grep)"):$(dirname "$(command -v timeout)")"
wenv() {
  env -i PATH="$P" HOME="$H" BURL_BUILD_KIND=boxcheck BURL_SLOT_DIR="$H/slots" BURL_DESK_KEY="${KEY-$H/key}" \
    BURL_DESK_ASK="$H/bin/ask" BURL_DESK_PATH="$H/bin/path" BURL_DESK_WOL="$H/bin/wol" BURL_BOX_ANSWERS="$H/bin/boxanswers" BURL_BOX_UP="$H/bin/boxup" \
    BURL_DESK_WAKE_TIMEOUT="${WAKE:-30}" BURL_DESK_POLL="${POLL:-1}" BURL_DESK_ASK_TIMEOUT="${ASKT:-10}" BURL_BOX_CHECK_SLOTS="${SLOTS:-3}" \
    FLIP_AFTER="${FLIP_AFTER:-}" FLIP_TO="${FLIP_TO:-}" RUN_FOR="${RUN_FOR:-0}" JUST_RC="${JUST_RC:-0}" BOXUP_FAILS="${BOXUP_FAILS:-}" "$@"
}
run() { rm -f "$H/calls"; wenv "$B" "$W" just check >"$H/out" 2>&1; }
c() { grep -c "^$1" "$H/calls" 2>/dev/null || true; }
setup() { rm -f "$H/aws-up" "$H/path-broken" "$H/slots/desk-noanswer"; echo "$1" >"$H/desk"; [ "${2:-}" = up ] && touch "$H/aws-up"; return 0; }
calls() { tr '\n' ';' <"$H/calls" 2>/dev/null; }

# --- the routes
setup free; run; rc=$?
if [ $rc = 0 ] && [ "$(c wol)" = 0 ] && [ "$(c boxup)" = 0 ] && [ "$(c path)" = 1 ] && [ "$(c just)" = 1 ] && grep -q 'building on the desktop' "$H/out"; then ok "desktop free: the build path is checked, it builds there, no WoL, the AWS box left alone"; else bad "free" "rc=$rc calls=$(calls) out=$(cat "$H/out")"; fi
setup "busy session 3 is a local login (Class=user, Remote=no, State=active)"; run; rc=$?
if [ $rc = 0 ] && [ "$(c wol)" = 0 ] && [ "$(c boxup)" = 1 ] && [ "$(c path)" = 0 ] && grep -q 'someone is logged in there (session 3' "$H/out"; then ok "Paul logged in: the AWS box is woken, the desktop is not"; else bad "busy" "rc=$rc calls=$(calls) out=$(cat "$H/out")"; fi
setup "busy session 3" up; run
if [ "$(c boxup)" = 0 ] && [ "$(c just)" = 1 ]; then ok "Paul logged in and the AWS box up: no wake, it builds"; else bad "busy, box up" "calls=$(calls)"; fi
setup asleep-then-free; run; rc=$?
if [ $rc = 0 ] && [ "$(c wol)" = 1 ] && [ "$(c boxup)" = 0 ] && grep -q 'building on the desktop' "$H/out"; then ok "asleep: one WoL packet, then it answers free and builds"; else bad "asleep then free" "rc=$rc calls=$(calls) out=$(cat "$H/out")"; fi
setup asleep; WAKE=3 run; rc=$?
if [ $rc = 0 ] && [ "$(c wol)" = 1 ] && [ "$(c boxup)" = 1 ] && grep -q 'did not answer within 3 s' "$H/out"; then ok "asleep and never answers: one WoL, then the AWS box, said in one line"; else bad "asleep" "rc=$rc calls=$(calls) out=$(cat "$H/out")"; fi
# S2: the no-answer is remembered: the next run sends no packet and does not wait.
t0=$SECONDS; WAKE=3 run; dt=$((SECONDS - t0))
if [ "$(c wol)" = 0 ] && [ "$(c boxup)" = 0 ] && [ $dt -lt 3 ] && grep -q 'did not answer a wake 0 min ago' "$H/out"; then ok "S2: a desktop that did not answer a wake is not woken again for 10 min (${dt} s)"; else bad "S2 cache" "dt=$dt calls=$(calls) out=$(cat "$H/out")"; fi
setup free; KEY=/nonexistent run
if [ "$(c ask)" = 0 ] && [ "$(c boxup)" = 1 ]; then ok "no builder key: the desktop is never asked, the AWS box as before"; else bad "no key" "calls=$(calls)"; fi
setup "busy session 3"; BOXUP_FAILS=1 run; rc=$?
if [ $rc = 2 ] && [ "$(c just)" = 0 ] && grep -q 'did not bring it back' "$H/out" && [ ! -s "$H/slots/boxcheck1" ]; then ok "logged in and the AWS box will not wake: exit 2, nothing run, the slot's holder line cleared"; else bad "box fails" "rc=$rc out=$(cat "$H/out")"; fi
# F4: free, but the build path fails.
setup free; touch "$H/path-broken"; run; rc=$?
if [ $rc = 0 ] && [ "$(c boxup)" = 1 ] && grep -q 'free but its build path fails (Failed to inhibit: Access denied)' "$H/out"; then ok "F4: free but the ssh-ng build path fails: the AWS box, saying why"; else bad "F4" "rc=$rc calls=$(calls) out=$(cat "$H/out")"; fi
# S1: a hung ask is cut off by its timeout.
setup hang; t0=$SECONDS; ASKT=1 WAKE=2 run; dt=$((SECONDS - t0))
if [ $dt -lt 12 ] && [ "$(c boxup)" = 1 ]; then ok "S1: a hung ask is cut off (${dt} s in all), and the AWS box is used"; else bad "S1" "dt=$dt calls=$(calls)"; fi

# --- F1: no route goes stale waiting for a lock. A desktop run tries its
# own lock and never waits, so it builds at once even with the AWS pool
# full; the answer it acted on is seconds old.
setup free
( exec 9>>"$H/slots/boxcheck1"; flock 9; sleep 4 ) & holder=$!
sleep 0.5; t0=$SECONDS; SLOTS=1 run; rc=$?; dt=$((SECONDS - t0)); wait $holder
if [ $rc = 0 ] && [ $dt -lt 3 ] && grep -q 'building on the desktop' "$H/out" && [ "$(c boxup)" = 0 ]; then ok "F1: with the AWS pool full, a free desktop builds at once (${dt} s), no wait for a slot"; else bad "F1" "rc=$rc dt=$dt calls=$(calls) out=$(cat "$H/out")"; fi
# G1: the no-answer cache survives its own use: three asleep runs, one packet.
setup asleep; w=""; for i in 1 2 3; do WAKE=2 run; w="$w$(c wol)"; done
if [ "$w" = 100 ]; then ok "G1: a desktop asleep for good gets one WoL packet across three runs (per run: $w)"; else bad "G1" "WoL per run: $w"; fi
# S6: the desktop has its own lock pool. A desktop run takes deskcheck1 and
# no AWS slot; with deskcheck1 held elsewhere the run goes to the AWS box,
# and no line claims the desktop.
setup free; rm -f "$H"/slots/*check*; run
if [ -s "$H/slots/deskcheck1" ] || [ -e "$H/slots/deskcheck1" ]; then pool=yes; else pool=no; fi
if [ $pool = yes ] && [ ! -s "$H/slots/boxcheck1" ] && [ "$(c boxup)" = 0 ] && grep -q 'building on the desktop' "$H/out"; then ok "S6: a desktop run locks deskcheck1 and takes no AWS slot"; else bad "S6 pool" "$(ls -l "$H/slots") out=$(cat "$H/out")"; fi
setup free
( exec 9>>"$H/slots/deskcheck1"; flock 9; sleep 4 ) & dh=$!
sleep 0.5; run; rc=$?; wait $dh
if [ $rc = 0 ] && [ "$(c boxup)" = 1 ] && grep -q "desktop's 1 lock(s) are busy; using the AWS box" "$H/out" && ! grep -q 'building on the desktop' "$H/out"; then ok "S6: the desktop's lock held elsewhere: an AWS slot, the box woken, and no line claims the desktop"; else bad "S6 full" "rc=$rc calls=$(calls) out=$(cat "$H/out")"; fi

# --- the watcher
setup free; FLIP_AFTER=1 FLIP_TO="busy session 3 is a local login" RUN_FOR=3 run; rc=$?
if [ $rc = 0 ] && [ "$(c boxup)" = 1 ] && grep -q 'no longer free mid-run (session 3' "$H/out"; then ok "a login mid-run: the watcher wakes the AWS box once"; else bad "mid-run login" "rc=$rc calls=$(calls) out=$(cat "$H/out")"; fi
# F3: the desktop vanishes mid-run.
setup free; FLIP_AFTER=1 FLIP_TO=asleep RUN_FOR=3 run; rc=$?
if [ $rc = 0 ] && [ "$(c boxup)" = 1 ] && grep -q 'the desktop stopped answering' "$H/out"; then ok "F3: the desktop stops answering mid-run: the watcher wakes the AWS box"; else bad "F3" "rc=$rc calls=$(calls) out=$(cat "$H/out")"; fi
# S5: a failed wake is said, and tried again.
setup free; BOXUP_FAILS=1 FLIP_AFTER=0.5 FLIP_TO="busy session 3" RUN_FOR=3 run
if [ "$(c boxup)" -ge 2 ] && grep -q 'waking the AWS box failed; trying again' "$H/out"; then ok "S5: a failed wake mid-run is reported and tried again ($(c boxup) wakes)"; else bad "S5" "calls=$(calls) out=$(cat "$H/out")"; fi
# The watcher asks at once, not only after its first nap.
setup free; POLL=30 RUN_FOR=1 run
if [ "$(c ask)" -ge 2 ]; then ok "the watcher asks as soon as the command starts"; else bad "first ask" "calls=$(calls)"; fi
# F2/G2: a TERM to the wrapper alone ends it at once (no trap holds it till
# the command ends), and a KILL likewise; either way the watcher stops
# asking within a poll. The pid is read off the holder line ($! of a
# backgrounded function is the subshell, not the wrapper).
for sig in TERM KILL; do
  setup free; rm -f "$H/calls" "$H"/slots/boxcheck* "$H"/slots/deskcheck*
  wenv RUN_FOR=30 "$B" "$W" just check >"$H/out" 2>&1 &
  sleep 2
  wp=$(sed -n 's/^check \([0-9]*\) .*/\1/p' "$H/slots/deskcheck1" "$H/slots/boxcheck1" 2>/dev/null | head -1)
  kill -$sig "$wp"; sleep 1
  gone=no; [ -e "/proc/$wp" ] || gone=yes
  sleep 1.5; n1=$(c ask); sleep 3; n2=$(c ask)
  if [ -n "$wp" ] && [ $gone = yes ] && [ "$n1" = "$n2" ]; then ok "F2/G2: a $sig to the wrapper (pid $wp) ends it within 1 s, and the watcher stops asking ($n1 asks, none after)"; else bad "F2/G2 $sig" "pid '$wp' gone=$gone, asks $n1 -> $n2"; fi
  pkill -f "^$B $H/bin/just" 2>/dev/null; wait 2>/dev/null; true
done
# S3: capturing the output does not wait for the watcher's nap.
setup free; t0=$SECONDS; o=$(POLL=15 wenv "$B" "$W" just check 2>&1); dt=$((SECONDS - t0))
if [ $dt -lt 5 ]; then ok "S3: \$(wrapper ...) returns at once (${dt} s at POLL=15)"; else bad "S3" "took ${dt} s"; fi

setup free; JUST_RC=7 run; rc=$?
if [ $rc = 7 ]; then ok "the command's exit status passes through"; else bad "rc" "rc=$rc"; fi
setup free; run
if grep -q 'BURL_CHECK_JOBS=0' "$H/calls"; then ok "the desktop route still sets BURL_CHECK_JOBS=0 (nothing builds on the laptop)"; else bad "jobs" "calls=$(calls)"; fi
[ -z "$(ls -A "$H/slots" | grep -vE '^(boxcheck[0-9]|deskcheck[0-9]|boxup|desk-noanswer)$')" ] && ok "only the harness's own slot files were touched" || bad "slots" "$(ls "$H/slots")"
exit $failed
