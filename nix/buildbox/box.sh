#!/usr/bin/env bash
# Drives the remote builder (plan 281, BUILDBOX). `just box <action>`
# runs this inside `nix develop .#buildbox`, which carries aws and tofu.
#
#   up [type...]    create the builder, trust its host key, and point the
#                   `buildbox` SSH alias at its address
#   down            destroy it, disk included, and remove the alias
#   status          whether it is up, its address, and its disk
#   plan [type...]  show what `up` would change, and apply nothing
#   builder-line    the NixOS lines that send this machine's builds to it
#
# A type (`just box up r6i.4xlarge`, or several, tried in order) replaces
# instance_types' default for this box, so the box can be sized for the
# plans being checked (plan 281, BUILDBOX per-plan provisioning). With no
# type, `up` and `plan` use the types the running box was made with, or
# the default when none is up.
set -euo pipefail

cd "$(dirname "$0")"
export AWS_PROFILE=burl-buildbox AWS_REGION=us-east-2

# The state and settings live outside every checkout, so any worktree
# drives the same box (main.tf says why).
state_dir="$HOME/.local/state/burl-buildbox"
tfvars="$state_dir/terraform.tfvars"
# The types the box in the state was made with, one per line, written
# only once a typed `up` has a box, and removed by `down`. Without it, a
# plain `up` or `down` after a typed `up` would apply the default types to
# the running fleet. That plans as an in-place update of
# aws_ec2_fleet.builder[0] (measured, `plan r6i.2xlarge` against a box
# made with the defaults); what such an update does to an instant
# fleet's instance has not been measured.
types_file="$state_dir/instance_types"
types=()
type_vars=()

# Absolute paths throughout: root's nix-daemon reads the key, the
# known_hosts and the address file, and `~` would name /root for it.
#
# Root never reads the alias. ssh refuses an Included config file that is
# owned by anyone but root or the caller (OpenSSH 10.3p1 readconf.c), so
# root's `buildbox` is a static block in /etc/ssh/ssh_config that reads
# the address from addr_file (builder-line prints it). The alias is for
# `ssh buildbox` as this user. A key or known_hosts owned by another user
# passes ssh's checks (authfile.c sshkey_perm_ok; hostfile.c has none).
#
# config.d holds ssh config and nothing else. ssh parses every file an
# `Include config.d/*` matches as config, so a known_hosts file in there
# breaks every ssh on the machine with "Bad configuration option".
key="$HOME/.ssh/buildbox_ed25519"
alias_file="$HOME/.ssh/config.d/buildbox"
known_hosts="$HOME/.ssh/buildbox.known_hosts"
addr_file="$HOME/.ssh/buildbox.addr"
user=nixbuilder

die() { echo "box: $*" >&2; exit 1; }

# -reconfigure because .terraform/ is per checkout and may remember a
# different backend path; it costs a second with the providers cached.
init() {
  [ -f "$tfvars" ] || die "$tfvars is missing; it sets budget_email, instance_type and availability_zone"
  tofu init -input=false -reconfigure -backend-config="path=$state_dir/terraform.tfstate" >/dev/null
}

# SSH is open to one address, re-read on every apply so a changed home
# address is followed.
ssh_cidr() {
  local ip
  ip="$(curl -fsS --max-time 10 https://checkip.amazonaws.com)" || die "could not read this machine's public address"
  echo "${ip}/32"
}

apply() { # running, then any extra tofu arguments
  local running="$1"
  shift
  tofu apply -input=false -auto-approve -var-file="$tfvars" -var "ssh_cidr=$(ssh_cidr)" -var "running=$running" "${type_vars[@]}" "$@"
}

# The types this run uses: those given, else the running box's, else
# none (instance_types' default), and says which. Sets types to the list,
# a repeat dropped and the order kept, and type_vars to the -var for tofu.
use_types() {
  local t list=() from="given"
  if [ "$#" -eq 0 ] && [ -s "$types_file" ]; then
    mapfile -t list <"$types_file"
    from="the running box's, from $types_file"
  else
    list=("$@")
  fi
  if [ "${#list[@]}" -eq 0 ]; then
    echo "box: instance types: instance_types' default (variables.tf)"
    return 0
  fi
  types=()
  for t in "${list[@]}"; do
    [[ $t =~ ^[a-z][a-z0-9-]*\.[a-z0-9]+$ ]] || die "not an instance type: '$t' (e.g. r6i.4xlarge)"
    [[ " ${types[*]} " == *" $t "* ]] || types+=("$t")
  done
  echo "box: instance types: ${types[*]} ($from)"
  type_vars=(-var "instance_types=[$(printf '"%s",' "${types[@]}" | sed 's/,$//')]")
}

