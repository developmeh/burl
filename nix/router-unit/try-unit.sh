#!/usr/bin/env bash
# Runs the burl-router unit's own command line, in the unit's own evaluated
# environment and nothing else, against scratch notebooks and a scratch
# home -- never the real ones, and without systemd (plan 1629, ROUTER-7).
# A unit gets no shell profile, no PATH worth the name, no git and no sh,
# so "it works in my shell" proves nothing about it: this starts the router
# exactly as the unit would, twice, and checks
#   1. two attached notebooks answer under /n/<name>/, each gated (401 for
#      a request without its code) and open to burl with its own code;
#   2. the bare port answers 404, naming no notebook;
#   3. its host key and its key pair land in the scratch home's
#      ~/.config, the pair at 0600, and a second start presents the same
#      key and pair (a phone's pin survives a restart);
#   4. after the restart the same two notebooks serve again, from the
#      saved list, with no attach;
#   5. the unit's own command line prints no code into its log, which
#      under systemd is the journal (N4). Checks 1 and 4 read the codes off
#      the log, so they start it with --print-code added.
# Usage: nix/router-unit/try-unit.sh   (from the repository root)
set -euo pipefail
root=$(pwd)
work=$(mktemp -d)
trap 'kill "${pid:-0}" 2>/dev/null || true; rm -rf "$work"' EXIT
home=$work/home
run=$work/run
mkdir -p "$home" "$run"
chmod 700 "$run"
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
      modules = [ stub flake.homeManagerModules.burl-router
        { config.services.burl-router = { enable = true; port = $port; }; } ];
      specialArgs = { inherit pkgs; };
    };
  in ev.config.systemd.user.services.burl-router.Service")
exec_start=$(jq -r .ExecStart <<<"$service")
mapfile -t envs < <(jq -r '.Environment[]' <<<"$service" | sed "s|%h|$home|g")
# systemd gives a user service its runtime directory.
envs+=("XDG_RUNTIME_DIR=$run")
binary=$(awk '{print $1}' <<<"$exec_start" | tr -d "'")
echo "ExecStart: $exec_start"
printf 'Environment: %s\n' "${envs[@]}"

nix build --no-link "$(dirname "$(dirname "$binary")")" >/dev/null
# `env -i`: no PATH, no sh and no git beyond what the unit evaluated.
unit() { env -i HOME="$home" "${envs[@]}" "$@"; }
for name in alpha beta; do
  unit "$binary" create "$work/$name.burl" >/dev/null
  unit "$binary" router attach "$work/$name.burl" >/dev/null
done

off_terminal='codes are not printed here; run burl-backend code to see the current one'
# As the unit would. Under systemd stdout is the journal, so the unit's own
# command line prints no code, only the line saying where it is (N4).
start_as_unit() {
  : > "$work/router.log"
  env -i HOME="$home" "${envs[@]}" bash -c "exec $exec_start" > "$work/router.log" 2>&1 &
  pid=$!
  for _ in $(seq 1 100); do grep -qxF "$off_terminal" "$work/router.log" && break; sleep 0.2; done
  grep -qxF "$off_terminal" "$work/router.log" || { echo "FAIL: the router did not say where its codes are"; cat "$work/router.log"; exit 1; }
  if grep -q '^code ' "$work/router.log"; then echo "FAIL: the router printed a code into the unit's log"; cat "$work/router.log"; exit 1; fi
  echo "ok: no code in the unit's log"
}
# The same command line with --print-code, so the checks below can read
# each notebook's code off the log.
start() {
  : > "$work/router.log"
  env -i HOME="$home" "${envs[@]}" bash -c "exec $exec_start --print-code" > "$work/router.log" 2>&1 &
  pid=$!
  for _ in $(seq 1 100); do
    [ "$(grep -c '^code ' "$work/router.log")" -ge 2 ] && return 0
    sleep 0.2
  done
  echo "FAIL: the router did not print a code for each notebook"; cat "$work/router.log"; exit 1
}
stop() { kill "$pid"; wait "$pid" 2>/dev/null || true; }
code_of() { sed -n "s/^code \([0-9]*\)  $1 (.*/\1/p" "$work/router.log" | head -1; }
status_of() { curl -s -o /dev/null -w '%{http_code}' "$@"; }

check_serving() {
  for name in alpha beta; do
    url="http://127.0.0.1:$port/n/$name/roots"
    [ "$(status_of "$url")" = 401 ] || { echo "FAIL: /n/$name/roots without a code did not answer 401"; exit 1; }
    code=$(code_of "$name")
    [ -n "$code" ] || { echo "FAIL: no code printed for $name"; cat "$work/router.log"; exit 1; }
    # burl's own client, because a code is taken on burl's encrypted connection only.
    rm -f "$work/$name-fetched.burl"
    unit XDG_CONFIG_HOME="$work/asker" "$binary" fetch "http://127.0.0.1:$port/n/$name" "$work/$name-fetched.burl" --code="$code" \
      > "$work/fetch.log" 2>&1 && [ -s "$work/$name-fetched.burl" ] \
      || { echo "FAIL: /n/$name did not answer a fetch with its code"; cat "$work/fetch.log"; exit 1; }
  done
  [ "$(status_of "http://127.0.0.1:$port/roots")" = 404 ] || { echo "FAIL: the bare port did not answer 404"; exit 1; }
  echo "ok: alpha and beta each answer under /n/<name>/, gated (401), open to a fetch with their own code; the bare port is 404"
}

start_as_unit
stop

start
check_serving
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
stop

start
check_serving
second=$(sha256sum < "$key")
[ "$first" = "$second" ] || { echo "FAIL: the host key changed across a restart"; exit 1; }
second_pair=$(sha256sum < "$pair")
[ "$first_pair" = "$second_pair" ] || { echo "FAIL: the host key pair changed across a restart"; exit 1; }
echo "ok: the same host key, the same key pair and the same two notebooks after a restart"
stop
echo "unit: all checks passed"
