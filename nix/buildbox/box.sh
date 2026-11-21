#!/usr/bin/env bash
# Drives the remote builder (plan 281, BUILDBOX). `just box <action>`
# runs this inside `nix develop .#buildbox`, which carries aws and tofu.
#
#   up [type...]    create the builder, trust its host key and its kwike
#                   certificate, and point the `buildbox` SSH alias at
#                   its address; a box someone stopped by hand is started
#                   instead. The idle auto-down terminates the box, disk
#                   included (idle.sh, main.tf), so the next `up` after
#                   it makes a new one.
#   down            destroy it, disk included, terminate any burl-buildbox
#                   the state does not name (AWS purges an old fleet),
#                   remove the alias, and stop trusting its kwike
#                   certificate
#   status          whether it is up, stopped or gone, its address, and
#                   its disk
#   plan [type...]  show what `up` would change, and apply nothing
#   builder-line    the NixOS lines that send this machine's builds to it
#
# A type (`just box up r6i.4xlarge`, or several, tried in order) replaces
# instance_types' default for this box, so the box can be sized for the
# plans being checked (plan 281, BUILDBOX per-plan provisioning). With no
# type, `up` and `plan` use the types the running box was made with, or
# the default when none is up.
set -euo pipefail

# This script's own path, for `up` to run itself again (rerun_up).
self="$(readlink -f "$0")"
cd "$(dirname "$self")"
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

# kwike (plan 1272): the box's kwike daemon serves its events over mTLS on
# kwike_port (variables.tf's kwike_port; box-kwike-spec.sh holds the two
# equal). This machine's identity is in kwike_tls, and the box's
# certificate, once trusted, is trusted/buildbox.pem there (`buildbox`
# is only the name it is trusted under). The certificate names the
# hostname the box had when it made it: on EC2 the instance's internal
# name (ip-172-31-…compute.internal), never an address the laptop can
# reach, and not `buildbox`, whatever the configuration says (measured on
# the live box, 2026-11-08). So a reader takes the name off the trusted
# certificate (kwike_peer_name) and gives curl the box's address for it:
#
#   n=$(openssl x509 -noout -ext subjectAltName -in ~/.kwike/tls/trusted/buildbox.pem \
#         | grep -o 'DNS:[^,]*' | sed 's/^DNS://' | grep -vx localhost | head -1)
#   curl --resolve $n:18472:$(cat ~/.ssh/buildbox.addr) \
#     --cert ~/.kwike/tls/cert.pem --key ~/.kwike/tls/key.pem \
#     --cacert ~/.kwike/tls/trusted/buildbox.pem \
#     "https://$n:18472/events?types=buildbox.stat"
kwike_tls="$HOME/.kwike/tls"
kwike_name=buildbox
kwike_port=18472

# The name a client must use for the box: the first DNS name the trusted
# certificate carries that is not localhost. Empty when nothing is
# trusted.
kwike_peer_name() {
  { openssl x509 -noout -ext subjectAltName -in "$kwike_tls/trusted/$kwike_name.pem" 2>/dev/null || true; } \
    | { grep -o 'DNS:[^,]*' || true; } | sed 's/^DNS://' | { grep -vx localhost || true; } | head -1
}
# How many times, 10 s apart, `up` looks for the box's kwike certificate
# once SSH answers. The daemon starts with the rest of the box's
# services, so it is usually there at the first look.
kwike_tries=6

die() { echo "box: $*" >&2; exit 1; }

# Every temp file this run makes is listed here when it is made and
# removed on the way out, however the run ends: a run that fails, or is
# killed, between writing one and moving it into place left it behind
# (burl-support-3 found ~/.ssh/.buildbox-alias.* after a failed run and a
# SIGTERM). bash runs the EXIT trap when a TERM or HUP ends it too
# (bash 5.3, measured: the trap ran, exit in under 10 ms). No trap of its
# own is set for those signals: one would make bash wait for the
# foreground command first, tofu for up to 120 s on the state lock or
# `aws ec2 wait` for minutes (burl-support-3). A file already moved into
# place is no longer at its temp path, and removing it there is a no-op.
held_tmps=()
remove_held_tmps() { [ "${#held_tmps[@]}" -eq 0 ] || rm -f "${held_tmps[@]}"; }
trap remove_held_tmps EXIT

# Two `up`s at once (the boxcheck wake beside a manual one) share one
# tofu state, and tofu takes a lock on it. Without -lock-timeout the
# second dies at once with "Error acquiring the state lock" (measured,
# OpenTofu 1.12.5, local backend: rc 1 without it, both rc 0 with
# -lock-timeout=30s), so every apply and plan waits for it.
lock_timeout=-lock-timeout=120s