# Why the fleet launched nothing, from its own error list: an instant
# fleet that launches nothing still applies cleanly.
fleet_errors() {
  local fleet
  fleet="$(tofu output -raw fleet_id 2>/dev/null)" && [ -n "$fleet" ] || { echo "no fleet in the state"; return; }
  aws ec2 describe-fleets --fleet-ids "$fleet" \
    --query 'Fleets[0].Errors[].ErrorCode' --output text 2>&1 | tr '\t' '\n' | sort | uniq -c | tr '\n' ' '
}

# A launch can find no instance: a zone may have no on-demand capacity
# for a type, and the account's 8-vCPU on-demand quota (L-1216C47A) can
# still count a box that is shutting down, so an up straight after a down
# may be refused. The fleet is then replaced and launched again, for at
# most three minutes.
apply_up() {
  local waited=0 pause replace=() log
  log="$(mktemp)"
  for pause in 20 30 40 50 40 0; do
    # Tested in the `if`: under `set -e`, a failing pipeline on its own
    # line exits the script before the retry is reached.
    if apply true "${replace[@]}" 2>&1 | tee "$log"; then
      instance_id >/dev/null && { rm -f "$log"; return 0; }
      echo "box: the fleet launched no instance: $(fleet_errors)"
    elif grep -qE 'VcpuLimitExceeded|InsufficientInstanceCapacity|no instances' "$log"; then
      echo "box: the fleet launch failed on quota or capacity: $(fleet_errors)"
    else
      rm -f "$log"
      die "apply failed (see above)"
    fi
    replace=("-replace=aws_ec2_fleet.builder[0]")
    [ "$pause" -gt 0 ] || break
    echo "box: launching again in ${pause}s (${waited}s waited of 180)"
    sleep "$pause"
    waited=$((waited + pause))
  done
  die "no instance after three minutes of retries"
}

instance_id() {
  local id
  id="$(tofu output -raw instance_id 2>/dev/null)" && [ -n "$id" ] || return 1
  echo "$id"
}

describe() {
  aws ec2 describe-instances --instance-ids "$1" \
    --query "Reservations[0].Instances[0].$2" --output text
}

# The ED25519 fingerprint the box prints on its own console at first
# boot. It reaches us over the AWS API, not over the network path SSH
# uses, so a scanned key that matches it is the box's key. Empty until
# the console output arrives, a minute or two after boot.
#
# The awk filters here and below read all their input rather than exit
# at the first match. An early exit leaves the command feeding them to
# die of SIGPIPE, and under `set -o pipefail` that fails the pipeline:
# a 34 KB console stopped `box up` with exit 141 (2026-11-07).
console_fingerprint() {
  aws ec2 get-console-output --instance-id "$1" --latest --query Output --output text 2>/dev/null \
    | tr -d '\r' \
    | awk '/BEGIN SSH HOST KEY FINGERPRINTS/ { on = 1; next }
           /END SSH HOST KEY FINGERPRINTS/   { on = 0 }
           on && $NF == "(ED25519)" && !seen { print $2; seen = 1 }'
}

fingerprint_of() { ssh-keygen -lf "$1" 2>/dev/null | awk '!seen { print $2; seen = 1 }'; }

# Every box has a new host key. The trusted key is the one whose
# fingerprint matches the console's. A file that already matches is left
# alone, so the wait loop does not rewrite it on every try. A scanned key
# that does not match is refused outright: something other than the box
# answered at its address.
trust_host_key() { # address, console fingerprint
  [ -s "$known_hosts" ] && [ "$(fingerprint_of "$known_hosts")" = "$2" ] && return 0
  local scanned tmp
  # Only the key line: ssh-keyscan also prints a `# host banner` line on
  # stdout.
  scanned="$(ssh-keyscan -t ed25519 "$1" 2>/dev/null | awk '$2 == "ssh-ed25519" && !seen { print $2, $3; seen = 1 }')"
  [ -n "$scanned" ] || return 1
  tmp="$(mktemp "$known_hosts.XXXXXX")"
  echo "buildbox $scanned" > "$tmp"
  if [ "$(fingerprint_of "$tmp")" != "$2" ]; then
    rm -f "$tmp"
    die "the key at $1 ($(fingerprint_of <(echo "x $scanned"))) is not the one on the box's console ($2); refusing it"
  fi
  mv "$tmp" "$known_hosts"
  echo "trusted the box's host key $2, matched against its console"
}

# HostKeyAlias files the host key under `buildbox` rather than under the
# address, so the alias and known_hosts name the box, not its address.
#
# ConnectTimeout keeps a dead address cheap to fall back from: if the
# alias outlives its box (`down` interrupted, or the instance failed),
# nix-daemon gives up after five seconds and builds locally.
write_alias() {
  mkdir -p "$(dirname "$alias_file")"
  printf '%s\n' \
    "Host buildbox" \
    "  HostName $1" \
    "  User $user" \
    "  IdentityFile $key" \
    "  IdentitiesOnly yes" \
    "  ConnectTimeout 5" \
    "  HostKeyAlias buildbox" \
    "  UserKnownHostsFile $known_hosts" \
    "  StrictHostKeyChecking yes" > "$alias_file"
}

