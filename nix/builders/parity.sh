#!/usr/bin/env bash
# Usage: bash nix/builders/parity.sh <wrapper> <burl-route> <builders.toml>
#
# Plan 1352, slice S1: runs every routing and refusal case against the
# bash wrapper (~/.claude/burl-buildslot.sh, or the snapshot in testdata/)
# and against `burl-route plan`, and requires the two to agree.
#
# The wrapper DOES what it decides, so its decision is read off what it
# did: which stubs it called, what it ran, what it printed and its exit
# status. burl-route only SAYS what it decides, so its decision is read
# off its keyed lines. Each case reduces both to one tuple and compares:
#
#   route   desktop, aws, wait (every aws lock busy) or refuse
#   wol     whether a Wake-on-LAN packet went (or would go) to the desktop
#   wake    whether the AWS box was (or would be) woken before the run
#   watch   whether a desktop watcher ran (or would run)
#   rc      the exit status
#   cmd     the command that ran (or would run), after the rewrites
#
# A case where the desktop must first be woken cannot be decided without
# waking it, so burl-route names both outcomes (if-woken-free: and
# if-no-answer:). The case says which arm its stub plays (ARM), and the
# tuple is read off that arm. Likewise a wake that fails: burl-route says
# what happens if it does (on-wake-fail:), and a case whose stub fails it
# reads that line.
#
# burl-route must also do nothing. After every plan run the harness
# requires that no stub but the read-only ones (ask, path, answers) was
# called: no Wake-on-LAN, no `box up`, no command, no lock file created.
#
# Every side effect is stubbed, as in nix/deskbox/buildslot-desktop-
# harness.sh: its own BURL_SLOT_DIR, never ~/.claude/burl-slots, and a
# PATH of the stub dir plus coreutils, util-linux, sed and grep.
set -uo pipefail
W=${1:?wrapper}; R=${2:?burl-route}; CFG=${3:?builders.toml}
H=$(mktemp -d); trap 'rm -rf "$H"' EXIT
failed=0; cases=0
# STOP_AT_FAIL=1 (mutants.sh, MUTANT-SPEED): stop at the first FAIL, since
# one red is all a mutant needs. Each case checks it before it starts; the
# control never sets it, and runs every case.
stop_at_fail() {
  if [ -n "${STOP_AT_FAIL:-}" ] && [ "$failed" = 1 ]; then
    echo "stopped at the first FAIL (STOP_AT_FAIL), after $cases case(s)"; exit 1
  fi
}
# The locks named in HOLD, each held by another process, as a neighbouring
# wrapper would hold it, until unhold. Each holder ends in sleep itself, so
# killing it lets the lock go at once: a case waits for no hold to run out.
holds=()
hold() {
  local h; holds=()
  for h in ${HOLD:-}; do ( exec 9>>"$H/slots/$h"; flock 9; exec sleep 6 ) & holds+=($!); done
  [ -z "${HOLD:-}" ] || sleep 0.3
}
unhold() { [ ${#holds[@]} = 0 ] || kill "${holds[@]}" 2>/dev/null; wait 2>/dev/null; holds=(); }
mkdir -p "$H/bin" "$H/slots"; touch "$H/key"
B=$(command -v bash)
cat >"$H/bin/ask" <<A
#!$B
echo ask >>"$H/calls"
n=\$(grep -c '^ask' "$H/calls")
s=\$(cat "$H/desk" 2>/dev/null)
case \$s in asleep-then-free) [ "\$n" -gt 2 ] && echo free ;; asleep-then-busy) [ "\$n" -gt 2 ] && echo "busy session 3" ;; asleep) ;; hang) sleep 30 ;; *) echo "\$s" ;; esac
A
# The watcher's renewing ask (DESKSLEEP): it answers exactly as ask does
# and is logged as `hold`, so the watcher is told apart from the route's
# ask. Stubbed like the rest: the live wrapper's default is a real ssh.
sed 's/^echo ask >>/echo hold >>/' "$H/bin/ask" >"$H/bin/hold"
# Nothing may reach a real host: an ssh that is not stubbed (a default the
# harness forgot, as `hold` was) is logged here and fails, and the run
# fails at the end if anything called it.
printf '#!%s\necho "ssh $*" >>"%s/ssh.calls"\nexit 255\n' "$B" "$H" >"$H/bin/ssh"
printf '#!%s\necho path >>"%s/calls"\n[ -e "%s/path-hang" ] && sleep 30\n[ -e "%s/path-broken" ] && { echo "Failed to inhibit: Access denied"; exit 1; }\necho "Trusted: 1"\n' "$B" "$H" "$H" "$H" >"$H/bin/path"
printf '#!%s\necho wol >>"%s/calls"\n' "$B" "$H" >"$H/bin/wol"
printf '#!%s\necho answers >>"%s/calls"\n[ -e "%s/aws-hang" ] && sleep 30\n[ -e "%s/aws-up" ]\n' "$B" "$H" "$H" "$H" >"$H/bin/boxanswers"
printf '#!%s\necho boxup >>"%s/calls"\n[ -n "${BOXUP_FAILS:-}" ] || touch "%s/aws-up"\n' "$B" "$H" "$H" >"$H/bin/boxup"
for c in just nix make; do
  cat >"$H/bin/$c" <<J
