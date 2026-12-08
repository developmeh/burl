#!/usr/bin/env bash
# deskbox-spec.sh DESKBOX_SH: the desktop builder's gate, ask and idle
# modes, run off the desktop (checks.burl-deskbox). loginctl,
# systemd-inhibit, nix-daemon and the suspend are all stubs that record
# their calls, so this decides what deskbox.sh would do and does none of
# it. Nothing here can suspend, inhibit or start a daemon on the machine
# running it. Exits 1 if any case goes wrong, naming it.
set -uo pipefail
deskbox_sh="$1"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
failed=0
ok() { echo "ok: $1"; }
bad() { echo "FAIL: $1: $2"; failed=1; }

# A fake loginctl. $work/sessions holds one "id class remote state" line
# per session. LOGINCTL_FAIL=list or =show makes that call fail, and
# LOGINCTL_DROP=<field> leaves a field out of show-session.
cat >"$work/loginctl" <<'EOF'
#!/usr/bin/env bash
w=$(dirname "$0")
echo "loginctl $*" >>"$w/calls"
case $1 in
  list-sessions)
    [ "${LOGINCTL_FAIL:-}" = list ] && exit 1
    # LOGINCTL_VANISH=<id>: that session is listed by the first list call
    # only, and its show-session fails, as one that closed in between.
    # LOGINCTL_RELIST_FAIL makes every list after the first fail.
    n=$(grep -c '^loginctl list-sessions' "$w/calls")
    [ "$n" -gt 1 ] && [ -n "${LOGINCTL_RELIST_FAIL:-}" ] && exit 1
    awk -v v="${LOGINCTL_VANISH:-}" -v n="$n" 'NF && !(n > 1 && $1 == v) { print "  " $1 " 1000 user seat0 tty2 active no -" }' "$w/sessions" ;;
  show-session)
    [ "${LOGINCTL_FAIL:-}" = show ] && exit 1
    [ -n "${LOGINCTL_VANISH:-}" ] && [ "$2" = "$LOGINCTL_VANISH" ] && exit 1
    line=$(awk -v id="$2" '$1 == id' "$w/sessions")
    [ -n "$line" ] || exit 1
    set -- $line
    [ "${LOGINCTL_DROP:-}" = Class ] || echo "Class=$2"
    [ "${LOGINCTL_DROP:-}" = Remote ] || echo "Remote=$3"
    [ "${LOGINCTL_DROP:-}" = State ] || echo "State=$4"
    # A fifth column is the login time, printed as logind spells it.
    [ -z "${5:-}" ] || echo "Timestamp=$(date -d "@$5" '+%a %Y-%m-%d %H:%M:%S %Z')" ;;
  *) exit 1 ;;
