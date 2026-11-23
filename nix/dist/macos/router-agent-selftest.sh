#!/usr/bin/env bash
# Self-test of router-agent.sh (plan 1629, ROUTER-9b), with a stub launchctl and a fake HOME, so what it
# writes and what it asks launchctl to do are checked on Linux. What the Mac then does with them is not
# (ROUTER-9e runs it there).
#
#   router-agent-selftest.sh <router-agent.sh>
set -uo pipefail
agent="${1:?usage: router-agent-selftest.sh <router-agent.sh>}"
t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
ok() { echo "ok  $*"; }
command -v xmllint >/dev/null || fail "xmllint is needed to check the plists are well formed"

mkapp() { # <dir>: a burl router.app with stand-ins for the two programs
  mkdir -p "$1/Contents/MacOS"
  for f in burl-backend burl-router-helper; do printf '#!/bin/sh\n' > "$1/Contents/MacOS/$f"; chmod +x "$1/Contents/MacOS/$f"; done
}
{ printf '#!%s\n' "$(command -v bash)"; cat <<'STUB'
echo "$*" >> "$LAUNCHCTL_LOG"
[ "${LAUNCHCTL_FAIL:-}" = "$1" ] && exit 5
exit 0
STUB
} > "$t/launchctl"
chmod +x "$t/launchctl"
export HOME="$t/home" LAUNCHCTL="$t/launchctl" LAUNCHCTL_LOG="$t/launchctl.log"
mkdir -p "$HOME"; : > "$LAUNCHCTL_LOG"
app="$t/burl router.app"; mkapp "$app"; export BURL_ROUTER_APP="$app"
agents="$HOME/Library/LaunchAgents"; svc="$agents/org.burl.router.plist"; menu="$agents/org.burl.router.menu.plist"
domain="gui/$(id -u)"
run() { bash "$agent" "$@" >"$t/out" 2>"$t/err"; }

run installed && fail "installed said yes before anything was installed" || ok "nothing is installed to begin with"

run install || { cat "$t/err"; fail "install failed"; }
[ -f "$svc" ] && [ -f "$menu" ] || fail "install did not write both plists"
xmllint --noout "$svc" "$menu" || fail "a plist is not well-formed XML"
ok "install writes two well-formed plists"
grep -q '<key>RunAtLoad</key><true/>' "$svc" || fail "the service does not run at load"
grep -q '<key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>' "$svc" \
  || fail "the service must restart only after a crash (KeepAlive SuccessfulExit false), or Quit would mean nothing"
grep -q "<string>$app/Contents/MacOS/burl-backend</string><string>router</string>" "$svc" || fail "the service does not run burl-backend router"
grep -q '<key>PATH</key><string>/usr/bin:/bin</string>' "$svc" || fail "the service's PATH is not minimal"
grep -q '<key>LimitLoadToSessionType</key><string>Aqua</string>' "$menu" || fail "the menu item is not limited to the login session"
grep -q "<string>$app/Contents/MacOS/burl-router-helper</string>" "$menu" || fail "the menu agent does not run the helper"
ok "the service restarts only after a crash, runs burl-backend router, has a minimal PATH; the menu item runs the helper in the login session"

grep -qxF "bootstrap $domain $svc" "$LAUNCHCTL_LOG" && grep -qxF "bootstrap $domain $menu" "$LAUNCHCTL_LOG" \
  || fail "launchctl was not asked to bootstrap both agents into $domain: $(cat "$LAUNCHCTL_LOG")"
first_out="$(grep -nxF "bootout $domain/org.burl.router" "$LAUNCHCTL_LOG" | head -1 | cut -d: -f1)"
first_boot="$(grep -nxF "bootstrap $domain $svc" "$LAUNCHCTL_LOG" | head -1 | cut -d: -f1)"
[ -n "$first_out" ] && [ "$first_out" -lt "$first_boot" ] || fail "a stale agent was not booted out before it was bootstrapped"
ok "launchctl is told to boot out a stale agent, then bootstrap each, into $domain"

run installed || fail "installed said no after install"
run install || fail "a second install failed"
ok "installed says yes, and a second install is fine"

run uninstall || fail "uninstall failed"
[ ! -e "$svc" ] && [ ! -e "$menu" ] || fail "uninstall left a plist"
grep -qxF "bootout $domain/org.burl.router.menu" "$LAUNCHCTL_LOG" || fail "uninstall did not boot out the menu agent"
run installed && fail "installed said yes after uninstall" || ok "uninstall boots both out, deletes the plists, and installed says no"
run uninstall || fail "uninstalling twice failed"
ok "uninstalling when nothing is installed is fine"

: > "$LAUNCHCTL_LOG"; rm -f "$app/Contents/MacOS/burl-router-helper"
run install && fail "install succeeded without the helper"
grep -q "burl-router-helper" "$t/err" || fail "the refusal does not name the missing program: $(cat "$t/err")"
[ ! -e "$svc" ] && [ ! -s "$LAUNCHCTL_LOG" ] || fail "a refused install wrote a plist or called launchctl"
ok "an app without its helper is refused by name, with nothing written and launchctl not called"
mkapp "$app"

LAUNCHCTL_FAIL=bootstrap run install && fail "install succeeded when launchctl refused to bootstrap"
grep -q "nothing was installed" "$t/err" || fail "the refusal does not say nothing was installed: $(cat "$t/err")"
[ ! -e "$svc" ] && [ ! -e "$menu" ] || fail "a failed bootstrap left plists behind"
ok "when launchctl will not load an agent, nothing is left installed"

odd="$t/a&b <c>.app"; mkapp "$odd"
BURL_ROUTER_APP="$odd" run install || { cat "$t/err"; fail "install failed for an app path with & < >"; }
xmllint --noout "$svc" "$menu" || fail "a path with & < > made a plist that is not well-formed"
grep -q 'a&amp;b &lt;c&gt;.app' "$svc" || fail "the path was not escaped in the plist"
ok "an app path with & < > still makes well-formed plists"
run uninstall

# The control: the well-formedness check must be able to fail.
run install; printf '<oops' >> "$svc"
xmllint --noout "$svc" 2>/dev/null && fail "CONTROL: xmllint passed a broken plist, so the well-formedness check proves nothing" || ok "control: a broken plist fails xmllint"
echo "router-agent selftest: ok"