#!$B
echo "run $c \$*" >>"$H/calls"
echo "held \$(cd "$H/slots" && grep -l . slot* check* 2>/dev/null | tr "\\n" ,)" >>"$H/calls"
# What the command saw: the exports, and every holder line, with the
# pid, the date and the start time made comparable across two runs.
echo "env BURL_CHECK_JOBS=\${BURL_CHECK_JOBS-unset} NIX_CONFIG=\$(printf %s "\${NIX_CONFIG-unset}" | tr "\\n" "|")" >>"$H/calls"
for f in "$H/slots"/*; do [ -s "\$f" ] || continue; case \$f in */desk-noanswer | */boxup) continue ;; esac
  echo "line \${f##*/}: \$(sed -E 's/^(check )?[0-9]+ /\\1PID /; s/ at [^ ]*: / at DATE: /; s/ start=[0-9]+\$/ start=S/' "\$f")"; done >>"$H/calls"
[ -z "\${FLIP_AFTER:-}" ] || { sleep "\$FLIP_AFTER"; echo "\$FLIP_TO" >"$H/desk"; }
sleep "\${RUN_FOR:-0}"
# On the desktop route the watcher asks as soon as the command starts.
# Under load that ask can land after a short command has ended, so wait
# for it, up to 5 s, rather than read its absence as no watcher.
if grep -q 'building on the desktop' "$H/out" 2>/dev/null; then
  for _ in \$(seq 50); do
    sed -n '/^run /,\$p' "$H/calls" | grep -qx hold && break
    sleep 0.1
  done
