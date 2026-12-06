#!/usr/bin/env bash
# Runs the burl-recipes unit's own command line, in the unit's own evaluated
# environment, against a scratch notebook and a scratch home -- never the
# real ones, and without systemd or home-manager (plan 430 RECIPE-TIMERS
# T4). It evaluates the module the way home-manager would, with stand-ins
# for the options it sets, and checks
#   1. the list file holds the notebooks as absolute paths ("~/" expanded)
#      and says home-manager set it;
#   2. the timer is the CLI's: every 5 minutes, Persistent, and the service
#      is guarded by ConditionPathExists on the burl-backend it runs;
#   3. a path that is neither absolute nor "~/" fails an assertion;
#   4. the unit's command, under only its own environment, checks the
#      listed notebook and writes its last check where `timer status` and
#      burl-ui read it;
#   5. `timer on`, `timer off` and `timer remove` leave the declared timer
#      alone and say so, and `timer status` says where it is set.
# Usage: nix/recipes-unit/try-unit.sh   (from the repository root)
#   BURL_TRY_BACKEND=/path/to/burl-backend runs that binary in place of the
#   module's package, for a local build; the unit's own line is otherwise
#   unchanged.
set -eu
root=$(pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
home=$work/home
mkdir -p "$home"
fail() { echo "FAIL: $*"; exit 1; }

# The module as home-manager would evaluate it.
evaluate() {  # $1: the notebooks list, as Nix
  nix eval --impure --json --expr "
    let
      flake = builtins.getFlake \"git+file://$root\";
      pkgs = flake.inputs.nixpkgs.legacyPackages.\${builtins.currentSystem};
      lib = pkgs.lib;
      any = lib.mkOption { type = lib.types.attrsOf lib.types.anything; default = {}; };
      stub = {
        options.systemd.user.services = any;
        options.systemd.user.timers = any;
        options.xdg.configFile = any;
        options.assertions = lib.mkOption { type = lib.types.listOf lib.types.anything; default = []; };
        options.home.homeDirectory = lib.mkOption { type = lib.types.str; default = \"$home\"; };
        options.xdg.configHome = lib.mkOption { type = lib.types.str; default = \"$home/.config\"; };
        options.xdg.stateHome = lib.mkOption { type = lib.types.str; default = \"$home/.local/state\"; };
        options.xdg.cacheHome = lib.mkOption { type = lib.types.str; default = \"$home/.cache\"; };
        options.xdg.dataHome = lib.mkOption { type = lib.types.str; default = \"$home/.local/share\"; };
      };
      ev = lib.evalModules {
        modules = [ stub flake.homeManagerModules.burl-recipes
          { config.services.burl-recipes = { enable = true; notebooks = $1; }; } ];
        specialArgs = { inherit pkgs; };
      };
      c = ev.config;
    in {
      list = c.xdg.configFile.\"burl/recipe-timer.json\".text;
      service = c.systemd.user.services.burl-recipes;
      timer = c.systemd.user.timers.burl-recipes;
      failed = map (a: a.message) (lib.filter (a: !a.assertion) c.assertions);
    }"
}

unit=$(evaluate "[ \"~/notes.burl\" \"$work/other.burl\" ]")
list=$(jq -r .list <<<"$unit")
echo "list: $list"
[ "$(jq -r '.notebooks[0]' <<<"$list")" = "$home/notes.burl" ] || fail "~/notes.burl was not expanded under the home"
[ "$(jq -r '.notebooks[1]' <<<"$list")" = "$work/other.burl" ] || fail "an absolute path changed"
[ "$(jq -r .set_by <<<"$list")" = home-manager ] || fail "the list does not say home-manager set it"
[ "$(jq '.failed | length' <<<"$unit")" = 0 ] || fail "assertions failed: $(jq -c .failed <<<"$unit")"
echo "ok: the list holds absolute paths and says home-manager set it"

[ "$(jq -r .timer.Timer.OnCalendar <<<"$unit")" = '*:0/5' ] || fail "the timer is not on the 5-minute marks"
[ "$(jq -r .timer.Timer.Persistent <<<"$unit")" = true ] || fail "the timer is not Persistent"
[ "$(jq -r '.timer.Install.WantedBy[0]' <<<"$unit")" = timers.target ] || fail "the timer is not wanted by timers.target"
exec_start=$(jq -r .service.Service.ExecStart <<<"$unit")
guard=$(jq -r .service.Unit.ConditionPathExists <<<"$unit")
binary=$(awk '{print $1}' <<<"$exec_start" | tr -d "'")
[ "$guard" = "$binary" ] || fail "ConditionPathExists ($guard) is not the program the unit runs ($binary)"
case "$exec_start" in *" recipes timer run") ;; *) fail "ExecStart is not 'recipes timer run': $exec_start" ;; esac
echo "ok: every 5 minutes, Persistent; the service runs $binary, guarded by ConditionPathExists"

bad=$(evaluate '[ "notes.burl" ]')
[ "$(jq '.failed | length' <<<"$bad")" = 1 ] || fail "a relative path passed the assertions"
echo "ok: a relative path fails an assertion: $(jq -r '.failed[0]' <<<"$bad")"

if [ -n "${BURL_TRY_BACKEND:-}" ]; then
  exec_start=${exec_start/$binary/$BURL_TRY_BACKEND}
  binary=$BURL_TRY_BACKEND
else
  nix build --no-link "$(dirname "$(dirname "$binary")")" >/dev/null
fi
mapfile -t envs < <(jq -r '.service.Service.Environment[]' <<<"$unit")
as_unit() { env -i HOME="$home" "${envs[@]}" "$@"; }

# home-manager links the list from the store: read-only, as here.
mkdir -p "$home/.config/burl"
printf '%s' "$list" > "$home/.config/burl/recipe-timer.json"
chmod 444 "$home/.config/burl/recipe-timer.json"
before=$(sha256sum < "$home/.config/burl/recipe-timer.json")
as_unit "$binary" create "$home/notes.burl" >/dev/null

echo "ExecStart: $exec_start"
as_unit bash -c "exec $exec_start" > "$work/run.log" 2>&1 || { cat "$work/run.log"; fail "the unit's command exited non-zero"; }
checks=$home/.local/state/burl/recipe-timer-checks.json
[ -f "$checks" ] || { cat "$work/run.log"; fail "no last-check file at $checks"; }
jq -e --arg nb "$home/notes.burl" '.[$nb].outcome == "nothing"' "$checks" >/dev/null \
  || { cat "$checks"; fail "the listed notebook was not checked"; }
echo "ok: the unit's command checked ~/notes.burl (nothing due) and kept its last check in ~/.local/state/burl"

set +e
as_unit "$binary" recipes timer on "$home/notes.burl" > "$work/on.log" 2>&1; on=$?
as_unit "$binary" recipes timer off "$home/notes.burl" > "$work/off.log" 2>&1; off=$?
as_unit "$binary" recipes timer remove --only-for="$binary" > "$work/remove.log" 2>&1; remove=$?
as_unit "$binary" recipes timer status > "$work/status.log" 2>&1; status=$?
set -e
[ "$on" != 0 ] && grep -q 'set in your home-manager configuration' "$work/on.log" || { cat "$work/on.log"; fail "timer on did not leave the declared timer alone"; }
[ "$off" != 0 ] && grep -q 'set in your home-manager configuration' "$work/off.log" || { cat "$work/off.log"; fail "timer off did not leave the declared timer alone"; }
[ "$remove" = 0 ] && grep -q 'left as it is' "$work/remove.log" || { cat "$work/remove.log"; fail "timer remove did not leave the declared timer alone"; }
[ "$status" = 0 ] && grep -q '^timer: set in your home-manager configuration' "$work/status.log" || { cat "$work/status.log"; fail "timer status does not say where the timer is set"; }
[ "$(sha256sum < "$home/.config/burl/recipe-timer.json")" = "$before" ] || fail "the declared list changed"
[ ! -e "$home/.config/systemd" ] || fail "a CLI wrote unit files beside home-manager's"
echo "ok: timer on and off are not allowed, remove leaves it, status says where it is set:"
sed 's/^/    /' "$work/on.log" "$work/remove.log" "$work/status.log"
echo "unit: all checks passed"
