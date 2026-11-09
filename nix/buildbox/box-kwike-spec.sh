#!/usr/bin/env bash
# shellcheck disable=SC1090,SC2034,SC2154,SC2119,SC2120,SC2329
# (box.sh is sourced from an argument, so shellcheck cannot see the
# variables this sets for it or reads from it, or that it calls the
# functions stubbed here: kwike_tries, kwike_port, aws, instance_id.)
#
# box-kwike-spec.sh BOX_SH STAT_SH VARIABLES_TF KWIKE_YAML: box.sh's kwike trust,
# against a real kwike daemon on loopback, with nothing else real
# (checks.burl-buildbox-kwike-trust, plan 1272 slice 1).
#
# It runs itself again inside a user, network and UTS namespace of its
# own: the network holds only loopback, so the daemon (and its bootstrap
# listener, which binds every interface) is reachable from nowhere else,
# and the hostname is an EC2 internal name, as the real box's is (not
# `buildbox`: the configuration once set that, and the image overrides it
# at runtime, so the certificate never carried it; measured on the live
# box, 2026-11-08). A harness named `buildbox` hid that. aws is a shell function that
# prints a console; ssh, tofu, systemctl and poweroff are never reached.
# Every TLS directory is under a temp dir. Exits 1 if any case goes
# wrong, naming it.
set -uo pipefail

if [ -z "${BOX_KWIKE_SPEC_INSIDE:-}" ]; then
  exec env BOX_KWIKE_SPEC_INSIDE=1 unshare --user --map-root-user --net --uts -- bash "$0" "$@"
fi

# Absolute: sourcing box.sh changes directory, and kwike watch runs
# stat.sh from the box's directory.
box_sh="$(readlink -f "$1")"
stat_sh="$(readlink -f "$2")"
variables_tf="$(readlink -f "$3")"
kwike_yaml="$(readlink -f "$4")"
ip link set lo up
box_host=ip-172-31-10-5.us-east-2.compute.internal
hostname "$box_host"

work="$(mktemp -d)"
failed=0
ok() { echo "ok: $1"; }
bad() { echo "FAIL: $1: $2"; failed=1; }

# box.sh's functions only. It sets -e, its own EXIT trap and HOME-based
# paths; each is replaced below.
export HOME="$work/home"
mkdir -p "$HOME"
BOX_SH_FUNCTIONS_ONLY=1 source "$box_sh"
set +e
daemon_pid=""
cleanup() {
  [ -z "$daemon_pid" ] || kill "$daemon_pid" 2>/dev/null
  remove_held_tmps
  rm -rf "$work"
}
trap cleanup EXIT
kwike_tls="$work/laptop/tls"
kwike_tries=2
# The box's address. Not 127.0.0.1: kwike's certificate names that address
# (internal/cert/cert.go), and the real box's public address is in no
# certificate, so reaching it by address alone must fail.
box_addr=127.0.0.2
sleep() { :; }
# kwike: the one on PATH, as if need_kwike had built it. nix is a
# function that records any call, and fails, unless an arm replaces it:
# nothing here should build anything by accident.
kwike_bin="$(command -v kwike)"
kwike_gcroot="$work/gcroots/buildbox-kwike"
nix_calls="$work/nix-calls"
nix() { echo "$*" >>"$nix_calls"; return 1; }

# The port box.sh uses is the one the security group and the box's
# firewall open.
tf_port="$(awk '/variable "kwike_port"/ { on = 1 } on && /default/ { print $3; exit }' "$variables_tf")"
if [ "$tf_port" = "$kwike_port" ]; then
  ok "box.sh's kwike_port $kwike_port is variables.tf's"
else
  bad "box.sh's kwike_port" "box.sh has $kwike_port, variables.tf $tf_port"
fi