fi
J
done
chmod +x "$H/bin/"*
# burl-route run in the wrapper's place: the two-line shim S4a installs.
printf '#!%s\nexec "%s" run "$@"\n' "$B" "$R" >"$H/gowrap"; chmod +x "$H/gowrap"
P="$H/bin:$(dirname "$(command -v flock)"):$(dirname "$(command -v seq)"):$(dirname "$(command -v sed)"):$(dirname "$(command -v grep)"):$(dirname "$(command -v timeout)")"
wenv() {
  env -i PATH="$P" HOME="$H" BURL_BUILD_KIND="${KIND:-boxcheck}" BURL_SLOT_DIR="$H/slots" BURL_DESK_KEY="${KEY-$H/key}" \
    BURL_DESK_ASK="$H/bin/ask" BURL_DESK_HOLD="$H/bin/hold" BURL_DESK_PATH="$H/bin/path" BURL_DESK_WOL="$H/bin/wol" BURL_BOX_ANSWERS="$H/bin/boxanswers" BURL_BOX_UP="$H/bin/boxup" \
    BURL_DESK_WAKE_TIMEOUT="${WAKE:-30}" BURL_DESK_POLL="${POLL:-1}" BURL_DESK_ASK_TIMEOUT="${ASKT:-10}" BURL_BOX_CHECK_SLOTS="${SLOTS-3}" \
    BURL_BUILDERS="$CFG" FLIP_AFTER="${FLIP_AFTER:-}" FLIP_TO="${FLIP_TO:-}" RUN_FOR="${RUN_FOR:-0.5}" BOXUP_FAILS="${BOXUP_FAILS:-}" "$@"
}
c() { grep -c "^$1" "${CALLS:-$H/calls}" 2>/dev/null || true; }
yn() { [ "$1" -gt 0 ] 2>/dev/null && echo y || echo n; }
setup() {
  DESK=$1 UP=${2:-}
  rm -f "$H/slots"/*
  reset
}
# The remembered miss a run left: y, a fresh one (touched this run); s, a
# stale one it left alone; n, none.
missstate() {
  local f=$H/slots/desk-noanswer
  if [ ! -e "$f" ]; then echo n
  elif [ $(($(date +%s) - $(stat -c %Y "$f"))) -lt 300 ]; then echo y
  else echo s; fi
}
# The world as the wrapper started from it, leaving held locks alone.
reset() {
  rm -f "$H/aws-up" "$H/aws-hang" "$H/path-hang" "$H/path-broken" "$H/calls" "$H/slots/desk-noanswer"
  [ -z "${BROKEN:-}" ] || touch "$H/path-broken"
  [ -z "${CACHED:-}" ] || touch "$H/slots/desk-noanswer"
  # A miss older than the 600-s TTL: the desktop is woken again.
  [ -z "${EXPIRED:-}" ] || touch -d "@$(($(date +%s) - 700))" "$H/slots/desk-noanswer"
  # A stale holder line in slot1, from a run long gone, which the next
  # holder must replace rather than append to.
  [ -z "${STALE:-}" ] || echo "999999 build in /gone at 2026-01-01T00:00:00+00:00: old start=1" >"$H/slots/slot1"
  echo "$DESK" >"$H/desk"; [ "$UP" = up ] && touch "$H/aws-up"; return 0
}

# The wrapper's tuple, read off what it did.
bash_tuple() {
  local rc=$1 route=aws ran
  ran=$(sed -n 's/^run //p' "$CALLS" 2>/dev/null | head -1)
  if grep -q 'building on the desktop' "$H/out"; then route=desktop
  elif [ "$rc" = 124 ] && grep -q 'busy.*waiting' "$H/out"; then route=wait; rc=0
  elif [ -z "$ran" ] && [ "$rc" = 2 ]; then route=refuse; fi
  case ${KIND:-boxcheck} in boxcheck | boxbuild) ;; *)
    if [ "$route" = wait ]; then route=laptop:wait,; else route="laptop:$(sed -n "s/^held //p" "$CALLS" | head -1)"; fi ;;
  esac
  [ "$route" = refuse ] && ran=-
  # A waiting wrapper never reaches its command: take the plan's.
  case $route in wait | laptop:wait,) ran=$(sed -n 's/^command: //p' "$H/plan" 2>/dev/null) ;; esac
  # The watcher holds as soon as the command starts: a hold after the run
  # line is the watcher. A flip case reads its mid-run wake instead.
  local watch=n wake
  awk '/^run / { r = 1; next } r && /^hold$/ { f = 1 } END { exit !f }' "$CALLS" && watch=y
  wake=$(yn "$(c boxup)")
  if [ -n "${FLIP_TO:-}" ]; then
    wake=n; grep -q 'no longer free mid-run' "$H/out" && awk '/^run / { r = 1 } r && /^boxup$/ { f = 1 } END { exit !f }' "$CALLS" && wake=y
  fi
  printf 'route=%s wol=%s wake=%s watch=%s miss=%s rc=%s cmd=%s' "$route" "$(yn "$(c wol)")" "$wake" "$watch" "$MISS" "$rc" "${ran:--}"
}

# burl-route's tuple, read off its lines, along the arm the case plays.
plan_tuple() {
  local rc=$1 arm=${ARM:-} f=$H/plan route wol=n wake=n watch=n miss=n cmd
  key() { sed -n "s/^$1: //p" "$f" | sed -n "${2:-1}p"; }
  route=$(key route); cmd=$(key command)
  # A miss is remembered when a wake goes unanswered, and kept while fresh.
  grep -q 'did not answer a wake' "$f" && miss=y
  if [ "${route%% *}" = wake ]; then
    wol=y
    case $arm in
      woken) route=$(key if-woken-free) ;;
      noanswer) route=$(key route 2); [ -n "$(key if-no-answer)" ] && case $(key if-no-answer) in *"is remembered"*) miss=y ;; esac ;;
      busy) route=$(key route 2); [ -n "$(key if-woken-not-free)" ] || route="no-if-woken-not-free-arm" ;;
      *) route="wake-without-an-arm" ;;
    esac
  fi
  case $route in
    laptop\ *)
      local ck lk; ck=$(key check-lock); lk=${route##*lock=}
      if [ "$ck" = wait ] || [ "$lk" = wait ]; then route=laptop:wait,; else route="laptop:$lk,${ck:+$ck,}"; fi ;;
    *lock=wait*) route=wait ;;
    *) route=${route%% *} ;;
  esac
  if [ "$rc" = 2 ]; then route=refuse; cmd=-; fi
  if [ "$route" = aws ] || [ "$route" = wait ]; then
    case $(key fallback-wake) in yes*) wake=y ;; esac
    if [ "$wake" = y ] && [ -n "${BOXUP_FAILS:-}" ] && [ -n "$(key on-wake-fail)" ]; then
      rc=$(key on-wake-fail | sed -n 's/^exit \([0-9]*\).*/\1/p'); route=refuse; cmd=-
    fi
  fi
  [ "$route" = desktop ] && [ -n "$(key watch)" ] && watch=y
  if [ -n "${FLIP_TO:-}" ]; then wake=n; case $(key watch) in *"wakes aws"*) wake=y ;; esac; fi
  printf 'route=%s wol=%s wake=%s watch=%s miss=%s rc=%s cmd=%s' "$route" "$wol" "$wake" "$watch" "$miss" "$rc" "${cmd:--}"
}

