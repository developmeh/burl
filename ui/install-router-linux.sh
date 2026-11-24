#!/usr/bin/env bash
# `nix run .#install-router` on Linux (v1.77.1): put "burl router" in the start menu.
#
# It writes the router window's desktop entry and burl's icon into the user's XDG data directory, with Exec=
# pointing at a link this script makes and keeps as a nix garbage-collection root, NOT at the store path. A
# store path in a launcher dies at the next `nix-collect-garbage` once nothing else holds that build; the
# link is a root, so it lives until you delete it, and running this again points it at the new build. The
# flake substitutes @burl_ui@ (the package holding burl-router, its entry and its icons).
#
# The router starts at login from the systemd user unit (`burl-router.service`), never from an XDG autostart
# entry: this only makes the window easy to open.
set -euo pipefail

if [ "$(uname -s)" != "Linux" ]; then
  echo "install-router registers a desktop entry on Linux; this is $(uname -s)." >&2
  echo "On a Mac, use: nix run .#install-router (it copies burl router.app into /Applications)." >&2
  exit 1
fi

pkg="@burl_ui@"
data_home="${XDG_DATA_HOME:-$HOME/.local/share}"
state_home="${XDG_STATE_HOME:-$HOME/.local/state}"
root="$state_home/burl/router"

for f in "$pkg/bin/burl-router" "$pkg/share/applications/burl-router.desktop"; do
  [ -e "$f" ] || { echo "install-router: $f is missing from this build." >&2; exit 2; }
done

# The link, and with it the root. `nix-store --add-root --realise` makes an indirect root: the link is the
# root, so the build stays while the link does.
mkdir -p "$(dirname "$root")"
nix-store --add-root "$root" --realise "$pkg" >/dev/null
[ -x "$root/bin/burl-router" ] || { echo "install-router: $root/bin/burl-router is not there after the root was made." >&2; exit 2; }

mkdir -p "$data_home/applications"
sed -e "s|^Exec=[^ ]*|Exec=$root/bin/burl-router|" -e "s|^TryExec=.*|TryExec=$root/bin/burl-router|" \
  "$pkg/share/applications/burl-router.desktop" >"$data_home/applications/burl-router.desktop"
chmod 644 "$data_home/applications/burl-router.desktop"

# The icon: the same artwork burl's own entry names, copied (not linked into the store).
if [ -d "$pkg/share/icons/hicolor" ]; then
  (cd "$pkg/share/icons" && find hicolor -type f) | while IFS= read -r rel; do
    install -Dm644 "$pkg/share/icons/$rel" "$data_home/icons/$rel"
  done
fi

command -v update-desktop-database >/dev/null 2>&1 \
  && update-desktop-database "$data_home/applications" >/dev/null 2>&1 || true
command -v gtk-update-icon-cache >/dev/null 2>&1 \
  && gtk-update-icon-cache -q -t "$data_home/icons/hicolor" >/dev/null 2>&1 || true

echo "install-router: ok -- burl router is in your applications menu"
echo "  entry:  $data_home/applications/burl-router.desktop"
echo "  Exec=   $root/bin/burl-router (a nix garbage-collection root; run this again after an upgrade)"
echo "  It does not start at login: for that, run the router as a user service (see the guide)."
echo "  If the entry does not appear in your menu, log out and back in, or restart your desktop's panel."