ssh_builder() {
  ssh -F "$alias_file" -o BatchMode=yes -o ConnectTimeout=10 buildbox "$@"
}

case "${1:-}" in
  up)
    shift
    init
    use_types "$@"
    # Different types on a running box plan as an in-place update of its
    # fleet, whose effect on the instance is unmeasured; it could be
    # mid-check, so this is refused.
    if [ "$#" -gt 0 ] && instance_id >/dev/null; then
      have=""
      if [ -s "$types_file" ]; then have="$(tr '\n' ' ' <"$types_file" | sed 's/ $//')"; fi
      [ "${types[*]}" = "$have" ] || die "the box is up as ${have:-the default types}; \`just box down\` first, or \`just box up\` with no type to keep it"
    fi
    apply_up
    # Only now: a typed `up` that made no box must leave nothing that a
    # later plain `up` or `plan` would take for the running box's types.
    if [ "$#" -gt 0 ]; then printf '%s\n' "${types[@]}" >"$types_file"; fi
    id="$(instance_id)" || die "apply finished but the state names no instance"
    addr="$(describe "$id" PublicIpAddress)"
    [ "$addr" != None ] || die "the instance has no public address"
    echo "the fleet launched $id: $(describe "$id" InstanceType) in $(describe "$id" Placement.AvailabilityZone)"
    write_alias "$addr"
    echo "$addr" > "$addr_file.tmp" && mv "$addr_file.tmp" "$addr_file"
    echo "wrote $alias_file and $addr_file ($addr)"
    # The console fingerprint arrives a minute or two after boot, and
    # nixbuilder exists only once amazon-init's nixos-rebuild finishes.
    echo "waiting for the console's host key, then for $user to accept SSH..."
    fp=""
    for _ in $(seq 90); do
      [ -n "$fp" ] || fp="$(console_fingerprint "$id")"
      if [ -n "$fp" ] && trust_host_key "$addr" "$fp" && ssh_builder true 2>/dev/null; then
        echo "builder up at $addr, ${SECONDS}s after \`box up\` started"
        grep -qsE '^[[:space:]]*Include[[:space:]].*config\.d/(buildbox|\*)' "$HOME/.ssh/config" \
          || echo "add to ~/.ssh/config, at the top: Include config.d/buildbox"
        exit 0
      fi
      sleep 10
    done
    die "$user did not accept SSH within 15 minutes (console fingerprint: ${fp:-none yet})"
    ;;
  down)
    init
    use_types
    apply false
    rm -f "$alias_file" "$known_hosts" "$addr_file" "$types_file"
    echo "box destroyed; removed $alias_file, $known_hosts and $addr_file"
    ;;
  status)
    init
    id="$(instance_id)" || { echo "down: no box in the state"; exit 0; }
    echo "instance $id: $(describe "$id" State.Name), $(describe "$id" InstanceType) in $(describe "$id" Placement.AvailabilityZone), address $(describe "$id" PublicIpAddress)"
    ssh_builder df -h /nix/store || true
    ;;
  plan)
    shift
    init
    use_types "$@"
    tofu plan -input=false -var-file="$tfvars" -var "ssh_cidr=$(ssh_cidr)" -var "running=true" "${type_vars[@]}"
    ;;
  builder-line)
    init
    vcpus="$(tofu output -raw vcpus)"
    # No publicHostKey: every box has a new key, and the daemon checks it
    # against UserKnownHostsFile, which `up` writes. ConnectTimeout does
    # not reach a ProxyCommand, so socat carries the connect timeout; it
    # has no idle timeout, which a quiet build would trip.
    cat <<EOF
# NixOS: send this machine's builds to the box, then nixos-rebuild switch.
# The block is static, so /etc/ssh/ssh_config stays root-owned; the box's
# current address comes from $addr_file at each connect.
programs.ssh.extraConfig = ''
  Host buildbox
    User $user
    IdentityFile $key
    IdentitiesOnly yes
    HostKeyAlias buildbox
    UserKnownHostsFile $known_hosts
    StrictHostKeyChecking yes
    ProxyCommand \${pkgs.socat}/bin/socat - TCP:\$(cat $addr_file):%p,connect-timeout=5
'';
nix.distributedBuilds = true;
nix.buildMachines = [{
  hostName = "buildbox";
  sshUser = "$user";
  protocol = "ssh-ng";
  sshKey = "$key";
  system = "x86_64-linux";
  maxJobs = $vcpus;
  speedFactor = 2;
  supportedFeatures = [ "big-parallel" "benchmark" ];
}];
nix.settings.builders-use-substitutes = true;
EOF
    ;;
  *)
    die "usage: just box up [type...]|down|status|plan [type...]|builder-line"
    ;;
esac
