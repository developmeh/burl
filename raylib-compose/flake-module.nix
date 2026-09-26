# raylib-compose: the UI-composition kit (#571; ADRs 0046-0048). Its
# protocol is plain Crystal and `raylib-compose.cr` does not require the
# raylib adapter, so its specs run with `crystal spec` and no vendoring
# at all -- raylib-widgets' shape. The adapter is compiled, and checked,
# by `packages.burl-ui`, the one binary that draws through it.
{ ... }:
{
  perSystem = { pkgs, ... }:
    {
      devShells.raylib-compose = pkgs.mkShell {
        packages = with pkgs; [ crystal shards ];
      };

      checks.raylib-compose-spec = pkgs.stdenv.mkDerivation {
        name = "raylib-compose-spec";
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