# One case: the wrapper, then burl-route on the same world.
case_() {
  stop_at_fail
  local name=$1; shift
  cases=$((cases + 1))
  local desk=$1 up=${2:-}; shift 2
  setup "$desk" "$up"
  # Each lock named in HOLD is held by another process, as a neighbouring
  # wrapper would hold it.
  hold
  local brc prc
  wenv timeout "${TMO:-20}" "$B" "$W" "$@" >"$H/out" 2>&1; brc=$?
  cp "$H/calls" "$H/wcalls" 2>/dev/null || : >"$H/wcalls"
  # Whether the wrapper left a remembered miss behind.
  MISS=$(missstate)
  local wcalls; wcalls=$(tr '\n' ';' <"$H/wcalls")
  # The world the plan sees is the one the wrapper STARTED from.
  reset
  local before; before=$(ls "$H/slots" | tr '\n' ' ')
  wenv "$R" plan "${KIND:-boxcheck}" "$@" >"$H/plan" 2>"$H/plan.err"; prc=$?
  local pcalls; pcalls=$(grep -v -e '^ask$' -e '^path$' -e '^answers$' "$H/calls" 2>/dev/null | tr '\n' ';')
  local after; after=$(ls "$H/slots" | tr '\n' ' ')
  # Read the wrapper's tuple with the plan's lines in hand (a waiting
  # wrapper never reaches its command), then the plan's.
  local bt pt gt grc wmiss
  bt=$(CALLS=$H/wcalls bash_tuple "$brc"); pt=$(plan_tuple "$prc")
  wmiss=$MISS
  unhold
  cp "$H/out" "$H/wout"
  # burl-route run, from the same world the wrapper started from, with
  # the same locks held by the same neighbours.
  reset
  hold
  wenv timeout "${TMO:-20}" "$B" "$H/gowrap" "$@" >"$H/out" 2>&1; grc=$?
  cp "$H/calls" "$H/gcalls" 2>/dev/null || : >"$H/gcalls"
  MISS=$(missstate)
  gt=$(CALLS=$H/gcalls bash_tuple "$grc")
  cp "$H/out" "$H/gout"; cp "$H/wout" "$H/out"; MISS=$wmiss
  unhold
  # The calls each made, but the watcher's holds, whose count follows the
  # clock; and what each printed, with its pids and dates made comparable.
  # A run of asks counts as one: how many 2-s polls fit in a wake wait
  # depends on where the run starts within a second, since the wrapper
  # counts whole seconds ($SECONDS) and burl-route counts real time. Only
  # ask is squeezed: a dropped answers call (the boxup re-ask) must show.
  local wc gc probe=path
  squeeze() { grep -vx hold "$1" | awk '!($0 == "ask" && prev == "ask") { print } { prev = $0 }' | tr '\n' ';'; }
  wc=$(squeeze "$H/wcalls"); gc=$(squeeze "$H/gcalls")
  # burl-route run's one call the wrapper does not make: ROUTEPIN's probe
  # of the builder nix may spill onto, just before the command. On a
  # desktop route that is the AWS box (answers); otherwise the desktop
  # (path). It must be there whenever the command ran, and is then set
  # aside, so the rest compares exactly.
  # Box kinds only: a local build or check runs as the wrapper's does.
  case $bt in route=desktop*) probe=answers ;; esac
  if grep -q '^run ' "$H/wcalls" && { [ "${KIND:-boxcheck}" = boxcheck ] || [ "${KIND:-boxcheck}" = boxbuild ]; }; then
    case $gc in
      *"$probe;run "*) gc=${gc/$probe;run /run } ;;
      *) gc="NO SPILL PROBE ($probe) BEFORE THE COMMAND: $gc" ;;
    esac
  fi
  # The stall watchdog's "on" line is burl-route run's own: the wrapper has
  # no watchdog, so the line is set aside, as the spill probe above is.
  # WAKEWAIT AC 3 words a missed wake honestly (the wrapper says "did not
  # answer within N s of a Wake-on-LAN packet"), so those two messages are
  # set back to the wrapper's words here; everything else must match.
  norm() { sed -E 's/the desktop was suspended and did not answer a build path within ([0-9]+) s after a wake; using/the desktop did not answer within \1 s of a Wake-on-LAN packet; using/; s/the desktop was suspended and did not answer a build path within [0-9]+ s after a wake ([0-9]+) min ago \(a slow wake\); not woken again for [0-9]+ s; using/the desktop did not answer a wake \1 min ago; using/' "$1" | sed -E '/^burl-buildslot: stall watchdog on: /d; s/^(  [a-z0-9]+: (check )?)[0-9]+ /\1PID /; s/ at [^ ]*: / at DATE: /; s/ start=[0-9]+/ start=S/'; }
  if [ "$bt" != "$gt" ] || [ "$wc" != "$gc" ] || [ "$(norm "$H/wout")" != "$(norm "$H/gout")" ]; then
    echo "FAIL: $name: burl-route run differs from the wrapper"
    echo "  wrapper:        $bt"; echo "  burl-route run: $gt"
    [ "$wc" = "$gc" ] || { echo "  wrapper calls:  $wc"; echo "  run calls:      $gc"; }
    diff <(norm "$H/wout") <(norm "$H/gout") | sed 's/^/    /'
    failed=1
  fi
  if [ -n "$pcalls" ] || [ "$before" != "$after" ]; then
    echo "FAIL: $name: burl-route acted: calls '$pcalls', slots '$before' -> '$after'"; failed=1
  elif [ "$bt" = "$pt" ]; then
    echo "ok: $name: $bt"
  else
    echo "FAIL: $name"; echo "  bash:       $bt  (calls $wcalls)"; echo "  burl-route: $pt"
    sed 's/^/    /' "$H/plan" "$H/plan.err"; sed 's/^/    wrapper: /' "$H/out"; failed=1
  fi
}

