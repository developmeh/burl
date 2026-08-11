# Backend: Crystal service/library talking to SQLite (ADR-0011). Storage
# used to be Postgres (see git history / ADR-0004/0005/0008/0009/0010 for
# that whole arc); SQLite is a linked C library, not a server, so there is
# no postmaster to start/stop and no binaries to wrap onto PATH any more.
#
# `crystal-sqlite3` is vendored by hand, the same way
# pglite-embed/flake-module.nix vendors wasmer-crystal: `shards install`
# needs network access, which a nix build sandbox denies. Pinned to the
# exact commits `shards install` itself resolved to outside the sandbox
# (backend/shard.lock records the same versions) — re-verify both if
# shard.yml's version constraints ever change.
{ ... }:
{
  perSystem = { pkgs, burlVersion, ... }:
    let
      crystal-db-src = pkgs.fetchFromGitHub {
        owner = "crystal-lang";
        repo = "crystal-db";
        rev = "9fff44dd1f61446f9aaffafbb50c4118fe92a3dc"; # v0.14.0
        hash = "sha256-qGSeIE7LiQOosk0iGFIMCM16TFJUVC29F+/9pYp2x+g=";
      };
      crystal-sqlite3-src = pkgs.fetchFromGitHub {
        owner = "crystal-lang";
        repo = "crystal-sqlite3";
        rev = "271a1314a6c64e6c3d98942a39bf1b3e8326b190"; # v0.23.0
        hash = "sha256-Tg3E99bFKI3dgBfWdz2x6rGgyweB9KE/bGGVnAJvrqk=";
      };
      vendorShards = ''
        mkdir -p lib/db lib/sqlite3
        cp -r ${crystal-db-src}/. lib/db/
        cp -r ${crystal-sqlite3-src}/. lib/sqlite3/
      '';
    in
    {
      # mkShell, not mkShellNoCC: a shell with no compiler falls through to
      # the host's /usr/bin/cc, which silently mismatches glibc versions
      # against anything here that links against a nix-built .so — the same
      # bug found and fixed in ui/flake-module.nix earlier.
      devShells.backend = pkgs.mkShell {
        packages = with pkgs; [ crystal shards sqlite ];
      };

      packages.burl-backend = pkgs.stdenv.mkDerivation {
        pname = "burl-backend";
        version = burlVersion;
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal pkgs.makeWrapper ];
        buildInputs = [ pkgs.sqlite ];
        buildPhase = ''
          ${vendorShards}
          crystal build src/backend.cr -o burl-backend --release
        '';
        installPhase = ''
          mkdir -p $out/bin
          cp burl-backend $out/bin/
        '';
      };
    };
}
