# A home-manager module: burl's recipe timer, declared instead of turned on
# from Settings (plan 430 RECIPE-TIMERS T4; Paul's answer to REVIEW 2188,
# item 7). The same timer `burl-backend recipes timer on PATH` installs:
# every 5 minutes it runs `burl-backend recipes timer run`, which runs the
# recipes due in each listed notebook that burl does not have open.
#
#   imports = [ inputs.burl.homeManagerModules.burl-recipes ];
#   services.burl-recipes = {
#     enable = true;
#     notebooks = [ "~/notes.burl" ];
#   };
#
# **Two ways to turn it on, one timer.** The module writes the same files
# the CLI does: the units `burl-recipes.service` and `burl-recipes.timer`,
# and the list `$XDG_CONFIG_HOME/burl/recipe-timer.json`. The list carries
# `"set_by": "home-manager"`, so `timer on`, `off` and `remove`, and the
# Settings row, leave the timer to this configuration and say so
# (`RecipeTimer::List.declared?`). A timer turned on from Settings before
# this module is enabled is in home-manager's way: run
# `burl-backend recipes timer remove` first, or home-manager stops on the
# existing unit files.
#
# **The same burl as everything else.** The package defaults to this flake's
# burl-backend, the one the same flake input installs for burl-ui. A timer
# on a newer build than the burl-ui beside it would migrate a notebook to a
# format burl-ui cannot write, as a newer burl-mcp did on 2026-11-18 (v33
# to v34). `ConditionPathExists` is the CLI unit's own guard; here the
# store path stays until the generation that names it is collected.
#
# Linux only: on macOS, `recipes timer on` installs the launchd agent.
{ self }:
{ config, lib, pkgs, ... }:
let
  cfg = config.services.burl-recipes;
  program = "${cfg.package}/bin/burl-backend";
  home = config.home.homeDirectory;
  # "~/notes.burl" as the person writes it; the list holds absolute paths,
  # as `timer on` writes them.
  expand = path: if lib.hasPrefix "~/" path then "${home}/${lib.removePrefix "~/" path}" else path;
  absolute = path: lib.hasPrefix "/" (expand path);
in
{
  options.services.burl-recipes = {
    enable = lib.mkEnableOption "burl running scheduled recipes while burl is closed";

    package = lib.mkOption {
      type = lib.types.package;
      default = self.packages.${pkgs.stdenv.hostPlatform.system}.burl-backend;
      defaultText = lib.literalExpression "inputs.burl.packages.\${system}.burl-backend";
      description = "The burl-backend the timer runs. Keep it the build burl-ui on this machine runs.";
    };

    notebooks = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "~/notes.burl" ];
      description = ''
        The .burl files whose scheduled recipes run while burl is closed:
        absolute paths, or under your home as "~/...". The timer never runs
        a notebook burl has open, and never upgrades one.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = pkgs.stdenv.hostPlatform.isLinux;
        message = "services.burl-recipes is a systemd user timer, so Linux only. On macOS, turn it on from burl's Settings.";
      }
      {
        assertion = lib.all absolute cfg.notebooks;
        message = "services.burl-recipes.notebooks: each path must start with / or ~/.";
      }
    ];

    xdg.configFile."burl/recipe-timer.json".text = builtins.toJSON {
      notebooks = map expand cfg.notebooks;
      set_by = "home-manager";
    };

    systemd.user.services.burl-recipes = {
      Unit = {
        Description = "burl: run scheduled recipes while burl is closed";
        ConditionPathExists = program;
      };
      Service = {
        Type = "oneshot";
        ExecStart = "${lib.escapeShellArg program} recipes timer run";
        # Where the list, the checks and device_id are, as burl-ui sees
        # them: home-manager's own XDG folders.
        Environment = [
          "XDG_CONFIG_HOME=${config.xdg.configHome}"
          "XDG_STATE_HOME=${config.xdg.stateHome}"
          "XDG_CACHE_HOME=${config.xdg.cacheHome}"
          "XDG_DATA_HOME=${config.xdg.dataHome}"
        ];
        Nice = 10;
      };
    };

    # On the clock's 5-minute marks, as the CLI's timer; `Persistent` runs
    # a check missed while the computer slept as soon as it wakes.
    systemd.user.timers.burl-recipes = {
      Unit.Description = "burl: check for due recipes every 5 minutes";
      Timer = {
        OnCalendar = "*:0/5";
        Persistent = true;
        AccuracySec = "1s";
      };
      Install.WantedBy = [ "timers.target" ];
    };
  };
}
