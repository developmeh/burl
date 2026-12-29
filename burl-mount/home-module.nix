# A home-manager module: burl-mount, which shows a notebook's notes as
# read-only files in a folder, installed for one user. Off unless enabled.
#
#   {
#     inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
#     inputs.home-manager.url = "github:nix-community/home-manager";
#     inputs.home-manager.inputs.nixpkgs.follows = "nixpkgs";
#     inputs.burl.url = "git+https://git.sr.ht/~ninjapanzer/burl";
#
#     outputs = { nixpkgs, home-manager, burl, ... }: {
#       homeConfigurations.me = home-manager.lib.homeManagerConfiguration {
#         pkgs = nixpkgs.legacyPackages.x86_64-linux;
#         modules = [
#           burl.homeManagerModules.burl-mount
#           {
#             home.username = "me";
#             home.homeDirectory = "/home/me";
#             home.stateVersion = "25.05";
#             programs.burl-mount.enable = true;
#           }
#         ];
#       };
#     };
#   }
#
# then `burl-mount ~/notes.burl ~/notes`.
#
# **Home-manager cannot set up FUSE.** Mounting needs a setuid `fusermount3`,
# which only the system can install. On NixOS put this in the system
# configuration:
#
#   programs.fuse.enable = true;
#
# On another distribution install its fuse3 package.
#
# The package defaults to this flake's burl-mount. It reads only a notebook of
# its own format, so keep it the build that burl on the machine runs.
#
# Linux only.
{ self }:
{ config, lib, pkgs, ... }:
let
  cfg = config.programs.burl-mount;
  linux = pkgs.stdenv.hostPlatform.isLinux;
in
{
  options.programs.burl-mount = {
    enable = lib.mkEnableOption ''
      burl-mount, a notebook's notes as read-only files in a folder. It needs a
      setuid fusermount3, which home-manager cannot install: on NixOS set
      `programs.fuse.enable = true;` in the system configuration, and on other
      systems install the fuse3 package'';

    package = lib.mkOption {
      type = lib.types.package;
      default = self.packages.${pkgs.stdenv.hostPlatform.system}.burl-mount;
      defaultText = lib.literalExpression "inputs.burl.packages.\${system}.burl-mount";
      description = "The burl-mount to install. Keep it the build burl on this machine runs.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = linux;
        message = "programs.burl-mount mounts through FUSE on Linux, so Linux only.";
      }
    ];
    home.packages = lib.optional linux cfg.package;
  };
}