# -reconfigure because .terraform/ is per checkout and may remember a
# different backend path; it costs a second with the providers cached.
# Two `up`s from one checkout would run it in one .terraform/ at once, so
# it runs under a lock beside the state.
init() {
  [ -f "$tfvars" ] || die "$tfvars is missing; it sets budget_email, instance_type and availability_zone"
  ensure_kwike_identity
  flock "$state_dir/.init.lock" tofu init -input=false -reconfigure -backend-config="path=$state_dir/terraform.tfstate" >/dev/null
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
  # Read once per run. apply_up calls this inside a pipeline, a subshell,
  # so it reads the address first and this only reuses it; set here, it
  # would be lost to every message after.
  [ -n "$applied_cidr" ] || applied_cidr="$(ssh_cidr)"
  tofu apply -input=false -auto-approve "$lock_timeout" -var-file="$tfvars" -var "ssh_cidr=$applied_cidr" -var "running=$running" "${type_vars[@]}" "$@"
}
applied_cidr=""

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
    # A hyphen after the dot too: `c7i.metal-24xl` (plan 281 BUILDBOX N4).
    [[ $t =~ ^[a-z][a-z0-9-]*\.[a-z0-9-]+$ ]] || die "not an instance type: '$t' (e.g. r6i.4xlarge)"
    [[ " ${types[*]} " == *" $t "* ]] || types+=("$t")
  done
  # Only types given here are judged. The running box's came from an up
  # that passed, and `down` reads them too: a rule added since must never
  # stand between a person and destroying the box.
  if [ "$from" = given ]; then
    for t in "${types[@]}"; do standard_family "$t" || die "$t is not a standard instance family. vcpu_quota (variables.tf) is the Standard on-demand quota, L-1216C47A, which counts only A, C, D, H, I, M, R, T and Z types; $t's family has a quota of its own that this box does not check, so it is refused rather than checked against the wrong number"; done
    one_vcpu_count "${types[@]}"
  fi
  echo "box: instance types: ${types[*]} ($from)"
  type_vars=(-var "instance_types=[$(printf '"%s",' "${types[@]}" | sed 's/,$//')]")
}

# Whether TYPE is counted by L-1216C47A, "Running On-Demand Standard (A,
# C, D, H, I, M, R, T, Z) instances" (plan 281 BUILDBOX N3: a g5 passed the
# quota check, against a quota that does not count it). Some families
# begin with one of those letters and have a quota of their own: HPC, DL,
# Inferentia, Trainium and Mac.
standard_family() {
  case ${1%%.*} in
    hpc* | dl* | inf* | trn* | mac*) return 1 ;;
    [acdhimrtz]*) return 0 ;;
    *) return 1 ;;
  esac
}

