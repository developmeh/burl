#!/usr/bin/env bash
# `nix run .#install-macos-app [DEST]`: copy burl.app and burl router.app out of the nix store into
# DEST (default /Applications), where Finder, Spotlight and the Dock look. The flake substitutes the two
# store paths (@burl_app@, @router_app@) and puts coreutils on PATH; ui/flake-module.nix explains why a
# copy and not a symlink. v1.77.1 added the router app: until then this copied burl.app only, and a person
# who installed with nix had a router service and no menu bar item for it.
set -euo pipefail

if [ "$(uname -s)" != "Darwin" ]; then
  echo "install-macos-app installs a macOS .app bundle; this is $(uname -s)." >&2
  echo "On Linux the desktop entries are already in the package -- see share/applications." >&2
  exit 1
fi

dest="${1:-/Applications}"

if [ ! -d "$dest" ]; then
  echo "$dest does not exist." >&2
  exit 1
fi
if [ ! -w "$dest" ]; then
  echo "$dest is not writable. Either run this with sudo, or install per-user:" >&2
  echo "  nix run .#install-macos-app -- ~/Applications" >&2
  exit 1
fi

# install_app SRC NAME MARK: copy the bundle SRC to DEST/NAME, replacing a copy of it that is already
# there. MARK is a file the real app has inside it: anything at that path without it is somebody else's,
# and this is running as whoever can write to /Applications.
install_app() {
  src=$1 name=$2 mark=$3
  target="$dest/$name"
  if [ -e "$target" ]; then
    if [ ! -f "$target/$mark" ]; then
      echo "$target exists and does not look like burl -- refusing to replace it." >&2
      exit 1
    fi
    echo "replacing $target"
    # The previous copy came out of the store read-only, so its own permissions are what would make `rm -rf`
    # prompt.
    chmod -R u+w "$target"
    rm -rf "$target"
  fi

  cp -R "$src" "$target"
  # Everything in the store is read-only and `cp -R` carries that through. An unwritable bundle is not a
  # launch problem, but it is an uninstall problem and it makes Finder's "Move to Trash" ask for a password.
  chmod -R u+w "$target"

  # Registering explicitly rather than waiting for the system to notice: a fresh copy into /Applications is
  # picked up eventually, and "eventually" is what makes people conclude the install did not work.
  lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
  if [ -x "$lsregister" ]; then
    "$lsregister" -f "$target"
  fi
}

# BURL_INSTALL_APPS says which apps this run installs: "burl router" (the default; `install-macos-app`) or
# "router" (`install-router`, for someone who has burl.app and wants only the router's menu bar item).
what="${BURL_INSTALL_APPS:-burl router}"
pairs=()
case " $what " in *" burl "*) pairs+=("burl.app:Contents/MacOS/burl:@burl_app@") ;; esac
case " $what " in *" router "*) pairs+=("burl router.app:Contents/MacOS/burl-router-helper:@router_app@") ;; esac

# Every target is checked before any is copied, so a refusal for one leaves the other as it was.
for p in "${pairs[@]}"; do
  IFS=: read -r name mark _ <<<"$p"
  if [ -e "$dest/$name" ] && [ ! -f "$dest/$name/$mark" ]; then
    echo "$dest/$name exists and does not look like burl -- refusing to replace it." >&2
    exit 1
  fi
done

for p in "${pairs[@]}"; do
  IFS=: read -r name mark src <<<"$p"
  install_app "$src" "$name" "$mark"
  case "$name" in
    burl.app) echo "installed $dest/$name -- $("$dest/$name/Contents/MacOS/burl" --version)" ;;
    *) echo "installed $dest/$name -- open it once (right-click > Open the first time), then tick Start at login in its menu if you want the router to run from login" ;;
  esac
done
