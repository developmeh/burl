#!/bin/bash
# Installs the desktop builder's user-level pieces (plan 281, DESKBOX), run
# ON the desktop as samuraipanzer, from a copy of this repository:
#
#   bash nix/deskbox/install.sh kwike LAPTOP_PEM   kwike daemon and stat units (AC 8)
#   bash nix/deskbox/install.sh gate PUBKEY_FILE    the builder key's forced command
#   bash nix/deskbox/install.sh boxd PUBKEY_FILE    burl-boxd in deskbox.sh's place
#   bash nix/deskbox/install.sh unboxd PUBKEY_FILE  deskbox.sh back, as before boxd
#
# Needs no root, and writes only under ~samuraipanzer: ~/.local/state,
# ~/.local/share, ~/.config and, for `gate`, one line of
# ~/.ssh/authorized_keys. The root steps (the polkit rule for the
# inhibitor, the firewall port, the idle timer) are note 1347's, for Paul.
# Lingering, which keeps the user units running with nobody logged in, is
# `loginctl enable-linger`: allowed without root here, but a change to how
# the account runs, so it is listed in note 1347 too and not done here.
#
# Run it again to update: every step replaces what it wrote before.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
state=$HOME/.local/state/burl-deskbox
share=$HOME/.local/share/burl-deskbox
conf=$HOME/.config/burl-deskbox
nix=${NIX:-/nix/var/nix/profiles/default/bin/nix}
ak=$HOME/.ssh/authorized_keys
units=$HOME/.config/systemd/user

install_scripts() {
  install -D -m 755 "$repo/nix/deskbox/deskbox.sh" "$share/deskbox.sh"
  install -D -m 644 "$repo/nix/buildbox/stat.sh" "$share/stat.sh"
}

# The builder key's public half, checked: exactly one line, an ed25519 key
# with its whole body, which is always 68 base64 characters: the 25 every
# ed25519 key shares, then 43 of its own. A body of the shared part alone
# would match, and remove, every ed25519 key (burl-support, F2b). force_key matches other lines by that body, so a
# second line would be appended as a key of its own, with no forced
# command, and an empty or short body would match, and remove, every other
# key (burl-support, F1 and F2 on S4b).
read_key() {
  key=$(cat "$1")
  if [ "$(printf '%s\n' "$key" | wc -l)" != 1 ]; then # rule:oneline
    echo "install.sh: $1 holds more than one line; want one ed25519 public key" >&2; exit 1
  fi
  if ! printf '%s\n' "$key" | grep -qxE 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI[A-Za-z0-9+/]{43}( .*)?'; then # rule:keyform
    echo "install.sh: $1 is not an ed25519 public key" >&2; exit 1
  fi
}

# One line for the key, forced to $1. A line already there for it is
# replaced where it stands, so boxd then unboxd gives back the file byte
# for byte; a key not there yet is added at the end. Any second line for
# it goes, and every other key is left exactly as it was. The previous
# file is kept beside it, as $ak.$2.
force_key() {
  local cmd=$1 bak=$ak.$2 body line
  touch "$ak"
  cp "$ak" "$bak"
  body=$(printf '%s\n' "$key" | awk '{ print $2 }')
  line=$(printf 'command="%s",restrict %s' "$cmd" "$key")
  BODY=$body LINE=$line awk 'index($0, ENVIRON["BODY"]) { if (!done) print ENVIRON["LINE"]; done = 1; next } { print } END { if (!done) print ENVIRON["LINE"] }' "$bak" >"$ak.new"
  chmod 600 "$ak.new"
  mv "$ak.new" "$ak"
  echo "authorized_keys: $(grep -c . "$ak") lines, previous copy in $bak"
}

