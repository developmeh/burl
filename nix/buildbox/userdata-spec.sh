#!/usr/bin/env bash
# userdata-spec.sh REPO FETCHER: the build box's user data, rendered by the
# same tofu module the launch template uses (nix/buildbox/userdata), offline
# and with fixture values (checks.burl-buildbox-userdata, plan 1272).
# REPO is a copy of the repository holding nix/buildbox and flake.lock;
# FETCHER is the pinned nixpkgs' ec2-metadata-fetcher.sh, the script the
# box's image runs on its user data before amazon-init reads it. Exits 1
# if any case goes wrong, naming it.
set -uo pipefail
repo="$1"
fetcher="$2"
fetcher_rev="$3"
box_nixpkgs="$4"
# The box's kwike, as kwike-build makes it: the kwike units' PATH names
# /var/lib/kwike-build/kwike, which this stands in for.
box_kwike="$5"
# The box's runtimeShell (kept for the arguments' order; the stat script
# it was the shebang of is gone, S4c).
box_shell="$6"
# burl-boxd, as boxd-fetch realises it on the box: the out-link the stat
# and idle units name, /var/lib/boxd-fetch/boxd, stands for this.
box_boxd="$7"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
failed=0
ok() { echo "ok: $1"; }
bad() { echo "FAIL: $1: $2"; failed=1; }

cp -r "$repo" "$work/repo"
chmod -R u+w "$work/repo"
root="$work/repo/nix/buildbox/userdata/check"
export TF_IN_AUTOMATION=1 TF_CLI_ARGS="-no-color"
(cd "$root" && tofu init -input=false -backend=false >"$work/init.log" 2>&1) \
  || { echo "FAIL: tofu init: $(cat "$work/init.log")"; exit 1; }

# render NAME [tofu -var arguments...]: applies the fixture root into its
# own state; its log is $work/NAME.log, its exit status $work/NAME.rc.
render() {
  local name="$1"
  shift
  (cd "$root" && tofu apply -input=false -auto-approve -state="$work/$name.tfstate" "$@" >"$work/$name.log" 2>&1)
  echo $? >"$work/$name.rc"
}
output() { # state name: the output's exact text
  (cd "$root" && tofu output -state="$work/$1.tfstate" -raw "$2")
}

# A certificate as the laptop's is: certificate only.
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 1 \
  -subj /CN=laptop -keyout "$work/key.pem" -out "$work/cert.pem" >/dev/null 2>&1

# --- The real tree: rendered, gzipped, and under the limit.
render real -var "client_cert_file=$work/cert.pem"
if [ "$(cat "$work/real.rc")" != 0 ]; then
  bad "the real tree renders" "$(tail -20 "$work/real.log")"
  exit 1
fi
output real rendered >"$work/rendered.nix"
output real user_data >"$work/user_data.b64"
base64 -d <"$work/user_data.b64" >"$work/user_data.gz"
raw=$(wc -c <"$work/rendered.nix")
gz=$(wc -c <"$work/user_data.gz")
b64=$(wc -c <"$work/user_data.b64")
echo "sizes: rendered $raw B, gzip $gz B, base64 of gzip $b64 B (limit 14336, EC2's 16384)"
if [ "$b64" -le 14336 ]; then
  ok "the user data sent is $b64 bytes, $((14336 - b64)) under the limit and $((16384 - b64)) under EC2's"
else
  bad "the user data's size" "$b64 bytes"
fi

# --- The fetcher is the box's: the nixpkgs-buildbox input is the revision
# variables.tf's nixos_release boots, and the fixture root renders that
# release too.
release="$(awk '/variable "nixos_release"/ { on = 1 } on && /default/ { gsub(/"/, "", $3); print $3; exit }' "$work/repo/nix/buildbox/variables.tf")"
if [ -n "$release" ] && [ "${fetcher_rev:0:12}" = "${release##*.}" ] && grep -q "\"$release\"" "$root/main.tf"; then
  ok "the fetcher's nixpkgs ($fetcher_rev) is the release the box boots ($release)"