# Refuses TYPES whose vCPU counts differ, in one message naming each type
# with its count (plan 281 BUILDBOX N1). main.tf refuses the same list at
# plan time, but with two preconditions at once when one type is also
# over the quota, and neither names the odd type. If AWS cannot be asked,
# this says so and leaves the refusal to main.tf.
one_vcpu_count() {
  local out rc=0
  [ "$#" -gt 1 ] || return 0
  out="$(aws ec2 describe-instance-types --instance-types "$@" \
    --query 'InstanceTypes[].[InstanceType,VCpuInfo.DefaultVCpus]' --output text 2>&1)" || rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "box: could not read the types' vCPU counts ($out); main.tf checks them at plan time" >&2
    return 0
  fi
  [ "$(awk 'NF == 2 { print $2 }' <<<"$out" | sort -u | wc -l)" -le 1 ] && return 0
  die "these instance types have different vCPU counts: $(awk 'NF == 2 { printf "%s%s %s", sep, $1, $2; sep = ", " }' <<<"$out"). nix sends the box a fixed number of jobs, so give types of one count"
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
apply_up() { # [-replace=...]: replace from the first apply, not only on a retry
  local waited=0 pause replace=("$@") log
  log="$(mktemp)"
  held_tmps+=("$log")
  applied_cidr="$(ssh_cidr)"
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

# The state of the instance the state names: running, stopped (by hand;
# the idle auto-down, idle.sh, terminates), stopping, pending, terminated, shutting-down, or
# gone. Empty when no instance is named.
#
# Gone means AWS says so: InvalidInstanceID.NotFound, or an answer with no
# reservation. Any other failure to read the state (throttling, an expired
# SSO token, no network) returns 1 with AWS's error as its output, and each
# caller says what that means where it is. Before `up` has changed
# anything it stops: an unread state is not a missing box, and the gone
# branch replaces the fleet, which terminates whatever instance it holds
# (burl-support-3, 2026-11-07). Inside a wait it keeps waiting.
instance_state() {
  local id s rc=0
  id="$(instance_id)" || return 0
  s="$(describe "$id" State.Name 2>&1)" || rc=$?
  if [ "$rc" -ne 0 ]; then
    case $s in
      *InvalidInstanceID.NotFound*) echo gone; return 0 ;;
    esac
    echo "$s"
    return 1
  fi
  [ -n "$s" ] && [ "$s" != None ] || s=gone
  echo "$s"
}

# Names every burl-buildbox AWS holds that the state does not (plan 281,
# ORPHANBOX). On 2026-11-17 a stopped m7a.2xlarge from that morning sat
# beside the state's running box, untracked and billing, and fleet-watch
# read it as the box. Every box carries Name=burl-buildbox (main.tf, the
# launch template's tag_specifications); an orphan is one not terminated
# whose id is not the state's. Each goes to stderr as a line starting
# "box: ORPHAN", with the exact command to terminate them. Nothing here
# terminates anything, and nothing refuses: an orphan costs money, and a
# refusal in `up` would stop the boxcheck wake and every lane's builds
# (burl-coordinator's ruling). A listing that fails says it could not
# look and changes nothing.
#
# `name_orphans terminating` is the same listing for terminate_orphans,
# which acts on it: it leaves out the two lines that tell a person to
# terminate. Either way, the ids it would name are left in orphan_ids.
orphan_ids=()
name_orphans() {
  local own out rc=0 id st ty lt now launched
  local orphans=()
  orphan_ids=()
  own="$(instance_id 2>/dev/null)" || own=""
  now="$(date +%s)"
  out="$(aws ec2 describe-instances \
    --filters Name=tag:Name,Values=burl-buildbox Name=instance-state-name,Values=pending,running,stopping,stopped \
    --query 'Reservations[].Instances[].[InstanceId,State.Name,InstanceType,LaunchTime]' --output text 2>&1)" || rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "box: could not list the burl-buildbox instances AWS holds, so none was checked for an orphan: $out" >&2
    return 0
  fi
  while read -r id st ty lt; do
    [ -n "$id" ] && [ "$id" != None ] || continue
    [ "$id" != "$own" ] || continue # rule:ownbox
    # A box another `up` (or the boxcheck wake) is launching right now is
    # in AWS before it is in the state: the state is saved only when the
    # fleet's create returns, and this reads it without the apply's lock.
    # So one launched in the last 10 minutes is named as maybe in flight,
    # and left out of the terminate line, which would otherwise name the
    # box a lane is about to build on (burl-support, F1 on ORPHANBOX).
    launched="$(date -d "$lt" +%s 2>/dev/null)" || launched=0
    if [ "$launched" -gt 0 ] && [ $((now - launched)) -lt 600 ]; then # rule:inflight
      echo "box: ORPHAN? $id ($st, $ty, launched $lt, $((now - launched)) s ago) is not in the state yet; it may be a box an \`up\` is launching now, so it is left out of the terminate line. Still here in 10 minutes, it is an orphan" >&2
      continue
    fi
    orphan_ids+=("$id")
    [ "${1:-}" != terminating ] || continue
    echo "box: ORPHAN $id ($st, $ty, launched $lt) is a burl-buildbox AWS holds and the state does not name; it bills, and nothing here uses it" >&2
    orphans+=("$id")
  done <<<"$out"
  [ "${#orphans[@]}" -gt 0 ] || return 0
  echo "box: ORPHAN to terminate after checking, by Paul or the coordinator (a lane never runs it): aws ec2 terminate-instances --profile $AWS_PROFILE --region $AWS_REGION --instance-ids ${orphans[*]}" >&2
}

# `down` ends by terminating every burl-buildbox AWS holds that the state
# does not name (BOXTERM AC7). destroying the fleet terminates the box only
# while AWS still holds the fleet: an instant fleet is purged after a few
# days, tofu then drops it from the state at its next refresh, and `down`
# planned nothing and printed "box destroyed" over a running box
# (2026-11-21, i-0a739afc598fe9cac, launched 2026-11-17). Run after the
# apply, the state names no instance, so whatever the listing finds is
# not the box `down` just destroyed. A box launched in the last 10
# minutes is an `up` in flight, as in name_orphans, and is left alone.
terminate_orphans() {
  local id out
  name_orphans terminating
  [ "${#orphan_ids[@]}" -gt 0 ] || return 0
  out="$(aws ec2 terminate-instances --instance-ids "${orphan_ids[@]}" --query "TerminatingInstances[].[InstanceId,CurrentState.Name]" --output text 2>&1)" || {
    echo "box: could not terminate ${orphan_ids[*]}: $out" >&2
    return 1
  }
  for id in "${orphan_ids[@]}"; do
    echo "box: terminated $id, a burl-buildbox the state did not name (AWS had purged its fleet, or it was made by another state)"
  done
}

# Starts a box that was stopped by hand (the idle auto-down terminates
# since 2026-11-21, so this is no longer the usual wake; before it, 09e67181
# stopped the box and this was). Its disk, nix store and host key are kept; its
# public address is not. Measured on 2026-11-07: running 9 s after
# start-instances, nixbuilder SSH 30 s after, same instance id, same host
# key, a new address, and `tofu plan` finding no changes. Fails when AWS
# refuses the start; on-demand capacity can be short for the box's type
# in its zone.
start_box() { # id
  echo "box: $1 is stopped; starting it"
  aws ec2 start-instances --instance-ids "$1" >/dev/null || return 1
  aws ec2 wait instance-running --instance-ids "$1"
}

# SSH is open to this machine's address only, so a started box has to be
# told the current one: this machine may have changed networks since the
# box was made. Only the security group is applied. A full apply would
# also take any change to the launch template, which on a box that exists
# is an in-place update of its fleet, with an effect on the instance that
# has not been measured.
open_ssh() {
  apply true -target=aws_security_group.builder >/dev/null
  echo "box: SSH open to $applied_cidr"
}

# Waits for nixbuilder to accept SSH at the box's address, with the host
# key known_hosts already holds (a started box keeps its key). The state
# is read again each time round. A box that stops while this waits (its
# idle timer, a console stop) is not waited on for minutes: `up` is run
# again from the top, once, and starts it.
wait_for_ssh() { # address, how it got here
  local s
  for _ in $(seq 60); do
    if ssh_builder true 2>/dev/null; then
      echo "builder up at $1, ${SECONDS}s after \`box up\` started ($2)"
      up_done "$1"
    fi
    read_state_while_waiting
    s=$waited_state
    case $s in
      running | pending | unknown) ;;
      stopped | stopping) rerun_up "the box went $s while this waited for SSH" ;;
      *) die "the box went $s while this waited for SSH" ;;
    esac
    sleep 5
  done
  die "$user did not accept SSH at $1 within 5 minutes ($2), with SSH open to $applied_cidr and the host key in $known_hosts$(unread_note)"
}