# --- This machine's identity: made once, then left alone.
out="$(ensure_kwike_identity)"
fp1="$(kwike_fingerprint_of <"$kwike_tls/cert.pem")"
ensure_kwike_identity >/dev/null
fp2="$(kwike_fingerprint_of <"$kwike_tls/cert.pem")"
want_fp="$(kwike cert fingerprint --tls-dir "$kwike_tls")"
if [[ $out == *"made this machine's kwike identity"* ]] && [ -n "$fp1" ] && [ "$fp1" = "$fp2" ] && [ "$fp1" = "$want_fp" ]; then
  ok "the laptop identity is made once, and box.sh's fingerprint is kwike's ($fp1)"
else
  bad "the laptop identity" "first '$out', fingerprints $fp1 then $fp2, kwike says $want_fp"
fi
if grep -q 'PRIVATE KEY' "$kwike_tls/cert.pem"; then
  bad "the laptop's cert.pem, which main.tf puts in user data" "it holds a private key"
else
  ok "the laptop's cert.pem holds no private key"
fi
if [ -z "$(printf '' | kwike_fingerprint_of)" ]; then
  ok "no certificate has no fingerprint (not the hash of nothing)"
else
  bad "no certificate" "fingerprint '$(printf '' | kwike_fingerprint_of)'"
fi

# --- The box: what configuration.nix.tftpl's kwike-daemon does.
box="$work/box"
mkdir -p "$box"
kwike cert init --tls-dir "$box/tls" >/dev/null
install -m 644 "$kwike_tls/cert.pem" "$box/tls/trusted/laptop.pem"
box_fp="$(kwike cert fingerprint --tls-dir "$box/tls")"
sans="$(openssl x509 -noout -ext subjectAltName -in "$box/tls/cert.pem")"
if [[ $sans == *"DNS:$box_host"* ]] && [[ $sans != *"DNS:buildbox"* ]]; then
  ok "the box's certificate names its hostname, $box_host, and not buildbox"
else
  bad "the box's certificate" "SANs: $sans"
fi
# The box's config, where its units find it (XDG_CONFIG_HOME/kwike).
mkdir -p "$work/xdg/kwike"
cp "$kwike_yaml" "$work/xdg/kwike/kwike.yaml"
box_daemon() { # log file: the box's daemon, as its unit runs it
  (cd "$box" && HOME="$box" XDG_CONFIG_HOME="$work/xdg" exec kwike daemon --tls-dir "$box/tls" --tls-addr "$box_addr:$kwike_port" >"$1" 2>&1) &
  daemon_pid=$!
}
box_daemon "$work/daemon.log"
for _ in $(seq 100); do
  [ -S "$box/.kwike/daemon.sock" ] && served_kwike_cert $box_addr | grep -q 'BEGIN CERTIFICATE' && break
  command sleep 0.1
done
if [ -S "$box/.kwike/daemon.sock" ]; then
  ok "the box's daemon is up on $box_addr:$kwike_port, socket at .kwike/daemon.sock"
else
  bad "the box's daemon" "no socket; log: $(cat "$work/daemon.log")"
  exit 1
fi

# kwike.yaml turns mDNS off. A daemon run without it, the control, logs
# mDNS (announcing, or failing to announce) within a second or two; the
# box's must not, by the time it is serving.
ctl="$work/ctl"
mkdir -p "$ctl"
kwike cert init --tls-dir "$ctl/tls" >/dev/null
(cd "$ctl" && HOME="$ctl" XDG_CONFIG_HOME="$ctl/none" exec kwike daemon --tls-dir "$ctl/tls" --tls-addr "127.0.0.1:$((kwike_port + 1))" >"$work/ctl.log" 2>&1) &
ctl_pid=$!
for _ in $(seq 50); do
  grep -q mDNS "$work/ctl.log" && break
  command sleep 0.1
done
kill "$ctl_pid" 2>/dev/null
wait "$ctl_pid" 2>/dev/null
if ! grep -q mDNS "$work/ctl.log"; then
  bad "the mDNS control" "a daemon with no config logged no mDNS line, so its absence proves nothing: $(cat "$work/ctl.log")"