# --- the preference order and the login gate
case_ "desktop free: it builds there (preference order)" free "" just check
case_ "Paul logged in, AWS down: AWS woken (login gate)" "busy session 3 is a local login (Class=user, Remote=no, State=active)" "" just check
case_ "Paul logged in, AWS up: AWS, no wake" "busy session 3" up just check
case_ "an answer that is neither free nor busy: AWS" "maybe" up just check
# --- waking the desktop
ARM=woken case_ "asleep, then answers free: one WoL, the desktop" asleep-then-free "" just check
ARM=noanswer WAKE=3 case_ "asleep for good: one WoL, then AWS" asleep "" just check
CACHED=1 WAKE=3 case_ "a remembered miss: no WoL, AWS" asleep "" just check
ARM=noanswer ASKT=1 WAKE=2 case_ "a hung ask is cut off: WoL, then AWS" hang "" just check
KEY=/nonexistent case_ "no builder key: never asked, AWS" free "" just check
# --- a down builder is refused, never built here
BOXUP_FAILS=1 case_ "logged in, AWS will not wake: exit 2, nothing run" "busy session 3" "" just check
BOXUP_FAILS=1 KIND=boxbuild case_ "boxbuild, logged in, AWS will not wake: exit 2" "busy session 3" "" nix build .#x
# --- the build path and the locks
BROKEN=1 case_ "free, but the build path fails: AWS" free "" just check
HOLD=deskcheck1 case_ "the desktop's lock held: AWS, never waited for" free "" just check
HOLD=boxcheck1 SLOTS=1 case_ "every AWS lock held, desktop free: the desktop at once" free "" just check
HOLD=boxcheck1 SLOTS=1 TMO=3 case_ "every AWS lock held, logged in: waits" "busy session 3" up just check
# --- finish-then-AWS: the watcher
FLIP_AFTER=0.5 FLIP_TO="busy session 3" RUN_FOR=2 case_ "a login mid-run: the watcher (finish there, then AWS)" free "" just check
# --- command shapes
KIND=boxbuild case_ "boxbuild nix build: --max-jobs 0 appended" free "" nix build .#checks.x86_64-linux.burl-lint
KIND=boxbuild case_ "boxbuild nix build -Lj2: --max-jobs 0 last" free "" nix build -Lj2 .#x
KIND=boxbuild case_ "boxbuild nix flake check" "busy x" up nix flake check
KIND=boxbuild case_ "boxbuild just check: unchanged" free "" just check backend
KIND=boxbuild case_ "boxbuild nix develop -c just check: flag before -c" free "" nix develop -j4 -c just check
KIND=boxbuild case_ "boxbuild nix develop --command just check" free "" nix develop .#x --command just check ui
KIND=boxbuild case_ "boxbuild -- after the develop -c is just's" free "" nix develop -c just check -- x
KIND=boxbuild case_ "boxbuild nix build --: refused" free "" nix build -- .#x
KIND=boxbuild case_ "boxbuild nix develop -- -c: refused" free "" nix develop -- -c just check
KIND=boxbuild case_ "boxbuild first -c is not just check: refused" free "" nix develop -c make check -c just check
KIND=boxbuild case_ "boxbuild make: refused" free "" make check
case_ "boxcheck has no shape rule: make runs" free "" make check
# --- the laptop's own pools
KIND=build case_ "a plain build: slot1 first" free "" nix build .#x
KIND=build HOLD=slot1 case_ "a plain build, slot1 held: slot2" free "" nix build .#x
KIND=check case_ "a local check: the check lock, then the slots in reverse" free "" just check
KIND=check HOLD=slot4 case_ "a local check, slot4 held: slot3" free "" just check
# --- added after burl-support's break pass (F3, G2, G3)
ARM=busy WAKE=10 case_ "asleep, then answers busy: one WoL, AWS, no miss remembered" asleep-then-busy "" just check
EXPIRED=1 ARM=noanswer WAKE=2 case_ "a miss past its TTL: the desktop is woken again" asleep "" just check
# --- added in S4a, for burl-route run's rules
EXPIRED=1 case_ "a stale miss, then a busy answer: the miss is cleared" "busy session 3" up just check
KIND=build STALE=1 case_ "a stale holder line in slot1 is replaced, not appended to" free "" nix build .#x
SLOTS= case_ "an empty BURL_BOX_CHECK_SLOTS is the default, not an error" "busy x" up just check
HOLD="deskcheck1 boxcheck1" SLOTS=1 TMO=3 case_ "desktop free but its lock held, every AWS lock held: waits on AWS" free up just check
KIND=boxbuild case_ "boxbuild nix flake check --: refused" free "" nix flake check -- x
KIND=boxbuild case_ "boxbuild nix develop with no -c: refused" free "" nix develop .#x
KIND=check HOLD=check TMO=3 case_ "a local check, the check lock held: waits" free "" just check
KIND=build HOLD="slot1 slot2 slot3 slot4" TMO=3 case_ "a plain build, every slot held: waits" free "" nix build .#x
KIND=odd case_ "an unknown kind runs as a plain build: slot1 first" free "" nix build .#x

