# raylib-widgets: immediate-mode UI widgets raygui doesn't provide (see
# shard.yml). Zero shard dependencies -- every widget's logic is plain
# Crystal, deliberately kept independent of raylib-cr itself -- so unlike
# backend/ and ui/ there is nothing to vendor here and no binary to build.
# The one artifact worth a nix check is that its specs pass.
{ ... }:
{
  perSystem = { pkgs, burlVersion, ... }:
    {
      devShells.raylib-widgets = pkgs.mkShell {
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

      checks.raylib-widgets-spec = pkgs.stdenv.mkDerivation {
        name = "raylib-widgets-spec";
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = ''
          export HOME=$TMPDIR
          crystal spec --no-color
        '';
        installPhase = "touch $out";
      };
    };
}
