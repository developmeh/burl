#!/usr/bin/env bash
# router-agent.sh install|uninstall|installed  (plan 1629, ROUTER-9b)
#
# "Start at login" for the macOS router (REVIEW 1679): two launchd user agents, the service
# (`burl-backend router`) and the menu bar helper, so the router serves from login and its menu bar item is
# there. Kept as a script, not in the Objective-C helper, so it can be run by hand, by the helper, and by the
# self-test on Linux against a stub `launchctl`.
#
#   install      write both plists into ~/Library/LaunchAgents and load them
#   uninstall    unload them and delete them
#   installed    exit 0 when both are written, 1 when not
#
# BURL_ROUTER_APP names `burl router.app` (default: the app this script sits inside, three directories
# up). LAUNCHCTL names the launchctl to call (default `launchctl`), which is how the self-test stands in
# for a Mac.
#
# The service agent restarts only after a crash (KeepAlive with SuccessfulExit false): the router's `stop`
# command, which the menu item's Quit sends, is a clean exit, and a launchd that brought it straight back
# would make Quit mean nothing (Paul, REVIEW 1679 M2). A crashed service is restarted so phones keep working.
set -euo pipefail

app="${BURL_ROUTER_APP:-$(cd "$(dirname "$0")/../.." && pwd)}"
launchctl="${LAUNCHCTL:-launchctl}"
backend="$app/Contents/MacOS/burl-backend"
helper="$app/Contents/MacOS/burl-router-helper"
agents="$HOME/Library/LaunchAgents"
logs="$HOME/Library/Logs/burl"
service_label=org.burl.router
menu_label=org.burl.router.menu
service_plist="$agents/$service_label.plist"
menu_plist="$agents/$menu_label.plist"
domain="gui/$(id -u)"

fail() { echo "router-agent: $*" >&2; exit 1; }

# The text of an XML string element: & < > escaped, so a path with one in it still makes a plist.
xml() { printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }

write_service() {
  cat > "$service_plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$service_label</string>
  <key>ProgramArguments</key>
  <array><string>$(xml "$backend")</string><string>router</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>ProcessType</key><string>Background</string>
  <key>StandardOutPath</key><string>$(xml "$logs/router.log")</string>
  <key>StandardErrorPath</key><string>$(xml "$logs/router.log")</string>
  <key>EnvironmentVariables</key>
  <dict><key>PATH</key><string>/usr/bin:/bin</string></dict>
</dict>
</plist>
PLIST
}

write_menu() {
  cat > "$menu_plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$menu_label</string>
  <key>ProgramArguments</key>
  <array><string>$(xml "$helper")</string></array>
  <key>RunAtLoad</key><true/>
  <key>ProcessType</key><string>Interactive</string>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
</dict>
</plist>
PLIST
}

load() { # <label> <plist>: bootout (a stale one is no error), then bootstrap
  "$launchctl" bootout "$domain/$1" >/dev/null 2>&1 || true
  "$launchctl" bootstrap "$domain" "$2" || return 1
}

case "${1:-}" in
install)
  [ -x "$backend" ] || fail "$backend is not there; BURL_ROUTER_APP names burl router.app"
  [ -x "$helper" ] || fail "$helper is not there; BURL_ROUTER_APP names burl router.app"
  mkdir -p "$agents" "$logs"
  write_service
  write_menu
  if ! load "$service_label" "$service_plist" || ! load "$menu_label" "$menu_plist"; then
    # Leave nothing half installed: a plist that would not load is not "start at login".
    "$launchctl" bootout "$domain/$service_label" >/dev/null 2>&1 || true
    "$launchctl" bootout "$domain/$menu_label" >/dev/null 2>&1 || true
    rm -f "$service_plist" "$menu_plist"
    fail "launchctl would not load the agents; nothing was installed"
  fi
  echo "burl router starts at login: $service_plist and $menu_plist"
  ;;
uninstall)
  "$launchctl" bootout "$domain/$service_label" >/dev/null 2>&1 || true
  "$launchctl" bootout "$domain/$menu_label" >/dev/null 2>&1 || true
  rm -f "$service_plist" "$menu_plist"
  echo "burl router no longer starts at login"
  ;;
installed)
  [ -f "$service_plist" ] && [ -f "$menu_plist" ]
  ;;
*)
  echo "usage: router-agent.sh install|uninstall|installed" >&2
  exit 2
  ;;
esac
