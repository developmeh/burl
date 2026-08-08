# DB tooling: PG19 / SQL-PGQ research and the PGlite rebase patchset.
# setup.sh drives its own clone+build under db/build/, outside the nix
# store, so this module only provides the toolchain it needs — there is
# no `packages.db` yet.
{ ... }:
{
  perSystem = { pkgs, ... }: {
    devShells.db = pkgs.mkShellNoCC {
      packages = with pkgs; [
        git
        gcc
        gnumake
        bison
        flex
        perl
        readline
        zlib
        icu
        pkg-config
      ];
    };
  };
}
