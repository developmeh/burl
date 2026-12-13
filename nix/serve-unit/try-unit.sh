#!/usr/bin/env bash
# Runs the burl-serve unit's own command line, in the unit's own evaluated
# environment, against a scratch notebook and a scratch home -- never the
# real ones, and without systemd (plan 1507, DROID-PULL). A unit gets a
# minimal environment, so "it works in my shell" proves nothing about it:
# this starts the serve exactly as the unit would, twice, and checks
#   1. it answers on its port, gated (401 for /host without a code);
#   2. its host key and its key pair land in the scratch home's
#      ~/.config, where an interactive serve keeps them, the pair at 0600;
#   3. a second start presents the same key and pair (the phone's pin
#      survives a restart);
#   4. it prints no code into its log, which under systemd is the journal,
#      only the line saying where the code is (N4).
# Usage: nix/serve-unit/try-unit.sh   (from the repository root)
set -euo pipefail
root=$(pwd)
work=$(mktemp -d)
trap 'kill "${pid:-0}" 2>/dev/null || true; rm -rf "$work"' EXIT
home=$work/home
mkdir -p "$home"
port=$(( 20000 + RANDOM % 20000 ))

# The unit as home-manager would build it, from the module itself.
service=$(nix eval --impure --json --expr "
  let
    flake = builtins.getFlake \"git+file://$root\";
    pkgs = flake.inputs.nixpkgs.legacyPackages.\${builtins.currentSystem};
    lib = pkgs.lib;
    stub = { options.systemd.user.services = lib.mkOption {
      type = lib.types.attrsOf lib.types.anything; default = {}; }; };
    ev = lib.evalModules {
      modules = [ stub flake.homeManagerModules.burl-serve
        { config.services.burl-serve = { enable = true; notebook = \"$work/home.burl\"; port = $port; }; } ];
      specialArgs = { inherit pkgs; };
    };
  in ev.config.systemd.user.services.burl-serve.Service")
exec_start=$(jq -r .ExecStart <<<"$service")
mapfile -t envs < <(jq -r '.Environment[]' <<<"$service" | sed "s|%h|$home|g")
binary=$(awk '{print $1}' <<<"$exec_start" | tr -d "'")
echo "ExecStart: $exec_start"
printf 'Environment: %s\n' "${envs[@]}"

nix build --no-link "$(dirname "$(dirname "$binary")")" >/dev/null
env -i HOME="$home" "${envs[@]}" "$binary" create "$work/home.burl" >/dev/null

off_terminal='codes are not printed here; run burl-backend code to see the current one'
start() {  # start once, as the unit would: the env above and nothing else
  : > "$work/serve.log"
  env -i HOME="$home" "${envs[@]}" bash -c "exec $exec_start" > "$work/serve.log" 2>&1 &
  pid=$!
  for _ in $(seq 1 50); do grep -qxF "$off_terminal" "$work/serve.log" && break; sleep 0.2; done
  grep -qxF "$off_terminal" "$work/serve.log" || { echo "FAIL: serve did not say where its codes are"; cat "$work/serve.log"; exit 1; }
  if grep -q '^code ' "$work/serve.log"; then echo "FAIL: serve printed a code into the unit's log"; cat "$work/serve.log"; exit 1; fi
}
stop() { kill "$pid"; wait "$pid" 2>/dev/null || true; }

start
status=$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$port/host")
[ "$status" = 401 ] || { echo "FAIL: /host without a code answered $status, not 401"; exit 1; }
echo "ok: answers on $port, gated (401); no code in its log"
key=$home/.config/burl/serve_host_key
[ -f "$key" ] || { echo "FAIL: no host key at $key"; ls -R "$home"; exit 1; }
first=$(sha256sum < "$key")
echo "ok: host key at ~/.config/burl/serve_host_key"
pair=$home/.config/burl/serve_host_key_ed25519
[ -f "$pair" ] || { echo "FAIL: no host key pair at $pair"; ls -R "$home"; exit 1; }
mode=$(stat -c %a "$pair")
[ "$mode" = 600 ] || { echo "FAIL: the host key pair at $pair is mode $mode, not 600"; exit 1; }
first_pair=$(sha256sum < "$pair")
echo "ok: host key pair at ~/.config/burl/serve_host_key_ed25519, mode 600"
grep -E '^(serving|routes)' "$work/serve.log"
stop

start
second=$(sha256sum < "$key")
[ "$first" = "$second" ] || { echo "FAIL: the host key changed across a restart"; exit 1; }
second_pair=$(sha256sum < "$pair")
[ "$first_pair" = "$second_pair" ] || { echo "FAIL: the host key pair changed across a restart"; exit 1; }
echo "ok: the same host key and key pair after a restart"
stop
echo "unit: all checks passed"