# --- ROUTEPIN's fail-fast (S4a), burl-route run alone: the wrapper has no
# such probe. A builder that accepts and then says nothing (wedged) is a
# stub that sleeps 30 s. <name> <want rc> <max s> <want in stderr, or ->
# <desk> <up>, then the command.
failfast() {
  stop_at_fail
  local name=$1 want=$2 max=$3 msg=$4 desk=$5 up=$6; shift 6
  cases=$((cases + 1))
  setup "$desk" "$up"
  [ -z "${AWSHANG:-}" ] || touch "$H/aws-hang"
  [ -z "${PATHHANG:-}" ] || touch "$H/path-hang"
  local t0=$SECONDS rc took ran
  wenv timeout 60 "$B" "$H/gowrap" "$@" >"$H/out" 2>&1; rc=$?
  took=$((SECONDS - t0)); ran=$(grep -c '^run ' "$H/calls" 2>/dev/null || true)
  wait 2>/dev/null
  if [ "$rc" != "$want" ] || [ "$took" -gt "$max" ] || { [ "$msg" != - ] && ! grep -qF "$msg" "$H/out"; } || { [ "$want" = 2 ] && [ "$ran" != 0 ]; }; then
    echo "FAIL: failfast: $name: rc $rc (want $want) in $took s (max $max), command ran $ran time(s)"; sed 's/^/    /' "$H/out"; failed=1
  else
    echo "ok: failfast: $name: rc $rc in $took s"
  fi
}
AWSHANG=1 failfast "desktop route, the AWS box wedged: refused, naming it" 2 15 "aws did not answer within 10 s" free "" just check
PATHHANG=1 failfast "AWS route, the desktop wedged at its build path: refused, naming it" 2 15 "desktop did not answer within 10 s" "busy session 3" up just check
failfast "desktop route, the AWS box stopped (fails at once): runs" 0 10 - free "" just check
AWSHANG=1 failfast "AWS route, the AWS box itself wedged: refused, not hung" 2 40 "the build box does not answer" "busy session 3" "" just check