elif grep -q mDNS "$work/daemon.log"; then
  bad "kwike.yaml" "the box's daemon logged mDNS: $(grep mDNS "$work/daemon.log")"
else
  ok "the box's daemon runs with discovery off (the control logged: $(grep -m1 mDNS "$work/ctl.log" | cut -c1-80))"
fi

# The console, as aws prints it: kernel noise, the ssh host keys, then
# kwike's block. CONSOLE_FP is the fingerprint in it ("" for none yet).
aws_calls="$work/aws-calls"
aws() {
  echo "$*" >>"$aws_calls"
  printf '[    2.1] some kernel line\r\n-----BEGIN SSH HOST KEY FINGERPRINTS-----\r\n256 SHA256:abc root@buildbox (ED25519)\r\n-----END SSH HOST KEY FINGERPRINTS-----\r\n'
  if [ -n "$CONSOLE_FP" ]; then
    printf -- '-----BEGIN KWIKE CERT FINGERPRINT-----\r\n%s\r\n-----END KWIKE CERT FINGERPRINT-----\r\n' "$CONSOLE_FP"
  fi
}
instance_id() { echo i-spec; }
# box.sh asks the box over ssh whether it runs kwike before it looks for
# a certificate. KWIKE_UNIT is how ssh answers: yes or no; fail (ssh's
# 255, nothing printed); no-255 ("no" printed, then 255: a remote that
# answered and a connection that then broke); or local, which runs
# box.sh's own remote command here, against kwike_unit_file.
KWIKE_UNIT=yes
ssh_calls="$work/ssh-calls"
ssh_builder() {
  echo "$*" >>"$ssh_calls"
  case $KWIKE_UNIT in
    yes | no) echo "$KWIKE_UNIT" ;;
    no-255) echo no; return 255 ;;
    local) bash -c "$1" ;;
    *) return 255 ;;
  esac
}
trusted="$kwike_tls/trusted/buildbox.pem"

# A console with an earlier boot's block and a later one: the later wins.
CONSOLE_FP="sha256:0000"
got="$( { aws; CONSOLE_FP="$box_fp" aws; } | tr -d '\r' | awk '/BEGIN KWIKE CERT FINGERPRINT/ { on = 1; next }
           /END KWIKE CERT FINGERPRINT/   { on = 0 }
           on && match($0, /sha256:[0-9a-f]+/) { fp = substr($0, RSTART, RLENGTH) }
           END { print fp }')"
CONSOLE_FP="$box_fp"
if [ "$(console_kwike_fingerprint i-spec)" = "$box_fp" ] && [ "$got" = "$box_fp" ]; then
  ok "the console's fingerprint is read, the latest boot's"
else
  bad "the console's fingerprint" "read '$(console_kwike_fingerprint i-spec)', latest-of-two '$got', want $box_fp"
fi

# --- A console that disagrees: refused, nothing trusted. trust_kwike
# dies, so it runs in a subshell.
CONSOLE_FP="sha256:$(printf '%064d' 7)"
out="$( (trust_kwike $box_addr i-spec) 2>&1)"
rc=$?
if [ "$rc" != 0 ] && [[ $out == *"is not the one on the box's console"* ]] && [ ! -e "$trusted" ]; then
  ok "a certificate that is not the console's is refused, and nothing is trusted"
else
  bad "a certificate that is not the console's" "rc $rc, trusted file $([ -e "$trusted" ] && echo present || echo absent), output: $out"
fi

# --- No console fingerprint yet: not trusted, a warning, rc 1, not fatal.
CONSOLE_FP=""
out="$( (trust_kwike $box_addr i-spec; echo "rc=$?") 2>&1)"
if [[ $out == *"WARNING"* ]] && [[ $out == *"rc=1"* ]] && [ ! -e "$trusted" ]; then
  ok "no console fingerprint yet: a warning, rc 1, nothing trusted"