case ${1:-} in
  kwike)
    pem=${2:?usage: install.sh kwike LAPTOP_PEM}
    grep -q 'BEGIN CERTIFICATE' "$pem" || { echo "install.sh: $pem is not a certificate" >&2; exit 1; }
    mkdir -p "$state/kwike-home"
    # kwike from the revision burl's flake.lock pins, into an out-link,
    # which is a GC root.
    "$nix" build --out-link "$state/kwike" "path:$repo#checks.x86_64-linux.burl-buildbox-kwike"
    install_scripts
    install -D -m 644 "$repo/nix/buildbox/kwike.yaml" "$conf/kwike/kwike.yaml"
    install -D -m 644 "$pem" "$conf/laptop.pem"
    install -D -m 644 "$repo/nix/deskbox/units/burl-kwike-daemon.service" "$units/burl-kwike-daemon.service"
    install -D -m 644 "$repo/nix/deskbox/units/burl-kwike-stat.service" "$units/burl-kwike-stat.service"
    systemctl --user daemon-reload
    systemctl --user enable burl-kwike-daemon.service burl-kwike-stat.service
    systemctl --user restart burl-kwike-daemon.service burl-kwike-stat.service
    "$state/kwike/bin/kwike" cert fingerprint --tls-dir "$state/kwike-home/tls"
    ;;
  gate)
    read_key "${2:?usage: install.sh gate PUBKEY_FILE}"
    install_scripts
    force_key "$share/deskbox.sh" bak-burl-deskbox
    ;;
  boxd)
    # burl-boxd in deskbox.sh's two user-level places (plan 1352, S4b): the
    # builder key's forced command and the stat unit, through a drop-in.
    # The idle unit is root's, and its step is printed at the end.
    read_key "${2:?usage: install.sh boxd PUBKEY_FILE}"
    # burl-route's output holds burl-boxd: built from the revision this
    # copy of the repo is at, into an out-link, a GC root, as kwike is.
    "$nix" build --out-link "$state/boxd" "path:$repo#burl-route"
    [ -x "$state/boxd/bin/burl-boxd" ] || { echo "install.sh: no $state/boxd/bin/burl-boxd after the build" >&2; exit 1; }
    force_key "$state/boxd/bin/burl-boxd" bak-burl-deskbox-boxd
    install -D -m 644 "$repo/nix/deskbox/units/burl-kwike-stat.service.d/boxd.conf" "$units/burl-kwike-stat.service.d/boxd.conf"
    systemctl --user daemon-reload
    systemctl --user restart burl-kwike-stat.service
    cat <<ROOT
Paul's root step, the idle unit (one visit; note 1383's remaining steps are
superseded by this one):
  sudo install -m 755 $state/boxd/bin/burl-boxd /usr/local/sbin/burl-boxd
  sudo install -D -m 644 $repo/nix/deskbox/units/burl-deskbox-idle.service.d/boxd.conf /etc/systemd/system/burl-deskbox-idle.service.d/boxd.conf
  sudo systemctl daemon-reload
Its rollback:
  sudo rm /etc/systemd/system/burl-deskbox-idle.service.d/boxd.conf && sudo systemctl daemon-reload
ROOT
    ;;
  unboxd)
    # Back to deskbox.sh as it was before boxd: the key forced to the copy
    # already installed (not reinstalled, so it is the same file), and the
    # stat drop-in gone. The out-link stays, inert.
    read_key "${2:?usage: install.sh unboxd PUBKEY_FILE}"
    [ -x "$share/deskbox.sh" ] || { echo "install.sh: no $share/deskbox.sh to go back to; run install.sh gate" >&2; exit 1; }
    force_key "$share/deskbox.sh" bak-burl-deskbox-unboxd
    rm -f "$units/burl-kwike-stat.service.d/boxd.conf"
    rmdir "$units/burl-kwike-stat.service.d" 2>/dev/null || true
    systemctl --user daemon-reload
    systemctl --user restart burl-kwike-stat.service
    cat <<ROOT
The idle unit is root's and still runs burl-boxd until Paul removes its
drop-in:
  sudo rm /etc/systemd/system/burl-deskbox-idle.service.d/boxd.conf && sudo systemctl daemon-reload
ROOT
    ;;
  *)
    echo "usage: install.sh kwike LAPTOP_PEM | gate PUBKEY_FILE | boxd PUBKEY_FILE | unboxd PUBKEY_FILE" >&2
    exit 2
    ;;
esac