else
  bad "the fetcher's nixpkgs" "input $fetcher_rev, variables.tf $release, fixture $(grep -o 'nixos_release *= *"[^"]*"' "$root/main.tf")"
fi

# --- The box's decompress: try_decompress, taken from the pinned nixpkgs
# as it stands, run on the bytes IMDS hands the box (the user data with
# its base64 undone), must give back the rendered configuration exactly.
awk '/^try_decompress\(\) \{/ { on = 1 } on { print } on && /^}/ { exit }' "$fetcher" >"$work/try_decompress.sh"
if grep -q zcat "$work/try_decompress.sh"; then
  ok "try_decompress found in the pinned nixpkgs' ec2-metadata-fetcher.sh, with gzip"
else
  bad "try_decompress in $fetcher" "not there, or no gzip: $(cat "$work/try_decompress.sh")"
fi
cp "$work/user_data.gz" "$work/user-data"
(
  # shellcheck source=/dev/null
  source "$work/try_decompress.sh"
  try_decompress "$work/user-data"
) >"$work/decompress.log" 2>&1
if cmp -s "$work/user-data" "$work/rendered.nix" && grep -q '^decompressing:' "$work/decompress.log"; then
  ok "the image's try_decompress gives back the rendered configuration, byte for byte"
else
  bad "the image's try_decompress" "log: $(cat "$work/decompress.log"); cmp: $(cmp "$work/user-data" "$work/rendered.nix" 2>&1)"
fi
if nix-instantiate --store dummy:// --parse "$work/user-data" >/dev/null 2>"$work/parse.log"; then
  ok "and it parses as Nix"
else
  bad "the decompressed configuration parses" "$(cat "$work/parse.log")"
fi
if head -1 "$work/user-data" | grep -q '^### https://releases.nixos.org/nixos/26.05/' ||
  grep -q '^### https://releases.nixos.org/nixos/26.05/' "$work/user-data"; then
  ok "its ### channel line, which amazon-init reads, survives"
else
  bad "the channel line" "no ### line in the decompressed configuration"
fi

# --- kwike-build can fetch kwik-e-mart with what its unit has. The
# rendered configuration is evaluated as the box's NixOS (the box's
# nixpkgs; evaluating, not building) for kwike-build's PATH, and the box's
# nix, found on that PATH, runs the same fetchGit with that PATH and
# nothing else. There is no network here, so the fetch fails either way;
# what matters is how. builtins.fetchGit runs the git binary: with git on
# the PATH, git itself runs and says it cannot reach sr.ht; without it,
# nix says `executing "git": No such file or directory`, which is what
# the first box to boot this logged every minute (burl-coordinator,
# 2026-11-08). The laptop and every check before ran where git was on
# PATH, so none of them could see it.
unit_path="$(nix-instantiate --store dummy:// --eval --strict -E \
  "(import $box_nixpkgs/nixos { configuration = import $work/rendered.nix; system = \"x86_64-linux\"; }).config.systemd.services.kwike-build.environment.PATH" \
  2>"$work/unitpath.err" | tr -d '"')"
if [ -n "$unit_path" ]; then
  ok "kwike-build's PATH, from the box's NixOS: $(echo "$unit_path" | tr ':' '\n' | sed 's|^/nix/store/[a-z0-9]*-||; s|/s\{0,1\}bin$||' | sort -u | tr '\n' ' ')"
else
  bad "kwike-build's PATH" "$(tail -5 "$work/unitpath.err")"
fi
url="$(grep -m1 -o 'url = "https://[^"]*"' "$work/rendered.nix" | sed 's/^url = "//; s/"$//')"
rev="$(grep -m1 -o 'rev = "[0-9a-f]\{40\}"' "$work/rendered.nix" | sed 's/^rev = "//; s/"$//')"
unit_nix="$(PATH="$unit_path" command -v nix-instantiate || true)"
mkdir -p "$work/fetch-home"
env -i HOME="$work/fetch-home" PATH="$unit_path" "${unit_nix:-nix-instantiate}" --store dummy:// --eval \
  -E "builtins.fetchGit { url = \"$url\"; rev = \"$rev\"; }" >"$work/fetch.out" 2>"$work/fetch.err"
sed -i 's/\x1b\[[0-9;]*m//g' "$work/fetch.err"
if [ -n "$unit_nix" ] && [ -n "$url" ] && [ -n "$rev" ] && ! grep -q 'executing "git"' "$work/fetch.err" && grep -q '^fatal: ' "$work/fetch.err"; then
  ok "with only kwike-build's PATH, the box's nix ($unit_nix) runs git to fetch $url: git ran, and failed only for want of a network"
else
  bad "kwike-build's fetch" "nix '$unit_nix', url '$url', rev '$rev': $(grep -E 'error|fatal|executing' "$work/fetch.err" | head -4)"
fi

# --- Every kwike unit, run as the box runs it: its own PATH, environment
# and working directory, from the box's NixOS, under `env -i`. The box's
# paths are moved under $work (kwikeHome, /etc, kwike-build's out-link),
# and the store paths of files this sandbox does not have (the laptop's
# certificate, the stat script) are replaced by local copies of the same
# text. A program a unit runs through PATH and does not have fails here
# as it fails on the box: `kwike watch` runs `sh -c`, and Go finds sh on
# PATH alone, so with no bash on the stat unit's PATH every tick failed
# with `exec: "sh": executable file not found` and posted nothing
# (burl-coordinator, on the live box, 2026-11-08).
nix-instantiate --store dummy:// --eval --strict --json -E "
  let s = (import $box_nixpkgs/nixos { configuration = import $work/rendered.nix; system = \"x86_64-linux\"; }).config.systemd.services;
      u = n: { script = s.\${n}.script; preStart = s.\${n}.preStart; env = s.\${n}.environment; wd = s.\${n}.serviceConfig.WorkingDirectory or \"\"; };
  in { daemon = u \"kwike-daemon\"; up = u \"kwike-buildbox-up\"; stat = u \"kwike-buildbox-stat\"; fp = u \"kwike-console-fingerprint\"; idle = u \"buildbox-idle\"; fetch = u \"boxd-fetch\"; swap = u \"buildbox-swap\" // { wanted = s.buildbox-swap.wantedBy; type = s.buildbox-swap.serviceConfig.Type; }; }" \
  >"$work/units.json" 2>"$work/units.err" || bad "the kwike units" "$(tail -5 "$work/units.err")"
kh="$work/kwikehome"
mkdir -p "$kh" "$work/etc/kwike"
cp "$work/repo/nix/buildbox/kwike.yaml" "$work/etc/kwike/kwike.yaml"
cp "$work/cert.pem" "$work/laptop.pem"
# The box's paths, moved here. kwike-build's first, as kwikeHome is a
# prefix of it. BOXD, when set, stands for boxd-fetch's out-link instead
# of the real burl-boxd (the idle cases, which must not run it for real).
subst() {
  sed -e "s|/var/lib/kwike-build/kwike|$box_kwike|g" -e "s|/var/lib/kwike|$kh|g" \
    -e "s|/nix/store/[a-z0-9]\{32\}-laptop\.pem|$work/laptop.pem|g" \
    -e "s|/var/lib/boxd-fetch/boxd|${BOXD:-$box_boxd}|g"
}
unit() { # name field: the unit's field, moved here
  jq -r ".$1.$2" "$work/units.json" | subst
}
# As systemd runs a unit's script: by an absolute bash (NixOS writes it
# into the unit), so bash need not be on the unit's PATH; in the unit's
# WorkingDirectory, or / when it has none; with the unit's environment
# and nothing else.
run_unit() { # name what [extra]
  local cmd wd
  cmd="$(unit "$1" "$2")${3:-}"
  wd="$(unit "$1" wd)"
  case $wd in "" | null) wd=/ ;; esac
  (cd "$wd" && exec env -i HOME="$(unit "$1" env.HOME | sed 's/^null$//')" PATH="$(unit "$1" env.PATH)" \
    XDG_CONFIG_HOME="$work/etc" KWIKE_SOCKET="$(unit "$1" env.KWIKE_SOCKET | sed 's/^null$//')" \
    "$BASH" -e -c "$cmd")
}
read_events() { # type
  curl -sS --unix-socket "$kh/.kwike/daemon.sock" "http://localhost/events?types=$1"
}

# The daemon's identity is made once and kept: its preStart, run as at
# each start, must leave the fingerprint as it found it. The first
# version remade any certificate not naming `buildbox`, which on EC2 was
# every start (burl-coordinator, 2026-11-08), and this sandbox's
# hostname is not buildbox either.
run_unit daemon preStart >"$work/prestart1.log" 2>&1
fp1="$(PATH="$box_kwike/bin:$PATH" kwike cert fingerprint --tls-dir "$kh/tls" 2>/dev/null)"
run_unit daemon preStart >"$work/prestart2.log" 2>&1
fp2="$(PATH="$box_kwike/bin:$PATH" kwike cert fingerprint --tls-dir "$kh/tls" 2>/dev/null)"
if [ -n "$fp1" ] && [ "$fp1" = "$fp2" ] && cmp -s "$kh/tls/trusted/laptop.pem" "$work/laptop.pem"; then
  ok "kwike-daemon's preStart, run twice as at two starts, keeps the identity ($fp1) and trusts the laptop's certificate"
else
  bad "kwike-daemon's preStart" "fingerprints '$fp1' then '$fp2'; $(tail -3 "$work/prestart1.log") $(tail -3 "$work/prestart2.log")"
fi

# The daemon, from its own script and PATH.
run_unit daemon script >"$work/daemon.log" 2>&1 &
daemon_pid=$!
for _ in $(seq 100); do [ -S "$kh/.kwike/daemon.sock" ] && break; sleep 0.1; done
if [ -S "$kh/.kwike/daemon.sock" ]; then
  ok "kwike-daemon starts from its own script and PATH, its socket at <WorkingDirectory>/.kwike/daemon.sock"
else
  bad "kwike-daemon" "no socket at $kh/.kwike/daemon.sock: $(tail -5 "$work/daemon.log")"
fi

# `kwike watch` posts only to ./.kwike/daemon.sock, from where it runs, and
# with no socket there prints the event and reports nothing wrong
# (cmd/kwike/watch.go:191). So the units that post must run where the
# daemon does, and stat.sh's socket check must name that socket.
dwd="$(jq -r .daemon.wd "$work/units.json")"
if [ "$(jq -r .stat.wd "$work/units.json")" = "$dwd" ] && [ "$(jq -r .up.wd "$work/units.json")" = "$dwd" ] \
  && [ "$(jq -r .stat.env.KWIKE_SOCKET "$work/units.json")" = "$dwd/.kwike/daemon.sock" ] \
  && ! jq -r .daemon.script "$work/units.json" | grep -q -- '--socket'; then
  ok "the stat and up units run in the daemon's directory ($dwd), and the stat's socket is $dwd/.kwike/daemon.sock"
else
  bad "where the units run" "$(jq -c '{d: .daemon.wd, s: .stat.wd, u: .up.wd, sock: .stat.env.KWIKE_SOCKET}' "$work/units.json")"
fi

# buildbox.up, from its own script and PATH.
run_unit up script >"$work/up.log" 2>&1
if read_events buildbox.up | grep -q '"type":"buildbox.up"'; then
  ok "kwike-buildbox-up posts buildbox.up with its own PATH"
else
  bad "kwike-buildbox-up" "$(tail -3 "$work/up.log")"
fi

# A buildbox.stat, from the stat unit's own script and PATH, one tick.
run_unit stat script " --once" >"$work/stat.log" 2>&1
if read_events buildbox.stat | grep -q '"mem_available_kb"'; then
  ok "kwike-buildbox-stat's watch runs burl-boxd stat with its own PATH and posts a buildbox.stat"
else
  bad "kwike-buildbox-stat" "nothing posted; watch said: $(tail -3 "$work/stat.log")"
fi

# The console fingerprint, from its own script and PATH.
run_unit fp script >"$work/fp.log" 2>&1
if grep -q 'BEGIN KWIKE CERT FINGERPRINT' "$work/fp.log" && grep -qx "$fp1" "$work/fp.log"; then
  ok "kwike-console-fingerprint prints the identity's fingerprint between its markers"
else
  bad "kwike-console-fingerprint" "$(tail -4 "$work/fp.log")"
fi
kill "$daemon_pid" 2>/dev/null
wait "$daemon_pid" 2>/dev/null

# --- burl-boxd from the binary cache (plan 1352, S4c). stat.sh no longer
# rides in the user data; idle.sh does, as the auto-down's fallback.
if ! grep -q 'mem_available_kb' "$work/rendered.nix" && grep -q 'post_stopping()' "$work/rendered.nix"; then
  ok "the user data embeds idle.sh (the fallback) and not stat.sh"
else
  bad "what the user data embeds" "stat.sh's object key $(grep -c mem_available_kb "$work/rendered.nix") time(s), idle.sh's post_stopping $(grep -c 'post_stopping()' "$work/rendered.nix") time(s)"
fi
want_path="$(tr -d '\n' <"$work/repo/nix/buildbox/boxd-path")"
if [ "$(jq -r .fetch.script "$work/units.json")" = "exec nix-store --realise $want_path --add-root /var/lib/boxd-fetch/boxd" ]; then
  ok "boxd-fetch realises boxd-path's store path ($want_path) into its out-link"
else
  bad "boxd-fetch's script" "$(jq -r .fetch.script "$work/units.json")"
fi

# The idle unit, its script run as the box runs it. Never for real:
# burl-boxd is a stub, one per way it can end, and idle.sh is given a busy
# box (a build dir) and a stub for every command it could run, so it
# records the time and stops there (memory: a harness that ran idle.sh
# for real stopped this machine's sshd). burl-boxd that reached a
# decision (0 checked, 1 the power-off failed) ends the tick; anything
# else (3 no decision, a signal, a binary that cannot run) and no
# burl-boxd at all hand the tick to idle.sh (burl-coordinator, S4c).
stub() { # name body: a burl-boxd stub in $work/boxd-<name>
  mkdir -p "$work/boxd-$1/bin"
  printf '%s\n' "$2" >"$work/boxd-$1/bin/burl-boxd"
  chmod +x "$work/boxd-$1/bin/burl-boxd"
}
stub rc0 "#!$BASH
echo \"stub burl-boxd \$*\""
stub rc1 "#!$BASH
echo \"stub burl-boxd \$*\"; exit 1"
stub rc3 "#!$BASH
echo \"stub burl-boxd \$*\"; exit 3"
stub signal "#!$BASH
kill -KILL \$\$"
stub noexec "#!/nonexistent/interpreter"
idle_run() { # units.json, boxd dir -> the run's output, then "rc=N"; the state in $work/idle-state
  local cmd rc
  rm -f "$work/idle-state"
  cmd="$(jq -r .idle.script "$1" | BOXD="$2" subst)"
  env -i PATH="$(jq -r .idle.env.PATH "$1")" BUILDBOX_IDLE_MINUTES="$(jq -r .idle.env.BUILDBOX_IDLE_MINUTES "$1")" \
    IDLE_STATE="$work/idle-state" BOX_NOW=1000 BUSY_DIRS=1 BUSY_SSH=0 \
    POWEROFF=false SSHD_STOP=false SSHD_START=false KWIKE_POST=false KWIKE_SOCKET="$work/no.sock" \
    "$BASH" -e -c "$cmd" 2>&1
  rc=$?
  echo "rc=$rc"
}
fellback() { # output: idle.sh ran (it said so, and recorded the busy time) and the tick ended 0
  echo "$1" | grep -q '^buildbox-idle: the embedded idle.sh (' && [ "$(cat "$work/idle-state" 2>/dev/null)" = 1000 ] && echo "$1" | grep -qx 'rc=0'
}
idle_case() { # units.json, case -> 0 when the case holds
  local out
  case $2 in
    none)
      out="$(idle_run "$1" "$work/no-boxd")"
      fellback "$out" && echo "$out" | grep -q '^buildbox-idle: the embedded idle.sh (no burl-boxd at ' ;;
    rc0)
      out="$(idle_run "$1" "$work/boxd-rc0")"
      echo "$out" | grep -qx 'buildbox-idle: burl-boxd idle-poweroff' && echo "$out" | grep -qx 'stub burl-boxd idle-poweroff' \
        && ! echo "$out" | grep -q 'embedded idle.sh' && [ ! -e "$work/idle-state" ] && echo "$out" | grep -qx 'rc=0' ;;
    rc1)
      out="$(idle_run "$1" "$work/boxd-rc1")"
      echo "$out" | grep -qx 'stub burl-boxd idle-poweroff' && ! echo "$out" | grep -q 'embedded idle.sh' \
        && [ ! -e "$work/idle-state" ] && echo "$out" | grep -qx 'rc=1' ;;
    rc3)
      out="$(idle_run "$1" "$work/boxd-rc3")"
      fellback "$out" && echo "$out" | grep -qF '(burl-boxd idle-poweroff decided nothing (exit 3))' ;;
    signal)
      out="$(idle_run "$1" "$work/boxd-signal")"
      fellback "$out" && echo "$out" | grep -qF '(burl-boxd idle-poweroff decided nothing (exit 137))' ;;
    noexec)
      out="$(idle_run "$1" "$work/boxd-noexec")"
      fellback "$out" && echo "$out" | grep -qE 'decided nothing \(exit 12[67]\)' ;;
  esac
}
for c in none:"no burl-boxd: the embedded idle.sh runs, and says why" \
  rc0:"burl-boxd exits 0 (checked): the tick ends, idle.sh does not run" \
  rc1:"burl-boxd exits 1 (the power-off failed): the tick ends 1, the power-off is not tried twice" \
  rc3:"burl-boxd exits 3 (no decision): idle.sh runs instead, and says why" \
  signal:"burl-boxd killed by a signal: idle.sh runs instead" \
  noexec:"burl-boxd that cannot run (126/127): idle.sh runs instead"; do
  if idle_case "$work/units.json" "${c%%:*}"; then ok "buildbox-idle, ${c#*:}"; else bad "buildbox-idle, ${c#*:}" "$(idle_run "$work/units.json" "$work/boxd-${c%%:*}" | tail -4 | tr '\n' '|')"; fi