else
  bad "no console fingerprint yet" "$out"
fi

# --- The console agrees: trusted.
CONSOLE_FP="$box_fp"
out="$( (trust_kwike $box_addr i-spec) 2>&1)"
rc=$?
if [ "$rc" = 0 ] && [ -s "$trusted" ] && [ "$(kwike_fingerprint_of <"$trusted")" = "$box_fp" ]; then
  ok "the console's certificate is trusted: $out"
else
  bad "the console's certificate" "rc $rc, output: $out"
fi

# --- The AC's read: the laptop's certificate, the box's as the CA, and
# the name the trusted certificate carries, at the box's address. Then
# the controls.
peer="$(kwike_peer_name)"
if [ "$peer" = "$box_host" ]; then
  ok "the name taken from the trusted certificate is the box's hostname, $peer"
else
  bad "kwike_peer_name" "read '$peer', the box is $box_host"
fi
stat_url="https://$peer:$kwike_port/events?types=buildbox.stat"
read_box() { # extra curl arguments
  curl -sS --max-time 10 -o "$work/read.out" -w '%{http_code}' \
    --resolve "$peer:$kwike_port:$box_addr" --cacert "$trusted" "$@" "$stat_url" 2>"$work/read.err"
}
# The name this lane first assumed, `buildbox`, is refused: what the live
# box did (curl 60, no alternative certificate subject name matches).
code="$(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' --resolve "buildbox:$kwike_port:$box_addr" \
  --cacert "$trusted" --cert "$kwike_tls/cert.pem" --key "$kwike_tls/key.pem" \
  "https://buildbox:$kwike_port/events?types=buildbox.stat" 2>"$work/read.err")"
if [ "$code" != 200 ] && grep -qi 'subject name\|certificate' "$work/read.err"; then
  ok "the name buildbox, which the certificate does not carry, fails verification"
else
  bad "the name buildbox" "HTTP $code: $(cat "$work/read.err")"
fi
code="$(read_box --cert "$kwike_tls/cert.pem" --key "$kwike_tls/key.pem")"
if [ "$code" = 200 ]; then
  ok "the trusted laptop reads /events?types=buildbox.stat: HTTP $code"
else
  bad "the trusted laptop's read" "HTTP $code: $(cat "$work/read.err")"
fi

stranger="$work/stranger/tls"
kwike cert init --tls-dir "$stranger" >/dev/null
code="$(read_box --cert "$stranger/cert.pem" --key "$stranger/key.pem")"
if [ "$code" != 200 ]; then
  ok "a client the box does not trust is refused (curl: $(head -c 120 "$work/read.err"))"
else
  bad "a client the box does not trust" "HTTP 200"
fi
code="$(read_box)"
if [ "$code" != 200 ]; then
  ok "a client with no certificate is refused"
else
  bad "a client with no certificate" "HTTP 200"
fi
code="$(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' --cacert "$trusted" \
  --cert "$kwike_tls/cert.pem" --key "$kwike_tls/key.pem" \
  "https://$box_addr:$kwike_port/events?types=buildbox.stat" 2>"$work/read.err")"
if [ "$code" != 200 ] && grep -qiE 'certificate|SSL' "$work/read.err"; then
  ok "the box by address alone fails verification: why readers use a name"
else
  bad "the box by address alone" "HTTP $code: $(cat "$work/read.err")"
fi