# The box's state, read while waiting for SSH, into `waited_state`: an
# unread state means wait on (`unknown`), and the first time it went
# unread and the latest error are kept for the deadline's message, which
# would otherwise blame SSH for what was, say, an expired token
# (burl-support-3: 5 and 15 minutes of it, the cause only in the per-try
# lines). A good read clears them. They are this process's variables,
# not a file: two `up`s at once (the boxcheck wake beside a manual one)
# shared a file, and one's message carried the other's error, 1 run in 5
# (burl-support-3).
unread_since=""
unread_error=""
read_state_while_waiting() {
  local s
  if s="$(instance_state)"; then
    unread_since=""
    unread_error=""
    waited_state=$s
    return 0
  fi
  echo "box: could not read the box's state ($s); still waiting for SSH" >&2
  [ -n "$unread_since" ] || unread_since="$(date -u +%H:%M:%SZ)"
  unread_error=$s
  waited_state=unknown
}

# The deadline message's note on an unread state, when there is one.
unread_note() {
  [ -n "$unread_since" ] || return 0
  printf ' (the box'"'"'s state could not be read since %s: %s)' "$unread_since" "$unread_error"
}

# Runs `up` again from the top, at most once, for a box whose state
# changed under it.
rerun_up() { # why
  [ -z "${BOX_UP_RERUN:-}" ] || die "$1, a second time; stopping"
  echo "box: $1; running \`up\` again"
  BOX_UP_RERUN=1 exec bash "$self" up "${up_args[@]}"
}