done

# The swap unit (BOXSWAP), its script run as the box runs it, with its own
# PATH but stubs for swapon, swapoff and mkswap, which need root: each
# logs its call, and the stub swapon keeps the "active" list a boot would.
# MemTotal is 64 MiB, so half is 32 MiB and the swapfile is real but
# small. fallocate, stat and df are the unit's own.
mkdir -p "$work/swapstubs"
for t in swapon swapoff mkswap; do
  printf '#!%s\necho "%s $*" >>"$SWAP_LOG"\n' "$BASH" "$t" >"$work/swapstubs/$t"
done
cat >>"$work/swapstubs/swapon" <<'EOF'
if [ "$1" = --show=NAME ]; then cat "$SWAP_ACTIVE" 2>/dev/null; else echo "$1" >>"$SWAP_ACTIVE"; fi
EOF
chmod +x "$work/swapstubs/"*
printf 'MemTotal:          65536 kB\nMemFree:           1024 kB\n' >"$work/meminfo"
swap_run() { # units.json keep_mib -> output, then "rc=N"; a new boot each time
  local rc
  rm -f "$work/swap-active"
  : >"$work/swap-log"
  env -i PATH="$work/swapstubs:$(jq -r .swap.env.PATH "$1")" SWAPFILE="$work/swapfile" MEMINFO="$work/meminfo" \
    SWAP_KEEP_MIB="$2" SWAP_LOG="$work/swap-log" SWAP_ACTIVE="$work/swap-active" \
    "$BASH" -e -c "$(jq -r .swap.script "$1")" 2>&1
  rc=$?
  echo "rc=$rc"
}
swap_size() { [ -f "$work/swapfile" ] && echo $(($(stat -c %s "$work/swapfile") / 1048576)) || echo none; }
swap_case() { # units.json, case -> 0 when the case holds
  local out avail size
  case $2 in
    half)
      rm -f "$work/swapfile"
      out="$(swap_run "$1" 0)"
      [ "$(swap_size)" = 32 ] && grep -qx "mkswap $work/swapfile" "$work/swap-log" \
        && grep -qx "$work/swapfile" "$work/swap-active" && echo "$out" | grep -qx 'rc=0' ;;
    reboot)
      rm -f "$work/swapfile"
      swap_run "$1" 0 >/dev/null
      out="$(swap_run "$1" 0)"
      [ "$(swap_size)" = 32 ] && ! grep -q '^mkswap' "$work/swap-log" \
        && grep -qx "$work/swapfile" "$work/swap-active" && echo "$out" | grep -qx 'rc=0' ;;
    capped)
      rm -f "$work/swapfile"
      avail=$(df --output=avail -m "$work" | tail -1)
      out="$(swap_run "$1" $((avail - 8)))"
      size=$(swap_size)
      [ "$size" != none ] && [ "$size" -ge 7 ] && [ "$size" -le 9 ] && echo "$out" | grep -q 'half of RAM is 32 MiB' \
        && echo "$out" | grep -qx 'rc=0' ;;
  esac
}
for c in half:"64 MiB of RAM gives a 32 MiB swapfile, made and swapped on" \
  reboot:"a second boot keeps the swapfile as it is and swaps it on again" \
  capped:"a disk with too little room takes what keeps max-free free, and says so"; do
  if swap_case "$work/units.json" "${c%%:*}"; then ok "buildbox-swap, ${c#*:}"; else bad "buildbox-swap, ${c#*:}" "$(swap_run "$work/units.json" 0 | tail -4 | tr '\n' '|') size $(swap_size) log $(tr '\n' '|' <"$work/swap-log")"; fi
