# Backend: Crystal service talking to Postgres. No shard dependencies yet,
# so `crystal build` directly is enough for a nix package; once real
# dependencies land this will need a shards.lock-based vendoring step.
#
# Postgres itself is nixpkgs' `postgresql` (18.x, the latest stable release —
# ADR-0008, not the 19 beta db/ is built against). Per ADR-0005 the backend
# is what will initdb/start/stop an app-managed postgres instance, so its
# binaries (initdb, postgres, pg_ctl, psql) are on PATH both in the devShell
# and wrapped into the packaged binary — even though backend.cr doesn't
# shell out to them yet, the wiring shouldn't need revisiting once it does.
#
# See pglite-embed/flake-module.nix for the (still Proposed, ADR-0009)
# WASM-hosted-embedded-Postgres spike — that's a separate research track,
# same relationship to backend/ as db/ has, not wired in here.
{ ... }:
{
  perSystem = { pkgs, ... }: {
    # mkShell, not mkShellNoCC: a shell with no compiler falls through to
    # the host's /usr/bin/cc, which silently mismatches glibc versions
    # against anything here that links against a nix-built .so — the same
    # bug found and fixed in ui/flake-module.nix earlier.
    devShells.backend = pkgs.mkShell {
      packages = with pkgs; [ crystal shards postgresql ];
    };

    packages.burl-backend = pkgs.stdenv.mkDerivation {
      pname = "burl-backend";
      version = "0.1.0";
      src = ./.;
      nativeBuildInputs = [ pkgs.crystal pkgs.makeWrapper ];
      buildPhase = ''
        crystal build src/backend.cr -o burl-backend --release
      '';
      installPhase = ''
        mkdir -p $out/bin
        cp burl-backend $out/bin/
        wrapProgram $out/bin/burl-backend \
          --prefix PATH : ${pkgs.postgresql}/bin
      '';
    };
  };
}
