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
mkdir -p "$H/bin" "$H/slots"; touch "$H/key"
B=$(command -v bash)
cat >"$H/bin/ask" <<A
#!$B
echo ask >>"$H/calls"
n=\$(grep -c '^ask' "$H/calls")
s=\$(cat "$H/desk" 2>/dev/null)
case \$s in asleep-then-free) [ "\$n" -gt 2 ] && echo free ;; asleep-then-busy) [ "\$n" -gt 2 ] && echo "busy session 3" ;; asleep) ;; hang) sleep 30 ;; *) echo "\$s" ;; esac
A
printf '#!%s\necho path >>"%s/calls"\n[ -e "%s/path-broken" ] && { echo "Failed to inhibit: Access denied"; exit 1; }\necho "Trusted: 1"\n' "$B" "$H" "$H" >"$H/bin/path"
printf '#!%s\necho wol >>"%s/calls"\n' "$B" "$H" >"$H/bin/wol"
printf '#!%s\necho answers >>"%s/calls"\n[ -e "%s/aws-up" ]\n' "$B" "$H" "$H" >"$H/bin/boxanswers"
printf '#!%s\necho boxup >>"%s/calls"\n[ -n "${BOXUP_FAILS:-}" ] || touch "%s/aws-up"\n' "$B" "$H" "$H" >"$H/bin/boxup"
for c in just nix make; do
  cat >"$H/bin/$c" <<J
#!$B
echo "run $c \$*" >>"$H/calls"
echo "held \$(cd "$H/slots" && grep -l . slot* check* 2>/dev/null | tr "\\n" ,)" >>"$H/calls"
[ -z "\${FLIP_AFTER:-}" ] || { sleep "\$FLIP_AFTER"; echo "\$FLIP_TO" >"$H/desk"; }
sleep "\${RUN_FOR:-0}"
# On the desktop route the watcher asks as soon as the command starts.
# Under load that ask can land after a short command has ended, so wait
# for it, up to 5 s, rather than read its absence as no watcher.
if grep -q 'building on the desktop' "$H/out" 2>/dev/null; then
  for _ in \$(seq 50); do
    sed -n '/^run /,\$p' "$H/calls" | grep -qx ask && break
    sleep 0.1
  done
fi
J
done
chmod +x "$H/bin/"*
P="$H/bin:$(dirname "$(command -v flock)"):$(dirname "$(command -v seq)"):$(dirname "$(command -v sed)"):$(dirname "$(command -v grep)"):$(dirname "$(command -v timeout)")"
wenv() {
  env -i PATH="$P" HOME="$H" BURL_BUILD_KIND="${KIND:-boxcheck}" BURL_SLOT_DIR="$H/slots" BURL_DESK_KEY="${KEY-$H/key}" \
    BURL_DESK_ASK="$H/bin/ask" BURL_DESK_PATH="$H/bin/path" BURL_DESK_WOL="$H/bin/wol" BURL_BOX_ANSWERS="$H/bin/boxanswers" BURL_BOX_UP="$H/bin/boxup" \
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
# The world as the wrapper started from it, leaving held locks alone.
reset() {
  rm -f "$H/aws-up" "$H/path-broken" "$H/calls" "$H/slots/desk-noanswer"
  [ -z "${BROKEN:-}" ] || touch "$H/path-broken"
  [ -z "${CACHED:-}" ] || touch "$H/slots/desk-noanswer"
  # A miss older than the 600-s TTL: the desktop is woken again.
  [ -z "${EXPIRED:-}" ] || touch -d "@$(($(date +%s) - 700))" "$H/slots/desk-noanswer"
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
  # The watcher asks as soon as the command starts: an ask after the run
  # line is the watcher. A flip case reads its mid-run wake instead.
  local watch=n wake
  awk '/^run / { r = 1; next } r && /^ask$/ { f = 1 } END { exit !f }' "$CALLS" && watch=y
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
  local name=$1; shift
  cases=$((cases + 1))
  local desk=$1 up=${2:-}; shift 2
  setup "$desk" "$up"
  # Each lock named in HOLD is held by another process for 6 s, as a
  # neighbouring wrapper would hold it.
  local h
  for h in ${HOLD:-}; do ( exec 9>>"$H/slots/$h"; flock 9; sleep 6 ) & done
  [ -z "${HOLD:-}" ] || sleep 0.3
  local brc prc
  wenv timeout "${TMO:-20}" "$B" "$W" "$@" >"$H/out" 2>&1; brc=$?
  cp "$H/calls" "$H/wcalls" 2>/dev/null || : >"$H/wcalls"
  # Whether the wrapper left a remembered miss behind.
  MISS=n; [ -e "$H/slots/desk-noanswer" ] && MISS=y
  local wcalls; wcalls=$(tr '\n' ';' <"$H/wcalls")
  # The world the plan sees is the one the wrapper STARTED from.
  reset
  local before; before=$(ls "$H/slots" | tr '\n' ' ')
  wenv "$R" plan "${KIND:-boxcheck}" "$@" >"$H/plan" 2>"$H/plan.err"; prc=$?
  local pcalls; pcalls=$(grep -v -e '^ask$' -e '^path$' -e '^answers$' "$H/calls" 2>/dev/null | tr '\n' ';')
  local after; after=$(ls "$H/slots" | tr '\n' ' ')
  # Read the wrapper's tuple with the plan's lines in hand (a waiting
  # wrapper never reaches its command), then the plan's.
  local bt pt
  bt=$(CALLS=$H/wcalls bash_tuple "$brc"); pt=$(plan_tuple "$prc")
  wait 2>/dev/null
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
SLOTS= case_ "an empty BURL_BOX_CHECK_SLOTS is the default, not an error" "busy x" up just check
HOLD="deskcheck1 boxcheck1" SLOTS=1 TMO=3 case_ "desktop free but its lock held, every AWS lock held: waits on AWS" free up just check
KIND=boxbuild case_ "boxbuild nix flake check --: refused" free "" nix flake check -- x
KIND=boxbuild case_ "boxbuild nix develop with no -c: refused" free "" nix develop .#x
KIND=check HOLD=check TMO=3 case_ "a local check, the check lock held: waits" free "" just check
KIND=build HOLD="slot1 slot2 slot3 slot4" TMO=3 case_ "a plain build, every slot held: waits" free "" nix build .#x
KIND=odd case_ "an unknown kind runs as a plain build: slot1 first" free "" nix build .#x

echo "$cases case(s)"
exit $failed
