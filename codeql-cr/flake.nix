{
  # codeql-cr on its own: a CodeQL extractor pack for Crystal (plan 2459,
  # slice 2). Nothing here is wired into burl's checks.
  #
  #   nix build ./codeql-cr          # the extractor pack, in result/
  #   codeql database create DB --language=crystal \
  #     --search-path=$(readlink -f result) --source-root=codeql-cr/fixtures/basic
  #   codeql query run --database=DB \
  #     --additional-packs=codeql-cr/ql codeql-cr/ql/src/TopLevelDefs.ql
  #
  # The dev shell carries nixpkgs' `codeql` (unfree, 2.25.6 at this pin),
  # allowed by name alone. Pass the pack's resolved store path to
  # --search-path: the CLI does not scan a symlinked root such as result/.
  description = "codeql-cr: a CodeQL extractor for Crystal, built on the compiler's parser";

  # The nixpkgs rev burl's own flake.lock and muta-cr pin (b7c2ada9).
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/b7c2ada94fe99c15b0dbcf4d11fd7850b957a436";

  # burl's own Crystal packaging (nix/crystal-pr and nix/crystal-versym),
  # so the extractor parses with the compiler burl builds with. A relative
  # path reaches outside this directory only when the flake is read from
  # burl's git tree (`nix build ./codeql-cr`), so every file here must be
  # known to git (`git add -N` is enough). `nix build path:./codeql-cr`
  # copies only this directory and cannot find ../nix.
  inputs.burl-nix = { url = "path:../nix"; flake = false; };

  outputs = { self, nixpkgs, burl-nix }:
    let
      # The Crystal this subflake builds with: an attribute of burl's
      # nix/crystal-pr/default.nix. Change this one value to try another.
      crystalVersion = "crystal_1_21";

      systems = [ "x86_64-linux" ];
      # Unfree is allowed for the CodeQL CLI alone, never globally.
      # `crystal` is replaced the way burl's flake.nix overlay does it.
      forAllSystems = f: nixpkgs.lib.genAttrs systems
        (system: f (import nixpkgs {
          inherit system;
          config.allowUnfreePredicate = p: nixpkgs.lib.getName p == "codeql";
          overlays = [
            (final: prev: {
              crystal = final.callPackage "${burl-nix}/crystal-versym/default.nix" {
                crystal = (final.callPackage "${burl-nix}/crystal-pr/default.nix" { }).${crystalVersion};
              };
            })
          ];
        }));
    in
    {
      packages = forAllSystems (pkgs: rec {
        extractor = pkgs.stdenv.mkDerivation {
          name = "codeql-cr-extractor";
          src = ./extractor;
          nativeBuildInputs = [ pkgs.crystal ];
          buildPhase = ''
            export HOME=$TMPDIR CRYSTAL_CACHE_DIR=$TMPDIR/crystal-cache
            crystal build extractor.cr -o codeql-cr-extractor
          '';
          installPhase = "install -Dm755 codeql-cr-extractor $out/bin/codeql-cr-extractor";
        };

        # The pack's layout is the one the CLI reads: codeql-extractor.yml
        # and the dbscheme at the root, the scripts under tools/, and the
        # binary under tools/<CODEQL_PLATFORM>/. The dbscheme is copied
        # from ql/lib so the database and the queries name one schema.
        pack = pkgs.runCommand "codeql-cr-pack" { } ''
          mkdir -p $out/tools/linux64
          cp ${./pack/codeql-extractor.yml} $out/codeql-extractor.yml
          cp ${./ql/lib/crystal.dbscheme} $out/crystal.dbscheme
          cp ${./ql/lib/crystal.dbscheme.stats} $out/crystal.dbscheme.stats
          install -m755 ${./pack/tools/autobuild.sh} $out/tools/autobuild.sh
          install -m755 ${./pack/tools/index-files.sh} $out/tools/index-files.sh
          ln -s ${extractor}/bin/codeql-cr-extractor $out/tools/linux64/codeql-cr-extractor
        '';

        default = pack;
      });

      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShell { packages = [ pkgs.crystal pkgs.codeql ]; };
      });
    };
}
