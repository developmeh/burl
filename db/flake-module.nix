# DB tooling: PG19 / SQL-PGQ research and the PGlite rebase patchset.
# setup.sh drives its own patch+build under db/build/, outside the nix
# store, but sources PostgreSQL from `packages.pg19-src` below instead of
# cloning it itself — that pins an exact commit (not a movable tag) and
# lets nix cache the fetch.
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

    # REL_19_BETA2, pinned by the commit it currently resolves to (tags can
    # move). leaveDotGit is required: setup.sh runs `git apply --3way` and
    # `git checkout HEAD -- <file>` against this tree.
    packages.pg19-src = pkgs.fetchgit {
      url = "https://github.com/postgres/postgres.git";
      rev = "7873db5369b967dd53984df34fd800003410d04f"; # REL_19_BETA2
      hash = "sha256-RowVFd6li/nfcBfkANUE76leJVKBPCLqmjm4owaetI4=";
      leaveDotGit = true;
    };
  };
}