# --- A stat, posted as the box's unit posts it, read back over mTLS.
fake="$work/fake"
mkdir -p "$fake"
printf '0.10 0.20 0.30 1/2 3\n' >"$fake/loadavg"
printf 'MemTotal:       5678 kB\nMemAvailable:   1234 kB\n' >"$fake/meminfo"
printf 'nixbld2        /nix/store/0123456789abcdfghijklmnpqrsvwxyz-burl-spec-0.1/bin/spec\n' >"$fake/ps"
stat_cmd="env LOADAVG=$fake/loadavg MEMINFO=$fake/meminfo STORE=$fake PS='cat $fake/ps' bash $stat_sh"
(cd "$box" && HOME="$box" kwike watch "$stat_cmd" --type buildbox.stat --once >"$work/watch.out" 2>&1)
read_box --cert "$kwike_tls/cert.pem" --key "$kwike_tls/key.pem" >/dev/null
if grep -q '"type":"buildbox.stat"' "$work/read.out" && grep -q '"builds":1,"jobs":\["burl-spec-0.1"\]' "$work/read.out" && grep -q '"mem_available_kb":1234,"mem_total_kb":5678' "$work/read.out"; then
  ok "a buildbox.stat posted by kwike watch is read back over mTLS"
else
  bad "a buildbox.stat read back" "watch: $(cat "$work/watch.out"); read: $(head -c 400 "$work/read.out")"
fi

# The same watch from a directory with no daemon socket: kwike would print
# the event and exit 0, reading as a pass. stat.sh fails first, so nothing
# is printed and nothing stored (burl-coordinator's condition (a)).
before="$(grep -o '"type":"buildbox.stat"' "$work/read.out" | wc -l)"
mkdir -p "$work/nosocket"
(cd "$work/nosocket" && HOME="$work/nosocket" kwike watch "$stat_cmd" --type buildbox.stat --once >"$work/watch-nosock.out" 2>"$work/watch-nosock.err")
read_box --cert "$kwike_tls/cert.pem" --key "$kwike_tls/key.pem" >/dev/null
after="$(grep -o '"type":"buildbox.stat"' "$work/read.out" | wc -l)"
# kwike watch keeps the command's stderr to itself and logs only "poll
# error: command failed: exit status 1", so stat.sh's reason is not in it.
if [ ! -s "$work/watch-nosock.out" ] && grep -q 'poll error: command failed' "$work/watch-nosock.err" && [ "$before" = "$after" ]; then
  ok "kwike watch with no daemon socket prints nothing and stores nothing ($after stat(s) before and after)"
else
  bad "kwike watch with no daemon socket" "stdout '$(cat "$work/watch-nosock.out")', stderr '$(cat "$work/watch-nosock.err")', stats $before then $after"
fi

# --- Already trusted and still served (a box started from stopped): left
# alone, without reading the console.
: >"$aws_calls"
CONSOLE_FP=""
out="$( (trust_kwike $box_addr i-spec) 2>&1)"
rc=$?
if [ "$rc" = 0 ] && [[ $out == *"already trusted"* ]] && [ ! -s "$aws_calls" ]; then
  ok "a certificate already trusted is kept without reading the console"
else
  bad "a certificate already trusted" "rc $rc, aws calls $(wc -l <"$aws_calls"), output: $out"
fi

# --- down, or a new box: untrusted; the read that worked is now refused.
out="$(untrust_kwike)"
code="$(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' --resolve "$peer:$kwike_port:$box_addr" \
  --cert "$kwike_tls/cert.pem" --key "$kwike_tls/key.pem" --capath "$kwike_tls/trusted" "$stat_url" 2>/dev/null)"
if [ ! -e "$trusted" ] && [[ $out == *"no longer trusting"* ]] && [ "$code" != 200 ]; then
  ok "untrust removes the box's certificate, and the read is refused after"
else
  bad "untrust" "file $([ -e "$trusted" ] && echo present || echo absent), HTTP $code, output: $out"
fi
out="$(untrust_kwike; echo "rc=$?")"
if [ "$out" = "rc=0" ]; then
  ok "untrust with nothing trusted is a quiet no-op"
else
  bad "untrust with nothing trusted" "$out"
fi

