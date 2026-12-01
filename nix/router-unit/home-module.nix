# A home-manager module: the burl router serving every notebook attached to
# it, all the time, as a systemd user service (plan 1629, SLICE ROUTER-7).
# One process on one port answers each attached notebook at
# `http://<host>:7374/n/<name>/`; `burl-backend router attach` (or the
# router window) says which notebooks.
#
# Port 7374 must be open in the firewall of the computer that runs the
# router, or a phone on the network gets no answer. On NixOS that is
# `networking.firewall.allowedTCPPorts = [ 7374 ];` in the system
# configuration; this module does not open it.
#
#   imports = [ inputs.burl.homeManagerModules.burl-router ];
#   services.burl-router = {
#     enable = true;
#     bind = "100.64.0.7";   # the VPN address the phone remembers
#   };
#
# On NixOS the same lines go inside the user's home-manager block:
#
#   home-manager.users.me = {
#     imports = [ inputs.burl.homeManagerModules.burl-router ];
#     services.burl-router.enable = true;
#   };
#
# then `burl-backend router attach ~/notes.burl` once, as that user. The
# unit reads the attached list when it starts and again at every restart.
#
# **A user unit, because the notebooks are the user's** (plan 1629, D11).
# It runs as the user who owns them and reads that user's identity.json,
# host key and Stop list from the same ~/.config an interactive
# `burl-backend router` uses, so a pairing made in burl-ui carries over and
# a restart or a reboot presents one key. It needs no ssh-agent: serving a
# signed request verifies stored keys, and only Accept signs.
#
# **The same burl as everything else.** The package defaults to this
# flake's burl-backend, the one the same flake input installs for burl-ui
# and burl-mcp. A router on a newer build than the burl-ui beside it would
# migrate an attached notebook to a format burl-ui cannot write, as a newer
# burl-mcp did on 2026-11-18 (v33 to v34); the router refuses a notebook in
# another format before it opens it, but only the same build agrees what
# "another" means.
#
# **The control socket.** systemd gives a user service XDG_RUNTIME_DIR, so
# the router's socket is $XDG_RUNTIME_DIR/burl-router.sock, the path the
# window and `burl-backend router list` look for. Set BURL_ROUTER_SOCKET
# in both places to move it.
#
# **Compaction.** The router compacts each notebook that has garbage to give
# back when it stops (a stop, `systemctl --user stop burl-router`, is the
# point at which it may take seconds) and when told to, never on a timer
# of its own. `burl-backend router compact [NAME]` tells the running router
# to, and prints how long each took. **A compaction freezes everything the
# router serves for its duration**: the router is one thread, so every
# notebook waits, not only the one compacted. A phone request that arrives
# meanwhile is answered afterwards, not dropped, and fails only if the
# phone's own timeout is shorter. VACUUM alone took 4.9 s on a 654 MB
# notebook (2026-11-22), and the prune and the tail come on top, so run it
# when no phone syncs, nightly say. With home-manager:
#
#   systemd.user.services.burl-router-compact = {
#     Unit.Description = "burl router: compact the notebooks that need it";
#     Service = {
#       Type = "oneshot";
#       ExecStart = "${config.services.burl-router.package}/bin/burl-backend router compact";
#       Environment = [ "XDG_RUNTIME_DIR=%t" ];
#     };
#   };
#   systemd.user.timers.burl-router-compact = {
#     Unit.Description = "burl router: nightly compaction";
#     Timer = { OnCalendar = "*-*-* 03:30:00"; Persistent = true; };
#     Install.WantedBy = [ "timers.target" ];
#   };
#
# The command exits 1 when no router is running (a stopped router compacts
# what needs it as it stops), which shows in the timer's unit status.
#
# **Pairing needs a person.** The router prints no code to the journal,
# since anyone who can read the journal could use it (N4): the router
# window and `burl-backend code`, run as the same user, show each
# notebook's code. It takes no new pair
# until a person presses Accept in the router window (plan 1629, ROUTER-3):
# an unattended router cannot take a new pair, and a machine already linked
# to a notebook (through burl-ui's serve) syncs signed with no code.
#
# **A minimal environment.** A unit gets no shell profile, no git and no
# sh; nix/router-unit/try-unit.sh starts the router under exactly the
# environment evaluated here, with nothing else.
{ self }:
{ config, lib, pkgs, ... }:
let
  cfg = config.services.burl-router;
in
{
  options.services.burl-router = {
    enable = lib.mkEnableOption "the burl router serving every attached notebook all the time";

    package = lib.mkOption {
      type = lib.types.package;
      default = self.packages.${pkgs.stdenv.hostPlatform.system}.burl-backend;
      defaultText = lib.literalExpression "inputs.burl.packages.\${system}.burl-backend";
      description = "The burl-backend that serves. Keep it the build burl-ui on this machine runs.";
    };

    bind = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1";
      example = "100.64.0.7";
      description = ''
        The address to listen on. The default reaches nothing beyond this
        machine; a phone needs the machine's VPN address. Any address other
        than loopback also announces each notebook with mDNS on the local
        network (burl-backend(1), router).
      '';
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 7374;
      description = "The port; 7374 is the router's own default, beside serve's 7373.";
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.user.services.burl-router = {
      Unit = {
        Description = "burl router: every attached notebook on one port";
        After = [ "network-online.target" ];
      };
      Service = {
        ExecStart = lib.escapeShellArgs [
          "${cfg.package}/bin/burl-backend" "router"
          "--bind=${cfg.bind}" "--port=${toString cfg.port}"
        ];
        # %h is the user's home: the same config directory an interactive
        # router uses, so the host key, the attached list, the identity and
        # the Stop list stay one set.
        Environment = [
          "XDG_CONFIG_HOME=%h/.config"
          "XDG_CACHE_HOME=%h/.cache"
          "XDG_STATE_HOME=%h/.local/state"
        ];
        Restart = "on-failure";
        RestartSec = 5;
        # Room for a stop-time compaction of a large notebook: systemd's
        # default 90 s would kill a router part-way through a 654 MB VACUUM.
        TimeoutStopSec = 600;
      };
      Install.WantedBy = [ "default.target" ];
    };
  };
}