# Points the alias and the address file at the box, as root's
# ProxyCommand reads it.
point_at() { # address
  write_alias "$1"
  # A temp file of this process's own: two `up`s at once (the boxcheck
  # wake beside a manual one) shared `$addr_file.tmp`, and one's `mv`
  # found the other had already moved it, which ended that `up` under
  # `set -e` (burl-support-3's C2 shape, 2026-11-08).
  local tmp
  tmp="$(mktemp "$addr_file.XXXXXX")"
  held_tmps+=("$tmp")
  chmod 644 "$tmp"
  echo "$1" > "$tmp" && mv "$tmp" "$addr_file"
  echo "wrote $alias_file and $addr_file ($1)"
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
  held_tmps+=("$tmp")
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
  local tmp
  mkdir -p "$(dirname "$alias_file")"
  # Written whole, then moved into place, so neither a second `up` nor an
  # ssh reading the alias meanwhile sees half a file. The temp file is in
  # the directory above config.d, never in it: `Include config.d/*` reads
  # every file there as ssh config.
  tmp="$(mktemp "$(dirname "$(dirname "$alias_file")")/.buildbox-alias.XXXXXX")"
  held_tmps+=("$tmp")
  chmod 644 "$tmp"
  printf '%s\n' \
    "Host buildbox" \
    "  HostName $1" \
    "  User $user" \
    "  IdentityFile $key" \
    "  IdentitiesOnly yes" \
    "  ConnectTimeout 5" \
    "  HostKeyAlias buildbox" \
    "  UserKnownHostsFile $known_hosts" \
    "  StrictHostKeyChecking yes" > "$tmp"
  mv "$tmp" "$alias_file"
}

ssh_builder() {
  ssh -F "$alias_file" -o BatchMode=yes -o ConnectTimeout=10 buildbox "$@"
}

# kwike for this machine: box.sh makes this machine's identity and
# trusts and untrusts the box's certificate with it. It is built from the
# flake's kwik-e-mart input when box.sh first needs it, not carried in the
# buildbox dev shell. The boxcheck wake enters that shell unattended
# (~/.claude/burl-buildslot.sh), and a shell that held kwike would have to
# fetch kwik-e-mart from git.sr.ht to start whenever the store lacked it
# (after a GC, on a fresh machine). With sr.ht down, every wake would
# fail, and with it every boxbuild and boxcheck (burl-support-3). Here,
# the build's out-link is a GC root, so later GCs keep kwike, and a build
# that fails falls back to the kwike that root holds. With neither, only
# the kwike steps are skipped, each saying so, and `up` goes on: builds
# need ssh, not kwike.
kwike_gcroot="$HOME/.local/state/burl-gcroots/buildbox-kwike"
kwike_bin=""
need_kwike() {
  [ -z "$kwike_bin" ] || return 0
  local repo sys err
  repo="$(cd "$(dirname "$self")/../.." && pwd)"
  err="$(mktemp)"
  held_tmps+=("$err")
  mkdir -p "$(dirname "$kwike_gcroot")"
  if sys="$(nix eval --raw --impure --expr builtins.currentSystem 2>>"$err")" \
    && nix build --out-link "$kwike_gcroot" "$repo#checks.$sys.burl-buildbox-kwike" 2>>"$err"; then
    kwike_bin="$kwike_gcroot/bin/kwike"
    return 0
  fi
  if [ -x "$kwike_gcroot/bin/kwike" ]; then
    echo "box: kwike: WARNING: could not build kwike from the flake input kwik-e-mart (git.sr.ht/~ninjapanzer/kwike, pinned in flake.lock); using the one $kwike_gcroot holds. nix said: $(grep -E 'error' "$err" | tail -1)" >&2
    kwike_bin="$kwike_gcroot/bin/kwike"
    return 0
  fi
  echo "box: kwike: WARNING: could not build kwike from the flake input kwik-e-mart (git.sr.ht/~ninjapanzer/kwike, pinned in flake.lock), and none was built before. nix said: $(grep -E 'error' "$err" | tail -1)" >&2
  return 1
}
run_kwike() { "$kwike_bin" "$@"; }

# This machine's kwike identity. Its certificate goes into the box's user
# data (main.tf), so every plan and apply needs it; its key never leaves
# this machine. Made once: `kwike cert init` leaves an existing identity
# alone, and so does this, without building kwike to find that out.
ensure_kwike_identity() {
  [ -s "$kwike_tls/cert.pem" ] && [ -s "$kwike_tls/key.pem" ] && return 0
  need_kwike || die "kwike: this machine has no kwike identity in $kwike_tls, and kwike could not be built to make one (above); main.tf needs its certificate"
  run_kwike cert init --tls-dir "$kwike_tls" >/dev/null
  echo "box: made this machine's kwike identity in $kwike_tls ($(kwike_fingerprint_of <"$kwike_tls/cert.pem"))"
}