# --- A new box with a new certificate, on the same address: the old trust
# does not carry over; the console's new fingerprint is what is trusted.
CONSOLE_FP="$box_fp"
(trust_kwike $box_addr i-spec) >/dev/null 2>&1
old_fp="$(kwike_fingerprint_of <"$trusted")"
kill "$daemon_pid"
wait "$daemon_pid" 2>/dev/null
daemon_pid=""
rm -f "$box/tls/cert.pem" "$box/tls/key.pem"
kwike cert init --tls-dir "$box/tls" >/dev/null
new_fp="$(kwike cert fingerprint --tls-dir "$box/tls")"
box_daemon "$work/daemon2.log"
for _ in $(seq 100); do
  [ "$(served_kwike_cert $box_addr | kwike_fingerprint_of)" = "$new_fp" ] && break
  command sleep 0.1
done
code="$(read_box --cert "$kwike_tls/cert.pem" --key "$kwike_tls/key.pem")"
CONSOLE_FP="$new_fp"
untrust_kwike >/dev/null
out="$( (trust_kwike $box_addr i-spec) 2>&1)"
code2="$(read_box --cert "$kwike_tls/cert.pem" --key "$kwike_tls/key.pem")"
if [ "$old_fp" != "$new_fp" ] && [ "$code" != 200 ] && [ "$code2" = 200 ] && [ "$(kwike_fingerprint_of <"$trusted")" = "$new_fp" ]; then
  ok "a new box: the old trust reads HTTP $code, and after untrust and trust the new one reads HTTP $code2"
else
  bad "a new box" "old $old_fp new $new_fp, HTTP $code before, $code2 after; $out"
fi

# --- Whether the box runs kwike: the unit file, not `systemctl cat`
# (burl-support-3, 6). box.sh's own remote command, run here.
kwike_unit_file="$work/kwike-daemon.service"
KWIKE_UNIT=local
: >"$kwike_unit_file"
a="$(box_runs_kwike)"
rm -f "$kwike_unit_file"
b="$(box_runs_kwike)"
KWIKE_UNIT=no-255
c="$(box_runs_kwike)"
KWIKE_UNIT=fail
d="$(box_runs_kwike)"
if [ "$a" = yes ] && [ "$b" = no ] && [ -z "$c" ] && [ -z "$d" ]; then
  ok "the unit file present reads yes, absent no, and an ssh that fails reads as no answer, even after printing no"
else
  bad "whether the box runs kwike" "present '$a', absent '$b', no-then-255 '$c', 255 '$d'"
fi
# A box with the unit goes through the whole trust: the served
# certificate, matched against the console.
untrust_kwike >/dev/null
KWIKE_UNIT=local
: >"$kwike_unit_file"
CONSOLE_FP="$new_fp"
out="$( (trust_kwike "$box_addr" i-spec) 2>&1)"
if [[ $out == *"matched against its console"* ]] && [ "$(kwike_fingerprint_of <"$trusted")" = "$new_fp" ]; then
  ok "a box whose unit file exists is trusted the whole way"
else
  bad "a box whose unit file exists" "$out"
fi
KWIKE_UNIT=yes

# --- What the warning says (burl-support-3, 5): the console is read only
# once a certificate is served.
untrust_kwike >/dev/null
: >"$aws_calls"
out="$( (trust_kwike 192.0.2.1 i-spec) 2>&1)"
if [[ $out == *"nothing was served at 192.0.2.1:$kwike_port"*"so the console was not read"* ]] && [ ! -s "$aws_calls" ]; then
  ok "nothing served: the warning says the console was not read, and it was not"
else
  bad "nothing served" "aws calls $(wc -l <"$aws_calls"): $out"
fi
CONSOLE_FP=""
out="$( (trust_kwike "$box_addr" i-spec) 2>&1)"
if [[ $out == *"the box serves $new_fp, and its console showed no kwike fingerprint"* ]]; then
  ok "served but no console fingerprint: the warning says so"
else
  bad "served but no console fingerprint" "$out"
fi

