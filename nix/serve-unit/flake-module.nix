# Exports the always-on units as home-manager modules:
#   flake.homeManagerModules.burl-serve   (plan 1507, SLICE DROID-PULL;
#                                          ./home-module.nix)
#   flake.homeManagerModules.burl-router  (plan 1629, SLICE ROUTER-7;
#                                          ../router-unit/home-module.nix)
# Both sit in one definition because flake-parts has no option to merge
# `flake.homeManagerModules` across modules: a second definition in another
# file is an error. Nothing here is a package or a check; a machine's own
# home-manager imports a module and turns it on.
{ self, ... }:
{
  flake.homeManagerModules = {
    burl-serve = import ./home-module.nix { inherit self; };
    burl-router = import ../router-unit/home-module.nix { inherit self; };
  };
}
