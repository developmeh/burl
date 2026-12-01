# A home-manager module: burl serving one notebook all the time, as a
# systemd user service, so a phone can pull a fork of it and send answers
# back over a VPN (plan 1507, SLICE DROID-PULL; Paul's ruling in REVIEW 1512,
# item 3: home "serving all the time as a user service").
#
# Which machine runs it is whichever machine's home-manager imports this
# module and enables it; REVIEW 1577 asks Paul which one. Keep it beside the
# notebook you edit: the service serves that file, and burl-ui's own saves
# compact it (only burl-ui compacts).
#
#   imports = [ inputs.burl.homeManagerModules.burl-serve ];
#   services.burl-serve = {
#     enable = true;
#     notebook = "/home/me/notes.burl";
#     bind = "100.64.0.7";   # the VPN address the phone remembers
#   };
#
# **The same burl as everything else.** The package defaults to this flake's
# burl-backend, the one the same flake input installs for burl-ui and
# burl-mcp. A server on a newer build than the burl-ui beside it would
# migrate the notebook to a format burl-ui cannot write, as a newer
# burl-mcp did on 2026-11-18 (v33 to v34).
#
# **One host key, kept.** serve keeps its key in $XDG_CONFIG_HOME/burl/
# serve_host_key and a phone pins its fingerprint. The unit sets
# XDG_CONFIG_HOME to the same ~/.config an interactive `burl-backend serve`
# uses, so a restart, a reboot or a serve by hand all present one key.
#
# **The code.** Until the phone signs its requests (SLICE DROID-KEY), a
# pull needs the six-digit code. A service prints none to its journal,
# since anyone who can read the journal could use it (N4); run
# `burl-backend code` as the same user to see the current one.
{ self }:
{ config, lib, pkgs, ... }:
let
  cfg = config.services.burl-serve;
  flag = name: value: "--${name}=${lib.boolToString value}";
in
{
  options.services.burl-serve = {
    enable = lib.mkEnableOption "burl serving one notebook all the time, for a phone";

    package = lib.mkOption {
      type = lib.types.package;
      default = self.packages.${pkgs.stdenv.hostPlatform.system}.burl-backend;
      defaultText = lib.literalExpression "inputs.burl.packages.\${system}.burl-backend";
      description = "The burl-backend that serves. Keep it the build burl-ui on this machine runs.";
    };

    notebook = lib.mkOption {
      type = lib.types.str;
      example = "/home/me/notes.burl";
      description = "The .burl file to serve: the one you edit, so the phone's answers land where you read them.";
    };

    bind = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1";
      example = "100.64.0.7";
      description = ''
        The address to listen on. The default reaches nothing beyond this
        machine; a phone needs the machine's VPN address. Any address other
        than loopback also announces the server with mDNS on the local
        network (burl-backend(1), serve).
      '';
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 7373;
      description = "The port; 7373 is serve's own default.";
    };

    receive = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Let a device holding the code send a .burl back to be merged (serve --receive).";
    };

    forks = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Let a device holding the code ask for a fork of one note (serve --forks).";
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.user.services.burl-serve = {
      Unit = {
        Description = "burl serving ${cfg.notebook} for a phone";
        After = [ "network-online.target" ];
      };
      Service = {
        ExecStart = lib.escapeShellArgs [
          "${cfg.package}/bin/burl-backend" "serve" cfg.notebook
          "--bind=${cfg.bind}" "--port=${toString cfg.port}"
          (flag "receive" cfg.receive) (flag "forks" cfg.forks)
        ];
        # %h is the user's home: the same config directory an interactive
        # serve uses, so the host key and its fingerprint stay one.
        Environment = [
          "XDG_CONFIG_HOME=%h/.config"
          "XDG_CACHE_HOME=%h/.cache"
          "XDG_STATE_HOME=%h/.local/state"
        ];
        Restart = "on-failure";
        RestartSec = 5;
      };
      Install.WantedBy = [ "default.target" ];
    };
  };
}