# --- `kwike cert trust` that fails (burl-support-3, 3): a warning and
# rc 1, never "trusted" with nothing trusted.
# shellcheck disable=SC2016 # the stub's own $2 and $@, written literally
printf '#!/bin/sh\n[ "$2" = trust ] && exit 1\nexec %s "$@"\n' "$kwike_bin" >"$work/kwike-notrust"
chmod +x "$work/kwike-notrust"
real_kwike_bin="$kwike_bin"
kwike_bin="$work/kwike-notrust"
CONSOLE_FP="$new_fp"
out="$( (trust_kwike "$box_addr" i-spec; echo "rc=$?") 2>&1)"
kwike_bin="$real_kwike_bin"
if [[ $out == *"kwike cert trust\` failed"* ]] && [[ $out == *"rc=1"* ]] && [[ $out != *"trusted the box's certificate"* ]] && [ ! -e "$trusted" ]; then
  ok "a failed \`kwike cert trust\`: a warning, rc 1, nothing trusted, and no claim that it was"
else
  bad "a failed \`kwike cert trust\`" "$out"
fi

# --- A new box untrusts the old certificate before it is made
# (burl-support-3, 4). apply_up is stubbed to record what it found.
(trust_kwike "$box_addr" i-spec) >/dev/null 2>&1
apply_up() { [ -e "$trusted" ] && echo present >"$work/at-apply" || echo absent >"$work/at-apply"; echo "$*" >>"$work/at-apply"; }
before="$([ -e "$trusted" ] && echo present || echo absent)"
new_box "-replace=aws_ec2_fleet.builder[0]" >/dev/null 2>&1
if [ "$before" = present ] && [ "$(head -1 "$work/at-apply")" = absent ] && grep -q -- '-replace=aws_ec2_fleet.builder\[0\]' "$work/at-apply"; then
  ok "new_box: trusted before, untrusted by the time apply_up runs, its arguments passed on"
else
  bad "new_box" "before $before, at apply: $(tr '\n' ' ' <"$work/at-apply" 2>/dev/null)"
fi

# --- kwike for this machine (burl-support-3, 1): built from the flake
# into a GC root when first needed; a failed build falls back to the
# root's kwike, and with none the kwike steps warn, naming kwik-e-mart.
: >"$nix_calls"
ensure_kwike_identity >/dev/null
if [ ! -s "$nix_calls" ]; then
  ok "an identity that exists is used without building kwike"
else
  bad "an existing identity" "nix was run: $(cat "$nix_calls")"
fi
kwike_bin=""
out="$( (need_kwike; echo "rc=$?") 2>&1)"
if [[ $out == *"kwik-e-mart"* ]] && [[ $out == *"none was built before"* ]] && [[ $out == *"rc=1"* ]]; then
  ok "no kwike and no build: rc 1, and the warning names kwik-e-mart"
else
  bad "no kwike and no build" "$out"
fi
# Still no kwike, and a certificate trusted: untrust removes the file.
mkdir -p "$kwike_tls/trusted"
cp "$box/tls/cert.pem" "$trusted"
out="$( (untrust_kwike; echo "rc=$?") 2>&1)"
if [ ! -e "$trusted" ] && [[ $out == *"no longer trusting"* ]] && [[ $out == *"rc=0"* ]]; then
  ok "untrust with no kwike to hand removes the file itself"
else
  bad "untrust with no kwike" "file $([ -e "$trusted" ] && echo present || echo absent): $out"
fi
nix() { # a build that succeeds: the out-link, holding this kwike
  echo "$*" >>"$nix_calls"
  case $1 in
    eval) echo x86_64-linux ;;
    build) mkdir -p "$3/bin" && ln -sf "$real_kwike_bin" "$3/bin/kwike" ;;
  esac
}
kwike_bin=""
: >"$nix_calls"
need_kwike
if [ "$kwike_bin" = "$kwike_gcroot/bin/kwike" ] && grep -q 'build --out-link .*buildbox-kwike .*#checks.x86_64-linux.burl-buildbox-kwike' "$nix_calls"; then
  ok "kwike is built from checks.<system>.burl-buildbox-kwike into the GC root"
