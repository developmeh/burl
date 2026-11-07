#!/usr/bin/env bash
# Drives the remote builder (plan 281, BUILDBOX). `just box <action>`
# runs this inside `nix develop .#buildbox`, which carries aws and tofu.
#
#   up            create the builder on first run, else start it, then
#                 point the `buildbox` SSH alias at its new address
#   down          stop it; the disk and its store are kept
#   status        instance state, address, and the disk if it is running
#   plan          show what `up` would change, and apply nothing
#   builder-line  the nix `builders` line for this machine
set -euo pipefail

cd "$(dirname "$0")"
export AWS_PROFILE=burl-buildbox AWS_REGION=us-east-2

# Absolute paths throughout: root's nix-daemon reads the alias too, and
# `~` would name /root for it.
#
# config.d holds ssh config and nothing else. ssh parses every file an
# `Include config.d/*` matches as config, so a known_hosts file in there
# breaks every ssh on the machine with "Bad configuration option".
key="$HOME/.ssh/buildbox_ed25519"
alias_file="$HOME/.ssh/config.d/buildbox"
known_hosts="$HOME/.ssh/buildbox.known_hosts"
user=nixbuilder

die() { echo "box: $*" >&2; exit 1; }

# The state file is the only record of what exists. In a lane worktree it
# is deleted with the worktree, and the next `up` would create a second
# builder beside the first.
require_main_checkout() {
  # Absolute paths: from a subdirectory, --git-common-dir is relative.
  [ "$(git rev-parse --path-format=absolute --git-dir)" = "$(git rev-parse --path-format=absolute --git-common-dir)" ] \
    || die "apply from the main checkout, not a worktree: the state in $PWD would be removed with it"
}

# SSH is open to one address, re-read on every apply so a changed home
# address is followed.
ssh_cidr() {
  local ip
  ip="$(curl -fsS --max-time 10 https://checkip.amazonaws.com)" || die "could not read this machine's public address"
  echo "${ip}/32"
}

apply() {
  require_main_checkout
  [ -f terraform.tfvars ] || die "terraform.tfvars is missing; it sets budget_email"
  [ -d .terraform ] || tofu init -input=false
  tofu apply -input=false -auto-approve -var "ssh_cidr=$(ssh_cidr)" -var "running=$1"
}

instance_id() { tofu output -raw instance_id 2>/dev/null || die "no builder in this state; run \`just box up\`"; }

# The public address is read live: it changes at every start, so the one
# in the state file is stale after any stop.
describe() {
  aws ec2 describe-instances --instance-ids "$(instance_id)" \
    --query "Reservations[0].Instances[0].$1" --output text
}

# HostKeyAlias files the host key under `buildbox` rather than under the
# address. The key lives on the root disk, which outlives every stop, so
# one trusted entry holds across address changes.
write_alias() {
  mkdir -p "$(dirname "$alias_file")"
  printf '%s\n' \
    "Host buildbox" \
    "  HostName $1" \
    "  User $user" \
    "  IdentityFile $key" \
    "  IdentitiesOnly yes" \
    "  HostKeyAlias buildbox" \
    "  UserKnownHostsFile $known_hosts" \
    "  StrictHostKeyChecking yes" > "$alias_file"
}

# Trust on first contact, scripted: the key is scanned once, the first
# time a box answers, and is never rescanned. A box rebuilt with a new
# key is refused until the old entry is deleted by hand. The wait loop
# calls this every try, so the early return is what keeps an existing
# file untouched.
trust_host_key() {
  [ -s "$known_hosts" ] && return 0
  local scanned
  # Only the key line: ssh-keyscan also prints a `# host banner` line on
  # stdout.
  scanned="$(ssh-keyscan -t ed25519 "$1" 2>/dev/null | awk '$2 == "ssh-ed25519" { print $2, $3; exit }')"
  [ -n "$scanned" ] || return 1
  echo "buildbox $scanned" > "$known_hosts"
  echo "trusted the host key of the new box: $(ssh-keygen -lf "$known_hosts")"
}

ssh_builder() {
  ssh -F "$alias_file" -o BatchMode=yes -o ConnectTimeout=10 buildbox "$@"
}

case "${1:-}" in
  up)
    apply true
    addr="$(describe PublicIpAddress)"
    [ "$addr" != None ] || die "the instance has no public address"
    write_alias "$addr"
    echo "wrote $alias_file (HostName $addr)"
    # amazon-init runs nixos-rebuild on every boot, and nixbuilder exists
    # only once it has finished.
    echo "waiting for $user to accept SSH..."
    for _ in $(seq 60); do
      if trust_host_key "$addr" && ssh_builder true 2>/dev/null; then
        echo "builder up at $addr"
        grep -qsE '^[[:space:]]*Include[[:space:]].*config\.d/(buildbox|\*)' "$HOME/.ssh/config" \
          || echo "add to ~/.ssh/config, at the top: Include config.d/buildbox"
        exit 0
      fi
      sleep 10
    done
    die "the instance runs but $user did not accept SSH within 10 minutes"
    ;;
  down)
    apply false
    ;;
  status)
    state="$(describe State.Name)"
    echo "instance $(instance_id): $state, address $(describe PublicIpAddress)"
    [ "$state" = running ] && ssh_builder df -h /nix/store
    ;;
  plan)
    [ -f terraform.tfvars ] || die "terraform.tfvars is missing; it sets budget_email"
    [ -d .terraform ] || tofu init -input=false
    tofu plan -input=false -var "ssh_cidr=$(ssh_cidr)" -var "running=true"
    ;;
  builder-line)
    [ -s "$known_hosts" ] || die "no trusted host key yet; run \`just box up\`"
    vcpus="$(tofu output -raw vcpus)"
    # The fields are: uri, system, key, max jobs, speed factor, supported
    # features, mandatory features, and the base64 host key.
    echo "# /etc/nix/machines, or the builders setting in nix.conf:"
    echo "ssh-ng://buildbox x86_64-linux $key $vcpus 2 big-parallel,benchmark - $(cut -d' ' -f2- "$known_hosts" | base64 -w0)"
    echo
    echo "# root's nix-daemon resolves the alias from the system ssh config, so in NixOS:"
    echo "programs.ssh.extraConfig = \"Include $alias_file\";"
    ;;
  *)
    die "usage: just box up|down|status|plan|builder-line"
    ;;
esac