# kwike's fingerprint of a PEM certificate on stdin: sha256 of its DER,
# as lower-case hex (internal/cert/cert.go, Fingerprint). Empty, never the
# hash of nothing, when stdin holds no certificate.
#
# This and the two readers below fail quietly, reading as empty: each one
# ends in `|| true`. trust_kwike, their caller, runs under up_done's
# `|| true`, which turns `set -e` off for its whole body, so every step
# there that can fail is checked where it is written, not by `set -e`.
kwike_fingerprint_of() {
  { openssl x509 -noout -fingerprint -sha256 2>/dev/null || true; } \
    | sed -n 's/^.*Fingerprint=//p' | tr -d ':' | tr 'A-F' 'a-f' | sed 's/^/sha256:/'
}

# The fingerprint the box prints on its console at every boot
# (configuration.nix.tftpl, kwike-console-fingerprint), the latest one.
# Like the ssh host key's, it reaches us over the AWS API, not over the
# network path the certificate does. Empty until the console has it.
console_kwike_fingerprint() {
  { aws ec2 get-console-output --instance-id "$1" --latest --query Output --output text 2>/dev/null || true; } \
    | tr -d '\r' \
    | awk '/BEGIN KWIKE CERT FINGERPRINT/ { on = 1; next }
           /END KWIKE CERT FINGERPRINT/   { on = 0 }
           on && match($0, /sha256:[0-9a-f]+/) { fp = substr($0, RSTART, RLENGTH) }
           END { print fp }'
}

# The certificate the box's kwike daemon serves, as PEM, the way
# ssh-keyscan reads a host key: the server sends it before it asks for
# ours, so no client certificate is needed to read it. Empty when nothing
# answers.
served_kwike_cert() { # address
  { timeout 10 openssl s_client -connect "$1:$kwike_port" </dev/null 2>/dev/null || true; } \
    | { openssl x509 2>/dev/null || true; }
}

# Whether the box runs kwike, asked over the ssh `up` has just proven:
# yes or no from the box, or nothing when ssh itself failed (its 255, or
# no answer). The question is whether the unit file exists, which NixOS
# links into /etc/systemd/system for every unit it defines; `systemctl
# cat` was not used, since it exits 1 both for a missing unit and for a
# systemd that did not answer (burl-support-3).
kwike_unit_file=/etc/systemd/system/kwike-daemon.service
box_runs_kwike() {
  local out
  out="$(ssh_builder "if [ -e $kwike_unit_file ]; then echo yes; else echo no; fi" 2>/dev/null)" || out=""
  case $out in
    yes | no) echo "$out" ;;
    *) echo "" ;;
  esac
}

# Trusts the box's kwike certificate, as trust_host_key trusts its ssh
# key: the certificate the box serves is trusted when its fingerprint
# matches the one on the box's console, and refused outright when it does
# not. One already trusted that the box still serves (a box started from
# stopped keeps its disk, and so its certificate) is left alone.
#
# Returns 1, with a warning, when no certificate or no console fingerprint
# turns up in kwike_tries looks, or when kwike cannot be built or cannot
# trust the certificate. `up` then carries on: builds go over ssh and do
# not need kwike, and the boxcheck wake must not fail on it.
trust_kwike() { # address, instance id
  local pem="" fp="" console="" tmp has seen trusted="$kwike_tls/trusted/$kwike_name.pem"
  # A box made before kwike (plan 1272) has no daemon and never will
  # until it is made again: its configuration came with its launch. Each
  # look below would then wait out a dropped connect, about 20 s, six
  # times, on every `up` and every boxcheck wake (burl-support-3). So the
  # box is asked first. Only a clear "no" skips: an ssh that fails here
  # is not an answer, and the looks go ahead.
  has="$(box_runs_kwike)"
  if [ "$has" = no ]; then
    echo "box: kwike: this box predates kwike (no kwike-daemon unit); nothing to trust until \`just box down\` and \`just box up\` make it again"
    return 0
  fi
  for _ in $(seq "$kwike_tries"); do
    pem="$(served_kwike_cert "$1")"
    fp="$(printf '%s\n' "$pem" | kwike_fingerprint_of)"
    if [ -n "$fp" ]; then
      if [ -s "$trusted" ] && [ "$(kwike_fingerprint_of <"$trusted")" = "$fp" ]; then
        echo "box: kwike: the box serves the certificate already trusted ($fp)"
        return 0
      fi
      console="$(console_kwike_fingerprint "$2")"
      if [ -n "$console" ]; then
        [ "$console" = "$fp" ] \
          || die "kwike: the certificate at $1:$kwike_port ($fp) is not the one on the box's console ($console); refusing it"
        need_kwike || { echo "box: kwike: WARNING: the box's certificate $fp matches its console, but there is no kwike here to trust it with (above)." >&2; return 1; }
        tmp="$(mktemp)"
        held_tmps+=("$tmp")
        printf '%s\n' "$pem" >"$tmp"
        if ! run_kwike cert trust "$kwike_name" --cert "$tmp" --yes --tls-dir "$kwike_tls" >/dev/null; then
          echo "box: kwike: WARNING: \`kwike cert trust\` failed for the box's certificate $fp (it matches the console); nothing is trusted." >&2
          return 1
        fi
        local name
        name="$(kwike_peer_name)"
        if [ -n "$name" ]; then
          echo "box: kwike: trusted the box's certificate $fp, matched against its console; it names the box $name"
        else
          echo "box: kwike: trusted the box's certificate $fp, matched against its console; WARNING: it names no host but localhost, so the box's events cannot be read by name" >&2
        fi
        return 0
      fi
    fi
    sleep 10
  done
  # What happened, as it happened: the console is read only once the box
  # serves a certificate to compare it with.
  if [ -z "$fp" ]; then
    seen="nothing was served at $1:$kwike_port in $kwike_tries looks, so the console was not read"
  else
    seen="the box serves $fp, and its console showed no kwike fingerprint in $kwike_tries looks"
  fi
  [ "$has" = yes ] || seen="$seen; asking the box over ssh whether it runs kwike failed, so this fell back to looking anyway"
  echo "box: kwike: WARNING: the box's kwike certificate was not trusted: $seen. Builds are unaffected; the box's events cannot be read until \`just box up\` trusts it." >&2
  return 1
}

