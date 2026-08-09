# raylib-widgets: immediate-mode UI widgets raygui doesn't provide (see
# shard.yml). Zero shard dependencies -- every widget's logic is plain
# Crystal, deliberately kept independent of raylib-cr itself -- so unlike
# backend/ and ui/ there is nothing to vendor here and no binary to build.
# The one artifact worth a nix check is that its specs pass.
{ ... }:
{
  perSystem = { pkgs, ... }:
    {
      devShells.raylib-widgets = pkgs.mkShell {
        packages = with pkgs; [ crystal shards ];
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