done
if [ "$(jq -r '.swap.wanted | index("multi-user.target") != null' "$work/units.json")" = true ] \
  && [ "$(jq -r .swap.type "$work/units.json")" = oneshot ] && [ "$(jq -r .swap.env.SWAP_KEEP_MIB "$work/units.json")" = 61440 ]; then
  ok "buildbox-swap runs at every boot (multi-user.target), once, keeping 61440 MiB (max-free) free"
else
  bad "buildbox-swap's unit" "$(jq -c '{w: .swap.wanted, t: .swap.type, k: .swap.env.SWAP_KEEP_MIB}' "$work/units.json")"
fi
rm -f "$work/swapfile"

# --- The limit refuses: random bytes do not compress, so these push the
# sent size past 14336 however well the rest compresses.
pad="$(head -c 4000 /dev/urandom | base64 -w0)"
render padded -var "client_cert_file=$work/cert.pem" -var "padding=$pad"
if [ "$(cat "$work/padded.rc")" != 0 ] && grep -q 'over the 14336 allowed' "$work/padded.log"; then
  ok "user data past the limit after gzip is refused: $(grep -o 'is [0-9]* bytes gzipped' "$work/padded.log" | head -1)"
else
  bad "user data past the limit" "rc $(cat "$work/padded.rc"): $(tail -8 "$work/padded.log")"