# --- SLOTBUDGET and SLOTPLAN (plan 281): burl-route run and plan, which
# must agree. The wrapper has no budget. The example's desktop budget,
# uncommented (an 8 GiB floor, 4 GiB per build, a load ceiling of 24),
# reads a stat file each case writes.
# <name> <want: desktop or aws> <free GiB, or - for no file> <load1> <age s>
# [text the run must print]
sed -e 's/^# \(mem_floor_gib = 8\)$/\1/; s/^# \(mem_per_build_gib = 4\)$/\1/; s/^# \(load_ceiling = 24\)$/\1/' \
  -e "s|^stat_file = \".*/deskbox-stream/stat.json\"\$|stat_file = \"$H/deskstat.json\"|" "$CFG" >"$H/budget.toml"
if [ "$(grep -cE '^(mem_floor_gib = 8|mem_per_build_gib = 4|load_ceiling = 24|stat_file = "'"$H"'/deskstat.json")$' "$H/budget.toml")" != 4 ]; then
  echo "FAIL: budget: the example's desktop budget or stat_file was not found to switch on"; failed=1
fi
budget() {
  stop_at_fail
  local name=$1 want=$2 free=$3 load=$4 age=$5 msg=${6:-} rc got=aws
  cases=$((cases + 1))
  setup free up
  rm -f "$H/deskstat.json"
  if [ "$free" != - ]; then
    printf '{"payload":{"load1":%s,"mem_available_kb":%d,"mem_total_kb":49283072},"timestamp":"%s"}\n' \
      "$load" "$((free * 1048576))" "$(date -u -d "@$(($(date +%s) - age))" +%Y-%m-%dT%H:%M:%SZ)" >"$H/deskstat.json"
  fi
  CFG=$H/budget.toml wenv timeout 20 "$B" "$H/gowrap" just check >"$H/out" 2>&1; rc=$?
  grep -q 'building on the desktop' "$H/out" && got=desktop
  # SLOTPLAN: burl-route plan reads the same budget and names the same
  # builder, with its budget: line.
  local prc pt
  CFG=$H/budget.toml wenv "$R" plan boxcheck just check >"$H/plan" 2>"$H/plan.err"; prc=$?
  pt=$(plan_tuple "$prc" | sed -n 's/^route=\([^ ]*\) .*/\1/p')
  if [ "$rc" != 0 ] || [ "$got" != "$want" ] || ! grep -q '^run just check' "$H/calls" 2>/dev/null || { [ -n "$msg" ] && ! grep -qF "$msg" "$H/out"; }; then
    echo "FAIL: budget: $name: rc $rc, route $got (want $want)"; sed 's/^/    /' "$H/out"; failed=1
  elif [ "$pt" != "$got" ] || ! grep -q '^budget: desktop: ' "$H/plan"; then
    echo "FAIL: budget: $name: burl-route plan says $pt, run $got"; sed 's/^/    /' "$H/plan" "$H/plan.err"; failed=1
  else
    echo "ok: budget: $name: $got, and plan agrees"
  fi
}
budget "fresh, a build would leave 7 GiB of 11: the AWS box" aws 11 2 5 "the desktop has 11.0 GiB free"
budget "fresh, 30 GiB free: the desktop" desktop 30 2 5
budget "fresh, load 30 over the ceiling of 24: the AWS box" aws 30 30 5 "the desktop's load is 30.0, over its ceiling of 24"
budget "stale, 1 GiB free 120 s ago: skipped, the desktop" desktop 1 80 120
budget "no stat file: skipped, the desktop" desktop - 0 0

if [ -s "$H/ssh.calls" ]; then
  echo "FAIL: a real ssh was reached (an unstubbed default): $(head -3 "$H/ssh.calls" | tr '\n' ';')"; failed=1
fi
echo "$cases case(s)"
exit $failed
