#!/bin/bash
# Installs the desktop builder's user-level pieces (plan 281, DESKBOX), run
# ON the desktop as samuraipanzer, from a copy of this repository:
#
#   bash nix/deskbox/install.sh kwike LAPTOP_PEM   kwike daemon and stat units (AC 8)
#   bash nix/deskbox/install.sh gate PUBKEY_FILE    the builder key's forced command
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
nix=/nix/var/nix/profiles/default/bin/nix

install_scripts() {
  install -D -m 755 "$repo/nix/deskbox/deskbox.sh" "$share/deskbox.sh"
  install -D -m 644 "$repo/nix/buildbox/stat.sh" "$share/stat.sh"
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
    install -D -m 644 "$repo/nix/deskbox/units/burl-kwike-daemon.service" "$HOME/.config/systemd/user/burl-kwike-daemon.service"
    install -D -m 644 "$repo/nix/deskbox/units/burl-kwike-stat.service" "$HOME/.config/systemd/user/burl-kwike-stat.service"
    systemctl --user daemon-reload
    systemctl --user enable burl-kwike-daemon.service burl-kwike-stat.service
    systemctl --user restart burl-kwike-daemon.service burl-kwike-stat.service
    "$state/kwike/bin/kwike" cert fingerprint --tls-dir "$state/kwike-home/tls"
    ;;
  gate)
    pub=${2:?usage: install.sh gate PUBKEY_FILE}
    key=$(cat "$pub")
    case $key in ssh-ed25519\ *) ;; *) echo "install.sh: $pub is not an ed25519 public key" >&2; exit 1 ;; esac
    install_scripts
    ak=$HOME/.ssh/authorized_keys
    touch "$ak"
    cp "$ak" "$ak.bak-burl-deskbox"
    # One line for this key, forced to the gate; any earlier line for it
    # is replaced. Every other key is left exactly as it was.
    body=$(printf '%s\n' "$key" | awk '{ print $2 }')
    grep -vF "$body" "$ak.bak-burl-deskbox" >"$ak.new" || true
    printf 'command="%s/deskbox.sh",restrict %s\n' "$share" "$key" >>"$ak.new"
    chmod 600 "$ak.new"
    mv "$ak.new" "$ak"
    echo "authorized_keys: $(grep -c . "$ak") lines, previous copy in $ak.bak-burl-deskbox"
    ;;
  *)
    echo "usage: install.sh kwike LAPTOP_PEM | gate PUBKEY_FILE" >&2
    exit 2
    ;;
esac
