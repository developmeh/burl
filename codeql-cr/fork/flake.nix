{
  description = "A CodeQL extractor for Crystal, built on the compiler's own parser, and queries over what it extracts";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  # The revision whose Crystal is 1.21.0, which the schema in ql/lib and the
  # spec goldens were written with. cache.nixos.org holds that build.
  inputs.nixpkgs-crystal.url = "github:NixOS/nixpkgs/186a8826f227d396f73f385957131ba750a91575";

  # x86-64 Linux only: the extractor pack holds the binary under linux64.
  outputs = { self, nixpkgs, nixpkgs-crystal }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      lib = pkgs.lib;
      crystal = nixpkgs-crystal.legacyPackages.${system}.crystal_1_21;

      srcOf = paths: lib.fileset.toSource {
        root = ./.;
        fileset = lib.fileset.unions paths;
      };

      # A Crystal program makes a pipe it inherits non-blocking, and the
      # build log is one. `own_pipe` gives it a pipe of its own.
      crystalEnv = ''
        export HOME=$TMPDIR CRYSTAL_CACHE_DIR=$TMPDIR/crystal-cache
        set -o pipefail
        own_pipe() { "$@" 2>&1 < /dev/null | cat; }
      '';

      extractor = pkgs.stdenv.mkDerivation {
        pname = "codeql-cr-extractor";
        version = "0.1.0";
        src = srcOf [ ./shard.yml ./src ];
        nativeBuildInputs = [ crystal ];
        buildPhase = crystalEnv + ''
          own_pipe crystal build src/main.cr -o codeql-cr-extractor
        '';
        installPhase = "install -Dm755 codeql-cr-extractor $out/bin/codeql-cr-extractor";
        meta.mainProgram = "codeql-cr-extractor";
      };

      # The layout the CodeQL CLI loads with --search-path.
      pack = pkgs.runCommand "codeql-cr-pack" { } ''
        mkdir -p $out/tools/linux64
        cp ${./pack/codeql-extractor.yml} $out/codeql-extractor.yml
        cp ${./ql/lib/crystal.dbscheme} $out/crystal.dbscheme
        cp ${./ql/lib/crystal.dbscheme.stats} $out/crystal.dbscheme.stats
        install -m755 ${./pack/tools/autobuild.sh} $out/tools/autobuild.sh
        install -m755 ${./pack/tools/index-files.sh} $out/tools/index-files.sh
        install -m755 ${./pack/tools/qltest.sh} $out/tools/qltest.sh
        install -m755 ${./pack/tools/expansions.sh} $out/tools/expansions.sh
        ln -s ${extractor}/bin/codeql-cr-extractor $out/tools/linux64/codeql-cr-extractor
      '';

      # The specs, TRAP goldens included. No example may be pending.
      spec = pkgs.stdenv.mkDerivation {
        name = "codeql-cr-spec";
        src = srcOf [
          ./shard.yml ./src ./spec ./tools ./ql/lib/crystal.dbscheme ./ql/lib/Ast.qll
          ./ql/lib/AllAst.qll ./ql/test/macros ./fixtures ./demo/app/src ./demo/broken
        ];
        nativeBuildInputs = [ crystal ];
        buildPhase = crystalEnv + ''
          set +e
          crystal spec --verbose --no-color > spec.log 2>&1 < /dev/null
          status=$?
          set -e
          cat spec.log
          [ "$status" = 0 ] || exit "$status"
          grep -Eq '^[0-9]+ examples?, 0 failures?, 0 errors?, 0 pending$' spec.log
        '';
        installPhase = "touch $out";
      };

      # The three generated files in ql/lib are what the extractor prints.
      generated = pkgs.runCommand "codeql-cr-generated" { } ''
        for pair in dbscheme:crystal.dbscheme qll:Ast.qll qll-all:AllAst.qll; do
          ${extractor}/bin/codeql-cr-extractor ''${pair%%:*} > printed
          cmp printed ${./ql/lib}/''${pair#*:}
        done
        touch $out
      '';

      # The sample program builds and does what its comments say.
      demoApp = pkgs.stdenv.mkDerivation {
        name = "codeql-cr-demo-app";
        src = srcOf [ ./demo/app ./demo/app-check.sh ];
        nativeBuildInputs = [ crystal ];
        buildPhase = crystalEnv + ''
          (cd demo/app && own_pipe crystal build src/pingnote.cr -o ../../pingnote)
          own_pipe bash demo/app-check.sh ./pingnote
        '';
        installPhase = "touch $out";
      };

      # The CodeQL CLI is unfree and may not be redistributed, so only the
      # dev shell has it, from a package set that allows that one package.
      codeqlPkgs = import nixpkgs {
        inherit system;
        config.allowUnfreePredicate = p: lib.getName p == "codeql";
      };
    in
    {
      packages.${system} = {
        codeql-cr-extractor = extractor;
        codeql-cr-pack = pack;
        default = pack;
      };

      checks.${system} = {
        codeql-cr-spec = spec;
        codeql-cr-generated = generated;
        codeql-cr-demo-app = demoApp;
      };

      devShells.${system}.default = pkgs.mkShell {
        packages = [ crystal codeqlPkgs.codeql pkgs.jq ];
      };
    };
}