fi

# --- A key in the certificate file is refused.
cat "$work/cert.pem" "$work/key.pem" >"$work/cert-and-key.pem"
render withkey -var "client_cert_file=$work/cert-and-key.pem"
if [ "$(cat "$work/withkey.rc")" != 0 ] && grep -q "laptop's certificate alone" "$work/withkey.log"; then
  ok "a certificate file holding a private key is refused"
else
  bad "a key in the certificate file" "rc $(cat "$work/withkey.rc"): $(tail -8 "$work/withkey.log")"
fi
# ...without printing it: tofu shows the values a failed condition names.
if grep -q 'PRIVATE KEY-----' "$work/withkey.log" || grep -qF "$(sed -n 2p "$work/key.pem")" "$work/withkey.log"; then
  bad "the refusal" "it printed the private key"
else
  ok "and the refusal does not print the key"
fi

# --- What the first merge sent, base64 of the plain configuration, is
# over the limit: the check that would have caught it.
plain=$(base64 -w0 <"$work/rendered.nix" | wc -c)
if [ "$plain" -gt 14336 ]; then
  ok "base64 of the plain configuration, as first sent, is $plain bytes: over the limit, as EC2 found"
else
  bad "the plain form" "$plain bytes, under the limit: this check could not have caught the first merge"
