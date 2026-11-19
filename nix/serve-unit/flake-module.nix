# Exports the always-on serve unit as a home-manager module (plan 1507,
# SLICE DROID-PULL): flake.homeManagerModules.burl-serve. See home-module.nix.
# Nothing here is a package or a check; a machine's own home-manager imports
# the module and turns it on.
{ self, ... }:
{
  flake.homeManagerModules.burl-serve = import ./home-module.nix { inherit self; };
}
