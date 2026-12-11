# codeql-cr inside burl: a CodeQL extractor for Crystal, built on the
# compiler's own parser, and the queries over what it extracts (plan 2459).
# It moves to its own repository once it is promoted (Paul, 2026-12-10).
#
#   packages.codeql-cr-extractor   the extractor binary
#   packages.codeql-cr-pack        the extractor pack the CodeQL CLI loads
#                                  with --search-path (Linux only)
#   devShells.codeql-cr            burl's Crystal and the CodeQL CLI, for
#                                  `just codeql-demo` (Linux only)
#   checks.codeql-cr-spec          the shard's suite, TRAP goldens included;
#                                  no example may pend
#   checks.codeql-cr-dbscheme      the tables the extractor writes and the
#                                  tables crystal.dbscheme declares agree
#   checks.codeql-cr-demo-app      the demo app builds and behaves as the
#                                  demo says it does
#   checks.codeql-cr-no-burl       codeql-cr/src names nothing of burl
#
# The CodeQL CLI is unfree and may not be redistributed (its LICENSE.md),
# so it comes from a package set of its own that allows that one package,
# and only the dev shell uses it. A check that needed it would put it in
# what `nix flake check` builds and what a cache push could carry.
# `just codeql-cr-no-codeql` (codeql-cr/no-codeql-check.sh) proves no
# check or package here does. It is a recipe because neither way a check
# could read the closures works on this setup: pure evaluation refuses to
# read a .drv file, and a build handed the .drv files cannot be copied to
# the desktop's store, which asks for an output nobody built
# (coreutils-9.11-debug, 2026-12-11).
{ inputs, ... }:
{
  perSystem = { pkgs, lib, system, ... }:
    let
      isLinux = pkgs.stdenv.hostPlatform.isLinux;

      srcOf = paths: lib.fileset.toSource {
        root = ./.;
        fileset = lib.fileset.unions paths;
      };
      extractorSrc = srcOf [ ./shard.yml ./src ];
      specSrc = srcOf [ ./shard.yml ./src ./spec ./fixtures ./demo/app/src ./demo/broken ];
      dbschemeSrc = srcOf [ ./src ./tools ./ql/lib/crystal.dbscheme ./fixtures ./demo/app/src ./demo/broken ];
      demoAppSrc = srcOf [ ./demo/app ./demo/app-check.sh ];

      crystalEnv = ''
        export HOME=$TMPDIR CRYSTAL_CACHE_DIR=$TMPDIR/crystal-cache
      '';

      extractor = pkgs.stdenv.mkDerivation {
        pname = "codeql-cr-extractor";
        version = "0.1.0";
        src = extractorSrc;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = crystalEnv + ''
          crystal build src/main.cr -o codeql-cr-extractor
        '';
        installPhase = "install -Dm755 codeql-cr-extractor $out/bin/codeql-cr-extractor";
        meta.mainProgram = "codeql-cr-extractor";
      };

      # The layout the CLI reads: codeql-extractor.yml and the dbscheme at
      # the root, the scripts under tools/, and the binary under
      # tools/<CODEQL_PLATFORM>/. The dbscheme is copied from ql/lib so the
      # database and the queries name one schema.
      pack = pkgs.runCommand "codeql-cr-pack" { } ''
        mkdir -p $out/tools/linux64
        cp ${./pack/codeql-extractor.yml} $out/codeql-extractor.yml
        cp ${./ql/lib/crystal.dbscheme} $out/crystal.dbscheme
        cp ${./ql/lib/crystal.dbscheme.stats} $out/crystal.dbscheme.stats
        install -m755 ${./pack/tools/autobuild.sh} $out/tools/autobuild.sh
        install -m755 ${./pack/tools/index-files.sh} $out/tools/index-files.sh
        ln -s ${extractor}/bin/codeql-cr-extractor $out/tools/linux64/codeql-cr-extractor
      '';

      codeqlPkgs = import inputs.nixpkgs {
        inherit system;
        config.allowUnfreePredicate = p: lib.getName p == "codeql";
      };

      spec = pkgs.stdenv.mkDerivation {
        name = "codeql-cr-spec";
        src = specSrc;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = crystalEnv + ''
          crystal --version
          set +e
          crystal spec --verbose --no-color > spec.log 2>&1
          status=$?
          set -e
          cat spec.log
          [ "$status" = 0 ] || exit "$status"
          if ! grep -Eq '^[0-9]+ examples?, 0 failures?, 0 errors?, 0 pending$' spec.log; then
            echo "codeql-cr specs: the summary is not all run and all green:" >&2
            grep -E '^[0-9]+ examples?,' spec.log >&2 || echo "(no summary line)" >&2
            exit 1
          fi
        '';
        installPhase = ''
          mkdir -p $out
          crystal --version | head -1 > $out/crystal-version
          grep -E '^[0-9]+ examples?,' spec.log > $out/summary
        '';
      };

      dbscheme = pkgs.stdenv.mkDerivation {
        name = "codeql-cr-dbscheme";
        src = dbschemeSrc;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = crystalEnv + ''
          crystal build tools/dbscheme_check.cr -o dbscheme-check
          find fixtures demo/app/src demo/broken -name '*.cr' | sort > files.txt
          ${extractor}/bin/codeql-cr-extractor extract --file-list files.txt \
            --source-archive-dir archive --output-dir trap
          ./dbscheme-check ql/lib/crystal.dbscheme src trap

          # Three planted faults, each of which must be refused by name.
          refused() {
            local label="$1" name="$2"; shift 2
            if ./dbscheme-check "$@" 2> planted.err; then
              echo "codeql-cr-dbscheme: the planted $label was not refused" >&2
              exit 1
            fi
            grep -q "$name" planted.err || {
              echo "codeql-cr-dbscheme: the planted $label was refused without naming $name:" >&2
              cat planted.err >&2
              exit 1
            }
            echo "planted $label: refused"
          }
          grep -v 'int arg_count: int ref,' ql/lib/crystal.dbscheme > short.dbscheme
          refused "column dropped from calls" calls short.dbscheme src trap
          { cat ql/lib/crystal.dbscheme; echo 'orphans(unique int id: @orphan);'; } > extra.dbscheme
          refused "table nothing writes" orphans extra.dbscheme src trap
          cp -r trap ghost && echo 'ghosts(#0)' >> "$(find ghost -name '*.trap' | head -1)"
          refused "table missing from the dbscheme" ghosts ql/lib/crystal.dbscheme src ghost
        '';
        installPhase = "touch $out";
      };

      demoApp = pkgs.stdenv.mkDerivation {
        name = "codeql-cr-demo-app";
        src = demoAppSrc;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = crystalEnv + ''
          (cd demo/app && crystal build src/pingnote.cr -o ../../pingnote)
          bash demo/app-check.sh ./pingnote

          # A stand-in that runs nothing must fail the same checks: an
          # app-check.sh that passed it would pass without the app.
          printf '#!/bin/sh\nexit 0\n' > inert && chmod +x inert
          if bash demo/app-check.sh ./inert > inert.log 2>&1; then
            echo "codeql-cr-demo-app: app-check.sh passed a program that does nothing" >&2
            exit 1
          fi
          echo "planted inert program: refused"
        '';
        installPhase = "touch $out";
      };

      noBurl = pkgs.runCommand "codeql-cr-no-burl" { } ''
        cp -r ${extractorSrc} shard && chmod -R u+w shard
        bash ${./no-burl-check.sh} shard

        # Two planted violations, each of which must be refused by name.
        plant() {
          local label="$1" line="$2"
          rm -rf planted && cp -r shard planted
          printf '%s\n' "$line" >> planted/src/codeql_cr.cr
          if bash ${./no-burl-check.sh} planted 2> planted.err; then
            echo "codeql-cr-no-burl: the planted $label was not refused" >&2
            exit 1
          fi
          grep -q 'planted/src/codeql_cr.cr' planted.err || {
            echo "codeql-cr-no-burl: the planted $label was refused without naming its file:" >&2
            cat planted.err >&2
            exit 1
          }
          echo "planted $label: refused"
        }
        plant "Burl:: reference" "x = Burl::Notes"
        plant "require out of codeql-cr" 'require "../../backend/src/burl"'
        touch $out
      '';
    in
    {
      packages = {
        codeql-cr-extractor = extractor;
      } // lib.optionalAttrs isLinux {
        codeql-cr-pack = pack;
      };

      devShells = lib.optionalAttrs isLinux {
        codeql-cr = pkgs.mkShell { packages = [ pkgs.crystal codeqlPkgs.codeql ]; };
      };

      checks = {
        codeql-cr-spec = spec;
        codeql-cr-dbscheme = dbscheme;
        codeql-cr-demo-app = demoApp;
        codeql-cr-no-burl = noBurl;
      };
    };
}
