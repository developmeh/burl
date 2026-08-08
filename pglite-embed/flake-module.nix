# Spike: genuinely embedded Postgres via ElectricSQL's PGlite WASM build,
# hosted in-process from Crystal via wasmer-crystal. Research track, same
# relationship to the rest of the repo as db/ has — not wired into
# backend/'s actual Postgres connection (ADR-0005/0008, an app-managed
# stock server) unless/until this proves out. See ADR-0009.
{ ... }:
{
  perSystem = { pkgs, ... }:
    let
      # ElectricSQL's actual shipped, working WASM artifact — not something
      # built here (that would need emsdk; see db/README.md's own "What this
      # is not"). Pinned by content hash, not by trusting unpkg to keep
      # serving the same bytes for this version forever.
      pglite-wasm = pkgs.fetchurl {
        url = "https://unpkg.com/@electric-sql/pglite@0.5.4/dist/pglite.wasm";
        hash = "sha256-ogo34uswVTrkT3KAAfDq0bMs3NU6sh+B+iEXspR+9Zk=";
      };
      # The Emscripten filesystem image (initial catalog/template)
      # pglite.wasm expects to find alongside it. Not yet consumed by
      # pglite-embed-spike (it only instantiates the module, doesn't run
      # initdb against it).
      pglite-data = pkgs.fetchurl {
        url = "https://unpkg.com/@electric-sql/pglite@0.5.4/dist/pglite.data";
        hash = "sha256-45lDwkXsMsNu2JvVAAIpyPOHSYPbk7cIHZSRVarvrr8=";
      };
      # `shards install` needs network access, which a nix build sandbox
      # denies — the same gap HANDOFF.md already flags for packages.burl-ui
      # (raylib-cr). Vendored here by hand instead of via shards.lock, pinned
      # to the exact commit v0.2.3 (what `shards install` itself resolved to
      # outside the sandbox) resolves to.
      wasmer-crystal-src = pkgs.fetchFromGitHub {
        owner = "naqvis";
        repo = "wasmer-crystal";
        rev = "258ddd2345c1725aca537c3f56de9f6e2ffc8f17"; # v0.2.3
        hash = "sha256-3PAK+rn20iM0ok71d/DOGE+YVc+tfRtpEtRHA/hK3KA=";
      };
    in
    {
      # mkShell, not mkShellNoCC — see backend/flake-module.nix's comment on
      # the same bug (no compiler in the shell falls through to the host's
      # /usr/bin/ld, which mismatches glibc against anything nix-built).
      devShells.pglite-embed = pkgs.mkShell {
        packages = with pkgs; [ crystal shards wasmer wabt ];
        WASMER_DIR = pkgs.wasmer;
        LIBRARY_PATH = "${pkgs.wasmer}/lib";
        C_INCLUDE_PATH = "${pkgs.wasmer}/include";
        LD_LIBRARY_PATH = "${pkgs.wasmer}/lib";
      };

      packages.pglite-wasm = pglite-wasm;
      packages.pglite-data = pglite-data;

      # Builds and runs against the pinned pglite.wasm, proving the
      # instantiation result reproducibly rather than relying on a local
      # /tmp spike. `nix run .#pglite-embed-spike`.
      packages.pglite-embed-spike = pkgs.stdenv.mkDerivation {
        pname = "pglite-embed-spike";
        version = "0.1.0";
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal pkgs.makeWrapper ];
        LIBRARY_PATH = "${pkgs.wasmer}/lib";
        C_INCLUDE_PATH = "${pkgs.wasmer}/include";
        WASMER_DIR = pkgs.wasmer;
        buildPhase = ''
          mkdir -p lib/wasmer
          cp -r ${wasmer-crystal-src}/. lib/wasmer/
          crystal build src/pglite_embed.cr -o pglite-embed-spike --release
        '';
        installPhase = ''
          mkdir -p $out/bin
          cp pglite-embed-spike $out/bin/
          wrapProgram $out/bin/pglite-embed-spike \
            --prefix LD_LIBRARY_PATH : ${pkgs.wasmer}/lib \
            --set PGLITE_WASM_PATH ${pglite-wasm}
        '';
      };
    };
}
