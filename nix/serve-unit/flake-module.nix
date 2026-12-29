# Exports the always-on units as home-manager modules:
#   flake.homeManagerModules.burl-serve   (plan 1507, SLICE DROID-PULL;
#                                          ./home-module.nix)
#   flake.homeManagerModules.burl-router  (plan 1629, SLICE ROUTER-7;
#                                          ../router-unit/home-module.nix)
#   flake.homeManagerModules.burl-mount   (plan 3097;
#                                          ../../burl-mount/home-module.nix)
#   flake.homeManagerModules.burl-recipes (plan 430, RECIPE-TIMERS T4;
#                                          ../recipes-unit/home-module.nix)
# All sit in one definition because flake-parts has no option to merge
# `flake.homeManagerModules` across modules: a second definition in another
# file is an error. A machine's own home-manager imports a module and turns
# it on.
#
# One check, `burl-recipes-unit`: the recipe timer's module evaluated as
# home-manager would, with stand-ins for the options it sets, so a module
# nothing else evaluates cannot break silently. It evaluates only: the
# values it reads lose their store context, so it builds no burl-backend.
{ self, lib, ... }:
{
  flake.homeManagerModules = {
    burl-serve = import ./home-module.nix { inherit self; };
    burl-router = import ../router-unit/home-module.nix { inherit self; };
    burl-recipes = import ../recipes-unit/home-module.nix { inherit self; };
    burl-mount = import ../../burl-mount/home-module.nix { inherit self; };
  };

  perSystem = { pkgs, system, ... }:
    let
      home = "/home/someone";
      # home-manager's own options that the module sets or reads.
      any = lib.mkOption { type = lib.types.attrsOf lib.types.anything; default = { }; };
      str = default: lib.mkOption { type = lib.types.str; inherit default; };
      stub = {
        options.systemd.user.services = any;
        options.systemd.user.timers = any;
        options.xdg.configFile = any;
        options.assertions = lib.mkOption { type = lib.types.listOf lib.types.anything; default = [ ]; };
        options.home.homeDirectory = str home;
        options.xdg.configHome = str "${home}/.config";
        options.xdg.stateHome = str "${home}/.local/state";
        options.xdg.cacheHome = str "${home}/.cache";
        options.xdg.dataHome = str "${home}/.local/share";
      };
      evaluate = { notebooks, onLinux ? true }:
        let
          hostPkgs = if onLinux then pkgs else pkgs // {
            stdenv = pkgs.stdenv // { hostPlatform = pkgs.stdenv.hostPlatform // { isLinux = false; }; };
          };
          c = (lib.evalModules {
            modules = [
              stub
              self.homeManagerModules.burl-recipes
              { config.services.burl-recipes = { enable = true; inherit notebooks; }; }
            ];
            specialArgs.pkgs = hostPkgs;
          }).config;
        in
        {
          failed = map (a: a.message) (lib.filter (a: !a.assertion) c.assertions);
          list = builtins.fromJSON c.xdg.configFile."burl/recipe-timer.json".text;
          service = c.systemd.user.services.burl-recipes;
          timer = c.systemd.user.timers.burl-recipes;
        };
      plain = builtins.unsafeDiscardStringContext;
      good = evaluate { notebooks = [ "~/notes.burl" "/srv/shared.burl" ]; };
      program = plain "${self.packages.${system}.burl-backend}/bin/burl-backend";
      # Each case: its name, what the module gave, and what it must give.
      cases = [
        { name = "no assertion fails for absolute and ~/ paths"; got = good.failed; want = [ ]; }
        { name = "the list expands ~/ under the home"; got = good.list.notebooks; want = [ "${home}/notes.burl" "/srv/shared.burl" ]; }
        { name = "the list says home-manager set it"; got = good.list.set_by; want = "home-manager"; }
        { name = "the service runs the flake's burl-backend"; got = plain good.service.Service.ExecStart; want = "${program} recipes timer run"; }
        { name = "the service is guarded on that program"; got = plain good.service.Unit.ConditionPathExists; want = program; }
        { name = "the service is a oneshot"; got = good.service.Service.Type; want = "oneshot"; }
        {
          name = "the service names home-manager's XDG folders";
          got = good.service.Service.Environment;
          want = [ "XDG_CONFIG_HOME=${home}/.config" "XDG_STATE_HOME=${home}/.local/state" "XDG_CACHE_HOME=${home}/.cache" "XDG_DATA_HOME=${home}/.local/share" ];
        }
        { name = "the timer is on the 5-minute marks"; got = good.timer.Timer.OnCalendar; want = "*:0/5"; }
        { name = "the timer catches up after sleep"; got = good.timer.Timer.Persistent; want = true; }
        { name = "the timer is to the second"; got = good.timer.Timer.AccuracySec; want = "1s"; }
        { name = "the timer starts with the session"; got = good.timer.Install.WantedBy; want = [ "timers.target" ]; }
        {
          name = "a relative path fails its assertion";
          got = (evaluate { notebooks = [ "notes.burl" ]; }).failed;
          want = [ "services.burl-recipes.notebooks: each path must start with / or ~/." ];
        }
        {
          name = "macOS fails the Linux assertion";
          got = (evaluate { notebooks = [ "~/notes.burl" ]; onLinux = false; }).failed;
          want = [ "services.burl-recipes is a systemd user timer, so Linux only. On macOS, turn it on from burl's Settings." ];
        }
      ];
      line = each:
        if each.got == each.want then "ok    ${each.name}"
        else "FAIL  ${each.name}: got ${builtins.toJSON each.got}, want ${builtins.toJSON each.want}";
      report = lib.concatMapStringsSep "\n" line cases;
      failures = lib.length (lib.filter (each: each.got != each.want) cases);
    in
    {
      checks = lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
        burl-recipes-unit = pkgs.runCommand "burl-recipes-unit" { inherit report; passAsFile = [ "report" ]; } ''
          cat "$reportPath"; echo
          if [ ${toString failures} -ne 0 ]; then
            echo "burl-recipes-unit: ${toString failures} case(s) FAILED"
            exit 1
          fi
          echo "burl-recipes-unit: all ${toString (lib.length cases)} cases ok"
          touch $out
        '';
      };
    };
}