else
  bad "kwike built" "kwike_bin '$kwike_bin', nix: $(cat "$nix_calls")"
fi
nix() { echo "$*" >>"$nix_calls"; echo "error: Failed to fetch git repository 'https://git.sr.ht/~ninjapanzer/kwike'" >&2; return 1; }
kwike_bin=""
out="$(need_kwike 2>&1; echo "rc=$? bin=$kwike_bin")"
if [[ $out == *"kwik-e-mart"*"using the one"*"Failed to fetch git repository"* ]] && [[ $out == *"rc=0 bin=$kwike_gcroot/bin/kwike"* ]]; then
  ok "sr.ht down after a first build: the GC root's kwike, with a warning naming kwik-e-mart and nix's error"
else
  bad "sr.ht down after a first build" "$out"
fi
nix() { echo "$*" >>"$nix_calls"; return 1; }
kwike_bin="$real_kwike_bin"

# --- A certificate that names no host but localhost: trusted (the
# console agrees), but `up` says no name can reach it rather than
# printing an empty one (burl-support-3).
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 1 -subj /CN=x \
  -addext subjectAltName=DNS:localhost -keyout "$work/lo.key" -out "$work/lo.pem" >/dev/null 2>&1
lo_fp="$(kwike_fingerprint_of <"$work/lo.pem")"
out="$( (
  served_kwike_cert() { cat "$work/lo.pem"; }
  CONSOLE_FP="$lo_fp"
  untrust_kwike >/dev/null
  trust_kwike "$box_addr" i-spec
) 2>&1)"
if [[ $out == *"trusted the box's certificate $lo_fp"* ]] && [[ $out == *"names no host but localhost"* ]] && [[ $out != *"it names the box "* ]]; then
  ok "a certificate naming only localhost is trusted with a warning, not an empty name"
else
  bad "a certificate naming only localhost" "$out"
fi
untrust_kwike >/dev/null

# --- A box made before kwike, behind a firewall that drops the kwike
# port (NixOS drops by default): every connect waits out its timeout.
# openssl s_client is stubbed to hang past box.sh's `timeout 10`, and
# box.sh's own sleeps and tries are real here, so the time is what an
# `up` or a boxcheck wake would spend (burl-support-3, 2026-11-08).
# Red first: against c4551322's box.sh, which never asked, the "no" arm
# took the whole loop.
real_openssl="$(command -v openssl)"
mkdir -p "$work/dropbin"
# shellcheck disable=SC2016 # the stub's own $1 and $@, written literally
printf '#!/bin/sh\n[ "$1" = s_client ] && exec sleep 30\nexec %s "$@"\n' "$real_openssl" >"$work/dropbin/openssl"
chmod +x "$work/dropbin/openssl"
untrust_kwike >/dev/null
timed_trust() { # KWIKE_UNIT: prints seconds, then the output
  (
    unset -f sleep
    kwike_tries=6
    KWIKE_UNIT="$1"
    PATH="$work/dropbin:$PATH"
    start=$SECONDS
    out="$(trust_kwike 192.0.2.1 i-spec 2>&1)"
    rc=$?
    echo "$((SECONDS - start)) rc=$rc $out"
  )
}
read -r took rest <<<"$(timed_trust no)"
if [ "$took" -le 2 ] && [[ $rest == *"predates kwike"* ]] && [ ! -e "$trusted" ]; then
  ok "a box with no kwike unit: one line, in ${took}s, nothing trusted"
else
  bad "a box with no kwike unit" "took ${took}s: $rest"
fi
read -r took rest <<<"$(timed_trust fail)"
if [ "$took" -ge 100 ] && [[ $rest == *"fell back to looking anyway"* ]] && [ ! -e "$trusted" ]; then
  ok "ssh cannot answer: the old loop, ${took}s behind a dropping firewall, and the warning says it fell back"
else
  bad "ssh cannot answer" "took ${took}s: $rest"
fi

exit "$failed"
