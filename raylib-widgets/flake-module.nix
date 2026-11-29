# raylib-widgets: immediate-mode UI widgets raygui doesn't provide (see
# shard.yml). Zero shard dependencies -- every widget's logic is plain
# Crystal, deliberately kept independent of raylib-cr itself -- so unlike
# backend/ and ui/ there is nothing to vendor here and no product binary.
# The one artifact worth a nix check is that its specs pass.
{ ... }:
{
  perSystem = { config, pkgs, lib, burlVersion, ... }:
    let
      specBinary = import ../nix/spec-binary.nix { inherit pkgs lib; };
    in
    {
      devShells.raylib-widgets = pkgs.mkShell {
        # A per-worktree CRYSTAL_CACHE_DIR, as `just` exports (plan 281, 121).
        shellHook = builtins.readFile ../nix/crystal-cache-hook.sh;
        packages = with pkgs; [ crystal shards ];
      };

      # `crystal docs` over this shard. Cheapest of the three by far --
      # zero dependencies means no `vendorShards` step, which is the same
      # property that lets `crystal spec` run here outside nix.
      #
      # Versioned from `VERSION` like every other derivation, even though
      # shard.yml carries its own `0.1.0`. That is deliberate and it is
      # the root flake's rule: one place a version is written down. If
      # this shard is ever actually extracted, its own shard.yml becomes
      # the source of truth and this argument goes with it -- which is
      # exactly what todotxt/flake-module.nix does since #281, a step
      # before any extraction, because `shards` reads that version
      # today and hosting is the only thing extraction changes.
      packages.raylib-widgets-docs = pkgs.stdenv.mkDerivation {
        pname = "raylib-widgets-docs";
        version = burlVersion;
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = ''
          export HOME=$TMPDIR
          crystal docs --no-color \
            --project-name=raylib-widgets \
            --project-version=${burlVersion} \
            --output=generated-docs
        '';
        installPhase = ''
          mkdir -p $out
          cp -r generated-docs/. $out/
        '';
      };

      # Compiled once and also run under kcov by checks.burl-coverage
      # (nix/spec-binary.nix).
      packages.raylib-widgets-spec-binary = specBinary.mkSpecBinary {
        dir = "raylib-widgets";
        src = specBinary.suiteSrc { dir = "raylib-widgets"; files = [ "src" "spec" "shard.yml" ]; };
      };
      checks.raylib-widgets-spec = specBinary.mkSpecCheck {
        name = "raylib-widgets-spec";
        dir = "raylib-widgets";
        bin = config.packages.raylib-widgets-spec-binary;
      };
    };
}