fi

# --- One mutant per path, each in this copy of the template, rendered and
# evaluated as the real one was: each must fail its own case, or that case
# does not test what it names.
tftpl="$work/repo/nix/buildbox/configuration.nix.tftpl"
cp "$tftpl" "$work/tftpl.orig"
mutant() { # name case sed-expression
  cp "$work/tftpl.orig" "$tftpl"
  sed -i "$3" "$tftpl"
  if cmp -s "$tftpl" "$work/tftpl.orig"; then bad "mutant $1" "did not land"; return; fi
  render "m-$1" -var "client_cert_file=$work/cert.pem"
  output "m-$1" rendered >"$work/m-$1.nix"
  nix-instantiate --store dummy:// --eval --strict --json -E "
    let s = (import $box_nixpkgs/nixos { configuration = import $work/m-$1.nix; system = \"x86_64-linux\"; }).config.systemd.services;
    in { idle = { script = s.buildbox-idle.script; env = s.buildbox-idle.environment; }; }" \
    >"$work/m-$1.json" 2>"$work/m-$1.err"
  if [ "$(cat "$work/m-$1.rc")" != 0 ] || [ ! -s "$work/m-$1.json" ]; then
    bad "mutant $1" "did not render or evaluate: $(tail -3 "$work/m-$1.log" "$work/m-$1.err" | tr '\n' ' ')"
  elif idle_case "$work/m-$1.json" "$2"; then
    bad "mutant $1" "SURVIVED: the $2 case still holds"
  else
    ok "mutant $1: red at the $2 case"
  fi
}
mutant nofallback none '/^\${idle_script}$/d'
mutant fallon1 rc1 's/case \$rc in 0 | 1) exit \$rc ;; esac/case $rc in 0) exit $rc ;; esac/'
mutant nofallon3 rc3 's/case \$rc in 0 | 1) exit \$rc ;; esac/case $rc in *) exit $rc ;; esac/'

# The swap unit's size: all of RAM rather than half must fail the half
# case, rendered and evaluated as the real template was.
cp "$work/tftpl.orig" "$tftpl"
sed -i 's|/ 2048))$|/ 1024))|' "$tftpl"
if cmp -s "$tftpl" "$work/tftpl.orig"; then
  bad "mutant swapall" "did not land"
else
  render m-swapall -var "client_cert_file=$work/cert.pem"
  output m-swapall rendered >"$work/m-swapall.nix"
  nix-instantiate --store dummy:// --eval --strict --json -E "
    let s = (import $box_nixpkgs/nixos { configuration = import $work/m-swapall.nix; system = \"x86_64-linux\"; }).config.systemd.services;
    in { swap = { script = s.buildbox-swap.script; env = s.buildbox-swap.environment; }; }" \
    >"$work/m-swapall.json" 2>"$work/m-swapall.err"
  if [ "$(cat "$work/m-swapall.rc")" != 0 ] || [ ! -s "$work/m-swapall.json" ]; then
    bad "mutant swapall" "did not render or evaluate: $(tail -3 "$work/m-swapall.log" "$work/m-swapall.err" | tr '\n' ' ')"
  elif swap_case "$work/m-swapall.json" half; then
    bad "mutant swapall" "SURVIVED: the half case still holds"
  elif [ "$(swap_size)" != 64 ]; then
    # Red, but not for its size: a run that could not make a file at all
    # would read red here too.
    bad "mutant swapall" "red for another reason: swapfile $(swap_size) MiB, log $(tr '\n' '|' <"$work/swap-log")"
  else
    ok "mutant swapall: red at the half case, with a 64 MiB swapfile for 64 MiB of RAM"
  fi
  rm -f "$work/swapfile"
fi
cp "$work/tftpl.orig" "$tftpl"

exit "$failed"
