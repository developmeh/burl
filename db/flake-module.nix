# DB tooling: PG19 / SQL-PGQ research and the PGlite rebase patchset.
# setup.sh drives its own patch+build under db/build/, outside the nix
# store, but sources PostgreSQL from `packages.pg19-src` below instead of
# cloning it itself — that pins an exact commit (not a movable tag) and
# lets nix cache the fetch.
{ ... }:
{
  perSystem = { pkgs, ... }: {
    # mkShell, not mkShellNoCC — same host-toolchain-leak bug found and
    # fixed elsewhere in the flake (ui/, backend/): a shell with no
    # compiler falls through to the host's /usr/bin/cc, which mismatches
    # glibc against anything nix-built. mkShell's default stdenv already
    # provides gcc, so it's dropped from the explicit list below.
    devShells.db = pkgs.mkShell {
      packages = with pkgs; [
        git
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