# Stops trusting a box's kwike certificate: at `down`, and before `up`
# makes a new box, whose certificate is new. A failed trust after that
# leaves nothing trusted, rather than the old box's certificate. Trusting
# is a file in trusted/, so with no kwike to hand the file is removed
# directly; a removal that fails is a warning, never the end of `up`.
untrust_kwike() {
  local trusted="$kwike_tls/trusted/$kwike_name.pem"
  [ -e "$trusted" ] || return 0
  if need_kwike 2>/dev/null && run_kwike cert untrust "$kwike_name" --tls-dir "$kwike_tls" >/dev/null; then
    :
  elif ! rm -f "$trusted"; then
    echo "box: kwike: WARNING: could not stop trusting $trusted" >&2
    return 0
  fi
  echo "box: kwike: no longer trusting the old box's certificate"
}

# A new box, which has a new kwike certificate: the old box's is
# untrusted first, so a trust that then fails leaves nothing trusted.
new_box() { # [-replace=...]
  untrust_kwike
  apply_up "$@"
}

# The end of every `up` that reached the box over SSH.
up_done() { # address
  trust_kwike "$1" "$(instance_id)" || true
  exit 0
}

# box-kwike-spec.sh sources this file for its functions, with every
# command they reach stubbed, and runs none of the actions below.
[ -z "${BOX_SH_FUNCTIONS_ONLY:-}" ] || return 0