esac
EOF
# A fake systemd-inhibit: records its arguments and runs the command after
# its options, unless INHIBIT_DENY is set, when it refuses the way logind
# does from an ssh session with no polkit rule.
cat >"$work/inhibit" <<'EOF'
#!/usr/bin/env bash
w=$(dirname "$0")
echo "inhibit $*" >>"$w/calls"
if [ -n "${INHIBIT_DENY:-}" ]; then echo "Failed to inhibit: Access denied" >&2; exit 1; fi
while [ $# -gt 0 ]; do case $1 in --*) shift ;; *) break ;; esac; done
exec "$@"
EOF
printf '#!/usr/bin/env bash\necho "daemon $*" >>"%s"\necho daemon-ran\n' "$work/calls" >"$work/daemon"
printf '#!/usr/bin/env bash\necho suspend >>"%s"\nexit ${SUSPEND_RC:-0}\n' "$work/calls" >"$work/suspend"
printf '#!/usr/bin/env bash\necho poweroff >>"%s"\nexit ${POWEROFF_RC:-0}\n' "$work/calls" >"$work/poweroff"
printf '#!/usr/bin/env bash\ncat "%s" 2>/dev/null\n' "$work/inhibitors" >"$work/inhibit-list"
# A fake system nix for limits (SSHNG-LIMITS): records its arguments and
# the config-bearing environment it got, and answers `config show` from
# the files nix-max-jobs and nix-cores beside it (8 and 0 when absent): it
# runs under the empty environment limits gives it, so no variable
# reaches it. A file nix-fail makes every read fail.
cat >"$work/nix" <<'EOF'
#!/usr/bin/env bash
# It runs under an empty environment, so builtins only.
w=${0%/*}
echo "nix $* (NIX_CONFIG=${NIX_CONFIG-unset} NIX_USER_CONF_FILES=${NIX_USER_CONF_FILES-unset} HOME=${HOME-unset})" >>"$w/calls"
if [ -e "$w/nix-fail" ]; then echo "error: could not find setting '${*: -1}'" >&2; exit 1; fi
case "${*: -1}" in
  max-jobs) if [ -e "$w/nix-max-jobs" ]; then echo "$(<"$w/nix-max-jobs")"; else echo 8; fi ;;
  cores) if [ -e "$w/nix-cores" ]; then echo "$(<"$w/nix-cores")"; else echo 0; fi ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$work/loginctl" "$work/inhibit" "$work/daemon" "$work/suspend" "$work/poweroff" "$work/inhibit-list" "$work/nix"
# The nix sandbox has no /usr/bin/env: each stub runs the bash running this.
stub_bash=$(command -v bash)
fix_shebang() { sed -i "1s|^#!/usr/bin/env bash\$|#!$stub_bash|" "$@"; }
fix_shebang "$work/loginctl" "$work/inhibit" "$work/daemon" "$work/suspend" "$work/poweroff" "$work/inhibit-list" "$work/nix"

# The sessions measured on the desktop, 2026-11-16.
greeter="25 greeter no active"
my_ssh="28 user yes active"
paul_x11="3 user no active"
paul_locked="3 user no online"
paul_tty="7 user no active"
paul_closing="3 user no closing"

fresh() {
  rm -rf "$work/calls" "$work/state" "$work/builds" "$work/inhibitors" "$work/out" "$work/lease" "$work/nix-max-jobs" "$work/nix-cores" "$work/nix-fail"
  mkdir -p "$work/builds"
  printf '%s\n' "$@" >"$work/sessions"
}
run() { # mode-arg-or-empty: runs deskbox.sh with every input stubbed
  env LOGINCTL="$work/loginctl" NIX_DAEMON="$work/daemon" INHIBIT="$work/inhibit" \
    INHIBIT_LIST="$work/inhibit-list" SUSPEND="$work/suspend" POWEROFF="$work/poweroff" \
    BUILDS_DIR="$work/builds" IDLE_STATE="$work/state" IDLE_MINUTES=30 \
    LEASE_FILE="${LEASE_FILE:-$work/lease}" \
    NIX="$work/nix" \
    bash "$deskbox_sh" "$@" >"$work/stdout" 2>"$work/stderr"
  local rc=$?
  # The cases read both streams as one ($work/out). They stay apart in
  # stdout and stderr because the channel matters: in gate mode stdout is
  # the ssh-ng protocol to the laptop's nix daemon, and a message written
  # there corrupts it (burl-support, on S2).
  cat "$work/stdout" "$work/stderr" >"$work/out"
  # DESKBOX_SPEC_TRANSCRIPT: append every run's arguments, exit status,
  # each stream and stub calls to that file, with this run's scratch dir
  # written as WORK, so nix/builders/boxd-parity.sh can compare deskbox.sh
  # with burl-boxd byte for byte (plan 1352, S2).
  if [ -n "${DESKBOX_SPEC_TRANSCRIPT:-}" ]; then
    {
      echo "== run $* (ssh: ${SSH_ORIGINAL_COMMAND-unset}) rc=$rc"
      echo "-- stdout"
      sed "s|$work|WORK|g" "$work/stdout"
      echo "-- stderr"
      sed "s|$work|WORK|g" "$work/stderr"
      echo "-- calls"
      sed "s|$work|WORK|g" "$work/calls" 2>/dev/null
      # The wrapper lease, as this run left it (plan 281, DESKSLEEP).
      echo "-- lease"
      [ ! -e "$work/lease" ] || [ -L "$work/lease" ] || [ ! -f "$work/lease" ] || cat "$work/lease"
      # The idle tick count, as this run left it (plan 1352, S3).
      echo "-- state"
      cat "$work/state" 2>/dev/null
    } >>"$DESKBOX_SPEC_TRANSCRIPT"
  fi
  return $rc
}
called() { grep -q "^$1" "$work/calls" 2>/dev/null; }

# --- ask and gate: who counts as logged in -------------------------------
check_free() { # name, sessions...
  local name=$1; shift
  fresh "$@"
  run ask
  if [ "$(cat "$work/out")" = free ]; then ok "ask: $name is free"; else bad "ask: $name" "expected free, got: $(cat "$work/out")"; fi
  fresh "$@"
  run gate; rc=$?
  if [ $rc -eq 0 ] && called daemon && grep -q -- '^inhibit --what=sleep --mode=block' "$work/calls" \
    && grep -q -- '^inhibit --what=idle --mode=block' "$work/calls" && ! grep -q -- '--what=sleep:idle' "$work/calls"; then
    ok "gate: $name runs the daemon under two block inhibitors, sleep and idle"
  else
    bad "gate: $name" "rc=$rc, calls: $(tr '\n' ';' <"$work/calls" 2>/dev/null)"
  fi
}
check_busy() { # name, sessions...
  local name=$1; shift
  fresh "$@"
  run ask
  case $(cat "$work/out") in busy*) ok "ask: $name is busy" ;; *) bad "ask: $name" "expected busy, got: $(cat "$work/out")" ;; esac
  fresh "$@"
  run gate; rc=$?
  if [ $rc -eq 1 ] && ! called daemon && ! called inhibit && grep -q 'refusing a build' "$work/out"; then
    ok "gate: $name is refused, and nothing ran"
  else
    bad "gate: $name" "rc=$rc, calls: $(tr '\n' ';' <"$work/calls" 2>/dev/null), out: $(cat "$work/out")"
  fi
}

check_free "the greeter and the builder's own ssh (Paul logged out)" "$greeter" "$my_ssh"
check_free "no sessions at all" ""
check_busy "Paul's x11 session" "$paul_x11" "$my_ssh"
check_busy "a locked screen (State=online)" "$greeter" "$paul_locked" "$my_ssh"
check_busy "a local text console" "$paul_tty"
check_free "a local session that is closing" "$paul_closing" "$my_ssh"

# The fixture fired: the free cases above read each session's fields.
fresh "$greeter" "$my_ssh"; run ask
if [ "$(grep -c '^loginctl show-session' "$work/calls")" = 2 ]; then ok "ask reads every listed session"; else bad "ask reads every listed session" "calls: $(tr '\n' ';' <"$work/calls")"; fi

# --- the refusal's hold after a fresh login -------------------------------
printf '#!/usr/bin/env bash\necho "sleep $*" >>"%s"\n' "$work/calls" >"$work/sleep"
chmod +x "$work/sleep"; fix_shebang "$work/sleep"
t0=1794880000
hold_case() { # name, seconds since the login (or - for no Timestamp), expected sleep or -
  local s=$2
  if [ "$s" = - ]; then fresh "3 user no active" "$my_ssh"; else fresh "3 user no active $((t0 - s))" "$my_ssh"; fi
  DESK_NOW=$t0 SLEEP="$work/sleep" run gate; rc=$?
  local got; got=$(sed -n 's/^sleep //p' "$work/calls" 2>/dev/null); got=${got:--}
  if [ $rc -eq 1 ] && [ "$got" = "$3" ] && ! called daemon && grep -q 'refusing a build' "$work/out"; then
    ok "gate hold: $1"
  else
    bad "gate hold: $1" "rc=$rc sleep=$got (want $3), calls: $(tr '\n' ';' <"$work/calls")"
  fi
}
hold_case "a login 5 s ago holds the refusal 55 s, then refuses, and runs nothing" 5 55
hold_case "a login 59 s ago holds 1 s" 59 1
hold_case "a login 60 s ago is refused at once" 60 -
hold_case "a login an hour ago is refused at once" 3600 -
hold_case "a login with no readable time is refused at once" - -
# FUTUREHOLD (plan 1352): a login stamped 30 s in the future counts as
# just now, so the hold is HOLD_SECONDS, never more.
hold_case "a login stamped 30 s in the future holds 60 s, no more" -30 60
# The newest of two logins sets the hold.
fresh "3 user no active $((t0 - 3600))" "7 user no active $((t0 - 10))"
DESK_NOW=$t0 SLEEP="$work/sleep" run gate
if [ "$(sed -n 's/^sleep //p' "$work/calls")" = 50 ]; then ok "gate hold: the newest of two logins sets the hold"; else bad "gate hold: two logins" "calls: $(tr '\n' ';' <"$work/calls")"; fi

# --- fails closed ---------------------------------------------------------
fresh "$greeter"; LOGINCTL_FAIL=list run ask
case $(cat "$work/out") in busy*) ok "a failing list-sessions counts as logged in" ;; *) bad "a failing list-sessions" "got: $(cat "$work/out")" ;; esac
fresh "$greeter"; LOGINCTL_FAIL=show run ask
case $(cat "$work/out") in busy*) ok "a failing show-session counts as logged in" ;; *) bad "a failing show-session" "got: $(cat "$work/out")" ;; esac
# A session that closes between the list and the read is gone, not a login
# (the 2026-11-16 measurement was stopped by exactly this).
fresh "$greeter" "$my_ssh" "64 user yes active"; LOGINCTL_VANISH=64 run ask
if [ "$(cat "$work/out")" = free ]; then ok "a session that closes between the list and the read is skipped (free)"; else bad "vanished session" "got: $(cat "$work/out")"; fi
fresh "$greeter" "$my_ssh" "64 user yes active"; LOGINCTL_VANISH=64 LOGINCTL_RELIST_FAIL=1 run ask
case $(cat "$work/out") in busy*) ok "a vanished session whose re-list fails counts as logged in" ;; *) bad "vanish, relist fails" "got: $(cat "$work/out")" ;; esac
for f in Class Remote State; do
  fresh "$greeter"; LOGINCTL_DROP=$f run ask
  case $(cat "$work/out") in busy*) ok "a session with no $f counts as logged in" ;; *) bad "no $f" "got: $(cat "$work/out")" ;; esac
done
fresh "$greeter" "$my_ssh"; INHIBIT_DENY=1 run gate; rc=$?
if [ $rc -ne 0 ] && called inhibit && ! called daemon; then ok "gate: an inhibitor polkit refuses means no daemon (fails closed)"; else bad "gate: inhibitor refused" "rc=$rc, calls: $(tr '\n' ';' <"$work/calls")"; fi

# --- forced-command routing ----------------------------------------------
route() { # name, SSH_ORIGINAL_COMMAND, expected rc, expected call or -
  fresh "$greeter"
  SSH_ORIGINAL_COMMAND="$2" run; rc=$?
  local ran=yes
  if [ "$4" = - ]; then called daemon && ran=no; else called "$4" || ran=no; fi
  if [ "$rc" = "$3" ] && [ $ran = yes ]; then
    ok "forced command: $1"
  else
    bad "forced command: $1" "rc=$rc (want $3), calls: $(tr '\n' ';' <"$work/calls" 2>/dev/null), out: $(cat "$work/out")"
  fi
}
route "nix-daemon --stdio runs the gate" "nix-daemon --stdio" 0 daemon
route "a full nix-daemon path runs the gate" "/nix/var/nix/profiles/default/bin/nix-daemon --stdio" 0 daemon
route "ask prints the answer" "ask" 0 -
route "an interactive login is refused" "" 2 -
route "any other command is refused" "bash -c id" 2 -
route "a command after nix-daemon's is refused" "nix-daemon --stdio; id" 2 -
route "a command after a full nix-daemon path is refused" "/nix/var/nix/profiles/default/bin/nix-daemon --stdio; id" 2 -

# --- the wrapper lease: what ask and hold write (plan 281, BUG DESKSLEEP) --
fresh "$greeter" "$my_ssh"; DESK_NOW=$t0 run ask; rc=$?
if [ $rc -eq 0 ] && [ "$(cat "$work/out")" = free ] && [ ! -e "$work/lease" ]; then
  ok "lease: a free ask writes no lease (ask stays side-effect free)"
else
  bad "lease: free ask" "rc=$rc out=$(cat "$work/out") lease=$(cat "$work/lease" 2>&1)"
fi
fresh "$greeter" "$my_ssh"; DESK_NOW=$t0 run hold; rc=$?
if [ $rc -eq 0 ] && [ "$(cat "$work/out")" = free ] && [ "$(cat "$work/lease" 2>/dev/null)" = "$t0" ] \
  && [ -z "$(find "$work" -maxdepth 1 -name 'lease.tmp.*')" ]; then
  ok "lease: a free hold writes the time to the lease and prints only free"
else
  bad "lease: free hold" "rc=$rc out=$(cat "$work/out") lease=$(cat "$work/lease" 2>&1)"
fi
fresh "$paul_x11" "$my_ssh"; DESK_NOW=$t0 run hold; held=$(cat "$work/out")
fresh "$paul_x11" "$my_ssh"; DESK_NOW=$t0 run ask
if [ ! -e "$work/lease" ] && [ "$held" = "$(cat "$work/out")" ] && [ -n "$held" ]; then
  ok "lease: a busy hold writes no lease and answers byte for byte as ask"
else
  bad "lease: busy hold" "hold='$held' ask='$(cat "$work/out")' lease=$(cat "$work/lease" 2>&1)"
fi
fresh "$greeter"; : >"$work/notadir"; DESK_NOW=$t0 LEASE_FILE="$work/notadir/lease" run hold; rc=$?
if [ $rc -eq 0 ] && [ "$(cat "$work/out")" = free ]; then ok "lease: a lease that cannot be written leaves hold's answer free"; else bad "lease: unwritable" "rc=$rc out=$(cat "$work/out")"; fi
rm -f "$work/notadir"
fresh "$greeter"; DESK_NOW=$t0 SSH_ORIGINAL_COMMAND=hold run; rc=$?
if [ $rc -eq 0 ] && [ "$(cat "$work/out")" = free ] && [ "$(cat "$work/lease" 2>/dev/null)" = "$t0" ] && ! called daemon; then
  ok "forced command: hold answers and renews the lease, and runs nothing"
else
  bad "forced command: hold" "rc=$rc out=$(cat "$work/out") lease=$(cat "$work/lease" 2>&1)"
fi
fresh "$greeter"; DESK_NOW=$t0 SSH_ORIGINAL_COMMAND="hold; id" run; rc=$?
if [ $rc -eq 2 ] && [ ! -e "$work/lease" ]; then ok "forced command: a command after hold is refused"; else bad "forced command: hold; id" "rc=$rc"; fi

# --- limits: the daemon's own max-jobs and cores (plan 281, SSHNG-LIMITS) --
# An ssh-ng store forwards no client setting, so `just check` asks the
# builder what it builds with. The verb is read-only and takes no
# argument: it reads nix's settings from the system nix.conf alone, as the
# daemon does, writes nothing, and never renews the lease (a caller that
# renewed it would keep the desktop awake). The same burl-boxd runs on the
# AWS box for idle-poweroff and stat only; that box's builder key has no
# forced command, so this routing widens nothing there.
only_nix_called() { [ -s "$work/calls" ] && ! grep -qv '^nix ' "$work/calls"; }
fresh "$paul_x11"; NIX_CONFIG="max-jobs = 99" SSH_ORIGINAL_COMMAND=limits run; rc=$?
if [ $rc -eq 0 ] && [ "$(cat "$work/stdout")" = "max-jobs 8 cores 0" ] && [ ! -s "$work/stderr" ] \
  && [ ! -e "$work/lease" ] && only_nix_called; then
  ok "forced command: limits prints the daemon's max-jobs and cores, logged in or not, and runs and writes nothing else"
else
  bad "forced command: limits" "rc=$rc out=$(cat "$work/out") lease=$(cat "$work/lease" 2>&1) calls: $(tr '\n' ';' <"$work/calls" 2>/dev/null)"
fi
if [ "$(grep -c 'config show' "$work/calls")" = 2 ] \
  && [ "$(grep -c '(NIX_CONFIG=unset NIX_USER_CONF_FILES=/dev/null HOME=unset)$' "$work/calls")" = 2 ]; then
  ok "limits: reads the system nix.conf only (no NIX_CONFIG, no user config, no HOME)"
else
  bad "limits: environment" "calls: $(tr '\n' ';' <"$work/calls")"
fi
fresh "$greeter"; echo 14 >"$work/nix-max-jobs"; echo 4 >"$work/nix-cores"; run limits; rc=$?
if [ $rc -eq 0 ] && [ "$(cat "$work/stdout")" = "max-jobs 14 cores 4" ] && [ ! -e "$work/lease" ]; then
  ok "limits: as a mode, prints what nix reads"
else
  bad "limits: mode" "rc=$rc out=$(cat "$work/out")"
fi
fresh "$greeter"; : >"$work/nix-fail"; run limits; rc=$?
if [ $rc -eq 1 ] && [ ! -s "$work/stdout" ] && grep -q '^burl-deskbox: limits: ' "$work/stderr" && [ ! -e "$work/lease" ]; then
  ok "limits: a nix that cannot read the setting fails, printing nothing on stdout"
else
  bad "limits: nix fails" "rc=$rc out=$(cat "$work/out")"
fi
fresh "$greeter"; echo some >"$work/nix-cores"; run limits; rc=$?
if [ $rc -eq 1 ] && [ ! -s "$work/stdout" ] && grep -q '^burl-deskbox: limits: ' "$work/stderr"; then
  ok "limits: an answer that is not a number fails, printing nothing on stdout"
else
  bad "limits: not a number" "rc=$rc out=$(cat "$work/out")"
fi
for c in "limits x" "limits --all" "limits; id" "limits && id" "LIMITS" "limit" "nix config show max-jobs"; do
  fresh "$greeter"; SSH_ORIGINAL_COMMAND="$c" run; rc=$?
  if [ $rc -eq 2 ] && [ ! -s "$work/stdout" ] && [ ! -e "$work/calls" ] && [ ! -e "$work/lease" ] \
    && grep -qF "this key runs only nix-daemon --stdio, ask, hold or limits, not: $c" "$work/stderr"; then
    ok "forced command: \"$c\" is refused and runs nothing"
  else
    bad "forced command: $c" "rc=$rc out=$(cat "$work/out") calls: $(tr '\n' ';' <"$work/calls" 2>/dev/null)"
  fi
done

# --- idle -----------------------------------------------------------------
idle_n() { local i; for i in $(seq 1 "$1"); do run idle; done; }
fresh "$greeter" "$my_ssh"; idle_n 29
if ! called suspend && [ "$(cat "$work/state")" = 29 ]; then ok "idle: 29 idle ticks keep the desktop"; else bad "idle: 29 ticks" "state=$(cat "$work/state"), calls: $(tr '\n' ';' <"$work/calls")"; fi
run idle
if called suspend && [ "$(cat "$work/state")" = 0 ]; then ok "idle: the 30th idle tick suspends and resets the count"; else bad "idle: 30th tick" "state=$(cat "$work/state")"; fi

fresh "$paul_x11" "$my_ssh"; idle_n 40
if ! called suspend && [ "$(cat "$work/state")" = 0 ]; then ok "idle: never suspends while Paul is logged in"; else bad "idle: logged in" "state=$(cat "$work/state")"; fi
fresh "$greeter" "$paul_locked"; idle_n 40
if ! called suspend; then ok "idle: never suspends under a locked screen"; else bad "idle: locked" "suspended"; fi

fresh "$greeter"; echo 29 >"$work/state"; mkdir "$work/builds/nix-123-0"; run idle
if ! called suspend && [ "$(cat "$work/state")" = 0 ]; then ok "idle: a running build resets the count"; else bad "idle: build dir" "state=$(cat "$work/state")"; fi

fresh "$greeter"; echo 29 >"$work/state"
echo 'burl 1000 samuraipanzer 4242 nix-daemon sleep:idle nix build for the laptop (burl deskbox) block' >"$work/inhibitors"
run idle
if ! called suspend && [ "$(cat "$work/state")" = 0 ]; then ok "idle: an open builder connection (burl inhibitor) resets the count"; else bad "idle: burl inhibitor" "state=$(cat "$work/state")"; fi

fresh "$greeter"; echo 29 >"$work/state"
printf '%s\n' 'ModemManager 0 root 1165 ModemManager sleep ModemManager needs to reset devices delay' \
  'UPower 0 root 1348 upowerd sleep Pause device polling delay' >"$work/inhibitors"
run idle
if called suspend; then ok "idle: the desktop's own delay inhibitors do not count as busy"; else bad "idle: other inhibitors" "kept"; fi

fresh "$greeter"; echo garbage >"$work/state"; run idle
if [ "$(cat "$work/state")" = 1 ]; then ok "idle: an unreadable count starts again from 0"; else bad "idle: garbage state" "state=$(cat "$work/state")"; fi

fresh "$greeter"; echo 29 >"$work/state"; SUSPEND_RC=1 run idle; rc=$?
if [ $rc -eq 1 ] && called suspend && grep -q 'the suspend failed' "$work/out"; then ok "idle: a failed suspend is reported"; else bad "idle: failed suspend" "rc=$rc"; fi

fresh "$greeter"; LOGINCTL_FAIL=list idle_n 40
if ! called suspend; then ok "idle: a failing loginctl never suspends"; else bad "idle: failing loginctl" "suspended"; fi

# The wrapper lease (BUG DESKSLEEP). A wrapper holds the desktop's lock
# through an evaluation and dry run longer than the idle limit: no build
# dir, no builder connection, only its watcher's hold every 15 s. Each
# minute is four holds and then one idle tick, on the clock DESK_NOW.
fresh "$greeter" "$my_ssh"; t=$t0
for _ in $(seq 1 40); do
  for _ in 1 2 3 4; do t=$((t + 15)); DESK_NOW=$t run hold; done
  DESK_NOW=$t run idle
done
if ! called suspend && [ "$(cat "$work/state")" = 0 ]; then
  ok "idle lease: 40 minutes of a held lock with the watcher holding and no build never suspends"
else
  bad "idle lease: held lock" "state=$(cat "$work/state"), suspended=$(grep -c '^suspend' "$work/calls")"
fi
# Then the laptop dies: no more holds. The lease covers ticks 1-4 (60-240 s
# after the last hold), tick 5 counts 1, and tick 34 counts 30 and suspends.
last=$t
for k in $(seq 1 33); do DESK_NOW=$((last + 60 * k)) run idle; done
if ! called suspend && [ "$(cat "$work/state")" = 29 ]; then
  ok "idle lease: after the last hold, 33 ticks (lease plus 29) keep the desktop"
else
  bad "idle lease: 33 ticks after the last hold" "state=$(cat "$work/state")"
fi
DESK_NOW=$((last + 60 * 34)) run idle
if called suspend; then ok "idle lease: the 34th tick after the last hold suspends (300 s lease, then 30 ticks)"; else bad "idle lease: 34th tick" "state=$(cat "$work/state")"; fi

# Free, but its build path fails: every laptop run asks to choose a route,
# goes to the AWS box, and never holds. Four route asks a minute must not
# keep the desktop: the 30th tick suspends, as with nobody asking.
fresh "$greeter" "$my_ssh"; t=$t0
for _ in $(seq 1 29); do
  for _ in 1 2 3 4; do t=$((t + 15)); DESK_NOW=$t run ask; done
  DESK_NOW=$t run idle
done
s29=$(cat "$work/state"); sus29=no; called suspend && sus29=yes
for _ in 1 2 3 4; do t=$((t + 15)); DESK_NOW=$t run ask; done
DESK_NOW=$t run idle
if [ "$s29" = 29 ] && [ $sus29 = no ] && called suspend; then
  ok "idle lease: route asks alone (free, build path failing) never renew: the 30th tick suspends"
else
  bad "idle lease: route asks" "state after 29=$s29 suspended by 29=$sus29, suspended at 30=$(grep -c '^suspend' "$work/calls")"
fi

lease_tick() { # name, lease contents, expected: suspend or keep
  fresh "$greeter"; echo 29 >"$work/state"; printf '%s\n' "$2" >"$work/lease"
  DESK_NOW=$t0 run idle
  local got=keep; called suspend && got=suspend
  if [ "$got" = "$3" ]; then ok "idle lease: $1"; else bad "idle lease: $1" "want $3, got $got, state=$(cat "$work/state")"; fi
}
lease_tick "a lease 299 s old keeps the desktop and resets the count" $((t0 - 299)) keep
[ "$(cat "$work/state")" = 0 ] || bad "idle lease: 299 s resets the count" "state=$(cat "$work/state")"
lease_tick "a lease 300 s old has expired" $((t0 - 300)) suspend
lease_tick "a lease from before a night's suspend has expired" $((t0 - 8 * 3600)) suspend
lease_tick "a lease in the future counts as none" $((t0 + 60)) suspend
lease_tick "a lease that is not a number counts as none" "garbage" suspend
lease_tick "an empty lease counts as none" "" suspend
# A symlink to a live lease is not read: only a regular file counts.
fresh "$greeter"; echo 29 >"$work/state"; echo $((t0 - 10)) >"$work/real-lease"; ln -s "$work/real-lease" "$work/lease"
DESK_NOW=$t0 run idle
if called suspend; then ok "idle lease: a symlinked lease counts as none"; else bad "idle lease: symlink" "kept, state=$(cat "$work/state")"; fi
rm -f "$work/real-lease"
# A FIFO in the lease's place must not block idle (a blocked unit never
# ticks again, so the desktop would never suspend).
fresh "$greeter"; echo 29 >"$work/state"; mkfifo "$work/lease"
( DESK_NOW=$t0 run idle ) & fp=$!
for _ in $(seq 1 50); do [ -e "/proc/$fp" ] || break; sleep 0.1; done
if [ -e "/proc/$fp" ]; then
  exec 3<>"$work/lease"; exec 3>&-; wait "$fp"
  bad "idle lease: FIFO" "idle blocked on a FIFO lease"
elif called suspend; then
  ok "idle lease: a FIFO in the lease's place is not read, and idle goes on"
else
  bad "idle lease: FIFO" "no suspend, state=$(cat "$work/state")"
fi

# SLEEP_METHOD (plan 1352, S3): how idle sleeps at the limit. Each is a
# 30th idle tick from a count of 29.
sleep_case() { # name, SLEEP_METHOD, expected rc, expected call or -, message, [POWEROFF_RC]
  fresh "$greeter"; echo 29 >"$work/state"
  SLEEP_METHOD="$2" POWEROFF_RC="${6:-0}" run idle; local rc=$?
  local called_ok=yes
  case $4 in
    -) { called suspend || called poweroff; } && called_ok=no ;;
    suspend) { called suspend && ! called poweroff; } || called_ok=no ;;
    poweroff) { called poweroff && ! called suspend; } || called_ok=no ;;
  esac
  if [ "$rc" = "$3" ] && [ $called_ok = yes ] && [ "$(cat "$work/state")" = 0 ] && grep -q -- "$5" "$work/out"; then
    ok "idle sleep: $1"
  else
    bad "idle sleep: $1" "rc=$rc (want $3) state=$(cat "$work/state") calls=$(tr '\n' ';' <"$work/calls" 2>/dev/null) out=$(cat "$work/out")"
  fi
}
sleep_case "suspend, the default, suspends" suspend 0 suspend "; suspending"
sleep_case "poweroff powers off and never suspends" poweroff 0 poweroff "; powering off"
sleep_case "a failed power-off is reported" poweroff 1 poweroff "the power-off failed" 1
sleep_case "none stays up, says so, and starts the count again" none 0 - "SLEEP_METHOD is none, so staying up"
sleep_case "an unknown method never sleeps and says why" hibernate 2 - "not suspend, poweroff or none"
# none still counts: busy resets it, and it never sleeps over 40 ticks.
fresh "$greeter"; idle_n 0; echo 29 >"$work/state"; mkdir "$work/builds/nix-9-0"; SLEEP_METHOD=none run idle
if [ "$(cat "$work/state")" = 0 ] && ! grep -q staying "$work/out"; then ok "idle sleep: none still resets on a build, with no message"; else bad "idle sleep: none, busy" "state=$(cat "$work/state") out=$(cat "$work/out")"; fi
fresh "$greeter"; for _ in $(seq 1 40); do SLEEP_METHOD=none run idle; done
if ! called suspend && ! called poweroff; then ok "idle sleep: none never sleeps over 40 idle ticks"; else bad "idle sleep: none, 40 ticks" "calls=$(tr '\n' ';' <"$work/calls")"; fi

# --- stat -----------------------------------------------------------------
printf '#!/usr/bin/env bash\necho %s\n' "'{\"load1\":0.5,\"builds\":0,\"jobs\":[]}'" >"$work/stat-ok"
printf '#!/usr/bin/env bash\nexit 1\n' >"$work/stat-fail"
printf '#!/usr/bin/env bash\necho not-json\n' >"$work/stat-junk"
fix_shebang "$work/stat-ok" "$work/stat-fail" "$work/stat-junk"
fresh "$greeter" "$my_ssh"; STAT_SH="$work/stat-ok" run stat; rc=$?
if [ $rc -eq 0 ] && [ "$(cat "$work/out")" = '{"load1":0.5,"builds":0,"jobs":[],"login":"free"}' ]; then ok "stat: adds login free when nobody is logged in"; else bad "stat free" "rc=$rc out: $(cat "$work/out")"; fi
fresh "$paul_x11"; STAT_SH="$work/stat-ok" run stat
if [ "$(cat "$work/out")" = '{"load1":0.5,"builds":0,"jobs":[],"login":"busy"}' ]; then ok "stat: adds login busy when Paul is logged in"; else bad "stat busy" "out: $(cat "$work/out")"; fi
fresh "$greeter"; STAT_SH="$work/stat-fail" run stat; rc=$?
if [ $rc -ne 0 ]; then ok "stat: a failing stat.sh fails the tick"; else bad "stat fail" "rc=0 out: $(cat "$work/out")"; fi
fresh "$greeter"; STAT_SH="$work/stat-junk" run stat; rc=$?
if [ $rc -ne 0 ]; then ok "stat: a stat.sh that prints no object fails the tick"; else bad "stat junk" "rc=0 out: $(cat "$work/out")"; fi

exit $failed
