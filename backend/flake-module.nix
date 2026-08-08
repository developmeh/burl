# Backend: Crystal service talking to Postgres. No shard dependencies yet,
# so `crystal build` directly is enough for a nix package; once real
# dependencies land this will need a shards.lock-based vendoring step.
{ ... }:
{
  perSystem = { pkgs, ... }: {
    devShells.backend = pkgs.mkShellNoCC {
      packages = with pkgs; [ crystal shards ];
    };

    packages.burl-backend = pkgs.stdenvNoCC.mkDerivation {
      pname = "burl-backend";
      version = "0.1.0";
      src = ./.;
      nativeBuildInputs = [ pkgs.crystal ];
      buildPhase = ''
        crystal build src/backend.cr -o burl-backend --release
      '';
      installPhase = ''
        mkdir -p $out/bin
        cp burl-backend $out/bin/
      '';
    };
  };
}