case "${1:-}" in
  up)
    shift
    up_args=("$@")
    init
    name_orphans
    state="$(instance_state)" || die "could not read the state of $(instance_id), so nothing was changed: $state"
    # A box the state names but AWS has terminated (or no longer knows) is
    # gone, whatever the state says, and its fleet is replaced. The types
    # file stays: a terminate is not a request for the default size, so the
    # new box is made the size the old one was, unless types are given.
    # Only `down` drops it (burl-coordinator, ruling burl-support-3's N5).
    replace_first=()
    case $state in
      terminated | shutting-down | gone)
        echo "box: the state's instance is $state; making a new box"
        replace_first=("-replace=aws_ec2_fleet.builder[0]")
        state=""
        ;;
    esac
    use_types "$@"
    # Different types on a box that exists, stopped included, plan as an
    # in-place update of its fleet, whose effect on the instance is
    # unmeasured; it could be mid-check, so this is refused.
    if [ "$#" -gt 0 ] && [ -n "$state" ]; then
      have=""
      if [ -s "$types_file" ]; then have="$(tr '\n' ' ' <"$types_file" | sed 's/ $//')"; fi
      [ "${types[*]}" = "$have" ] || die "the box is up as ${have:-the default types}; \`just box down\` first, or \`just box up\` with no type to keep it"
    fi
    if [ "$state" = stopping ]; then
      echo "box: the box is stopping; waiting for it to stop before starting it"
      aws ec2 wait instance-stopped --instance-ids "$(instance_id)"
      state="$(instance_state)" || die "the box stopped, but its state could not be read after, so it was not started: $state"
    fi
    started=""
    console_how="of the launch"
    if [ "$state" = pending ]; then
      echo "box: the box is starting; waiting for it to run"
      aws ec2 wait instance-running --instance-ids "$(instance_id)"
      started="already starting when this looked"
    elif [ "$state" = stopped ]; then
      if start_box "$(instance_id)"; then
        started="started from stopped"
      else
        echo "box: AWS refused to start $(instance_id); replacing it with a new box"
        replace_first=("-replace=aws_ec2_fleet.builder[0]")
      fi
    fi
    if [ -n "$started" ]; then
      id="$(instance_id)"
      addr="$(describe "$id" PublicIpAddress)"
      [ "$addr" != None ] || die "the started instance has no public address"
      point_at "$addr"
      open_ssh
      # The same disk, so the same host key: it is checked against
      # known_hosts as it stands, and a key that changed fails here rather
      # than being trusted.
      wait_for_ssh "$addr" "$started"
    fi
    # A box that is already running is reached, never re-applied. The
    # boxcheck wake runs `up` unattended whenever the box does not answer,
    # and a running box that does not answer is most often this machine on
    # a new address: SSH is opened to it (the security group alone) and
    # nothing else changes. A full apply would take any launch template
    # change as an in-place update of the running box's fleet, unmeasured.
    # A real change to the box goes through `down` and `up`; other types
    # are refused above (burl-coordinator, 2026-11-07).
    if [ "$state" = running ]; then
      id="$(instance_id)"
      addr="$(describe "$id" PublicIpAddress)"
      [ "$addr" != None ] || die "the running instance has no public address"
      point_at "$addr"
      open_ssh
      [ -s "$known_hosts" ] && wait_for_ssh "$addr" "already running"
      console_how="(already running, its key taken off the console)"
      # No host key on file (a new checkout of the state): it is trusted
      # off the console, as for a new box, below.
    else
      new_box "${replace_first[@]}"
      # Only now: a typed `up` that made no box must leave nothing that a
      # later plain `up` or `plan` would take for the running box's types.
      if [ "$#" -gt 0 ]; then
        tmp="$(mktemp "$types_file.XXXXXX")"
        held_tmps+=("$tmp")
        printf '%s\n' "${types[@]}" >"$tmp"
        mv "$tmp" "$types_file"
      fi
      id="$(instance_id)" || die "apply finished but the state names no instance"
      addr="$(describe "$id" PublicIpAddress)"
      [ "$addr" != None ] || die "the instance has no public address"
      echo "the fleet launched $id: $(describe "$id" InstanceType) in $(describe "$id" Placement.AvailabilityZone)"
      point_at "$addr"
    fi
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
        up_done "$addr"
      fi
      # The state is read again each time round: a box that stops while
      # this waits is started, not waited on for the whole 15 minutes.
      read_state_while_waiting
      s=$waited_state
      case $s in
        running | pending | unknown) ;;
        stopped | stopping) rerun_up "the box went $s while this waited for SSH" ;;
        *) die "the box went $s while this waited for SSH" ;;
      esac
      sleep 10
    done
    die "$user did not accept SSH within 15 minutes $console_how (console fingerprint: ${fp:-none yet}; SSH open to $applied_cidr)$(unread_note)"
    ;;
  down)
    init
    name_orphans
    use_types
    apply false
    terminate_orphans || die "an untracked box could not be terminated; the line above says which"
    untrust_kwike
    rm -f "$alias_file" "$known_hosts" "$addr_file" "$types_file"
    echo "box destroyed; removed $alias_file, $known_hosts and $addr_file"
    ;;
  status)
    init
    name_orphans
    id="$(instance_id)" || { echo "down: no box in the state"; exit 0; }
    state="$(instance_state)" || die "could not read the state of $id: $state"
    case $state in
      terminated | shutting-down | gone)
        echo "instance $id is $state: the box terminated itself when idle (or was terminated); the state names a box that is gone, and \`just box up\` makes a new box"
        exit 0
        ;;
      stopped | stopping)
        echo "instance $id: $state, $(describe "$id" InstanceType) in $(describe "$id" Placement.AvailabilityZone); \`just box up\` or the next box check starts it"
        exit 0
        ;;
    esac
    echo "instance $id: $state, $(describe "$id" InstanceType) in $(describe "$id" Placement.AvailabilityZone), address $(describe "$id" PublicIpAddress)"
    ssh_builder df -h /nix/store || true
    ;;
  plan)
    shift
    init
    use_types "$@"
    tofu plan -input=false "$lock_timeout" -var-file="$tfvars" -var "ssh_cidr=$(ssh_cidr)" -var "running=true" "${type_vars[@]}"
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
