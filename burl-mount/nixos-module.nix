# A NixOS module: burl-mount, which shows a notebook's notes as read-only
# files in a folder, installed with the FUSE it needs. Off unless enabled.
#
#   {
#     inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
#     inputs.burl.url = "git+https://git.sr.ht/~ninjapanzer/burl";
#
#     outputs = { nixpkgs, burl, ... }: {
#       nixosConfigurations.desk = nixpkgs.lib.nixosSystem {
#         system = "x86_64-linux";
#         modules = [
#           ./configuration.nix
#           burl.nixosModules.burl-mount
#           { programs.burl-mount.enable = true; }
#         ];
#       };
#     };
#   }
#
# then, as any user, `burl-mount ~/notes.burl ~/notes`.
#
# Enabling it sets `programs.fuse.enable = true;`, which installs the setuid
# `fusermount3` that mounts for an ordinary user. Nothing runs by itself: no
# service, and no mount until someone starts one.
#
# The package defaults to this flake's burl-mount. It reads only a notebook of
# its own format, so keep it the build that burl on the machine runs.
{ self }:
{ config, lib, pkgs, ... }:
let
  cfg = config.programs.burl-mount;
in
{
  options.programs.burl-mount = {
    enable = lib.mkEnableOption "burl-mount, a notebook's notes as read-only files in a folder (turns on programs.fuse)";

    package = lib.mkOption {
      type = lib.types.package;
      default = self.packages.${pkgs.stdenv.hostPlatform.system}.burl-mount;
      defaultText = lib.literalExpression "inputs.burl.packages.\${system}.burl-mount";
      description = "The burl-mount to install. Keep it the build burl on this machine runs.";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ cfg.package ];
    programs.fuse.enable = true;
  };
}
