# muta-cr inside burl: the mutation and reverse-coverage shard, built and
# checked by the root flake like ui/ and plantuml/, and moved to its own
# repository once plan 310's slice 5-6 is done (Paul, 2026-12-10).
#
#   packages.muta-cr                 the `muta-cr` command
#   packages.muta-cr-coverage-map    burl's coverage map: backend.tsv and
#                                    ui.tsv, which muta-cr.yml's map_command
#                                    builds for `muta-cr coverage`
#   checks.muta-cr-spec              muta-cr's suite on burl's Crystal, with
#                                    kcov; no example may pend
#   checks.muta-cr-spec-floor        the same suite on the Crystal nixpkgs
#                                    ships, the floor muta-cr/shard.yml names
#   checks.muta-cr-no-burl           muta-cr/src names nothing of burl, and
#                                    two planted violations are refused
#   checks.muta-cr-gate-mutants      each guard of the release gate removed
#   checks.muta-cr-runner-mutants    in turn, and each guard of `muta-cr run`:
#                                    exactly the named examples go red
#
# The maps are packages rather than checks: each runs a whole root's suite
# once per spec file under kcov, which the batch check has no use for.
{ ... }:
{
  perSystem = { config, pkgs, lib, inputs', ... }:
    let
      isLinux = pkgs.stdenv.hostPlatform.isLinux;

      src = lib.fileset.toSource {
        root = ./.;
        fileset = lib.fileset.unions [
          ./shard.yml
          ./src
          ./spec
          ./examples
        ];
      };

      # The suite and the build, for a given package set. The suite's
      # integration specs run the real `crystal` and `kcov` and pend
      # themselves when either is missing, and a pending run still exits
      # 0, so the summary must say 0 pending. util-linux is `setsid`,
      # which the runner starts every spec run through.
      suiteFor = name: p: p.stdenv.mkDerivation {
        inherit name src;
        nativeBuildInputs = [ p.crystal p.kcov p.git p.util-linux ];
        buildInputs = [ p.libyaml ];
        buildPhase = ''
          export HOME=$TMPDIR CRYSTAL_CACHE_DIR=$TMPDIR/crystal-cache
          crystal --version
          crystal build --no-codegen src/main.cr
          crystal build --no-codegen examples/pipeline_demo.cr
          set +e
          crystal spec --verbose --no-color > spec.log 2>&1
          status=$?
          set -e
          cat spec.log
          [ "$status" = 0 ] || exit "$status"
          if ! grep -Eq '^[0-9]+ examples?, 0 failures?, 0 errors?, 0 pending$' spec.log; then
            echo "muta-cr specs: the summary is not all run and all green:" >&2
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

      muta-cr = pkgs.stdenv.mkDerivation {
        pname = "muta-cr";
        version = "0.1.0";
        inherit src;
        nativeBuildInputs = [ pkgs.crystal ];
        buildInputs = [ pkgs.libyaml ];
        buildPhase = ''
          export HOME=$TMPDIR CRYSTAL_CACHE_DIR=$TMPDIR/crystal-cache
          crystal build src/main.cr -o muta-cr
        '';
        installPhase = ''
          install -Dm755 muta-cr $out/bin/muta-cr
        '';
        meta.mainProgram = "muta-cr";
      };

      config-file = ../muta-cr.yml;

      # Replaces `old` in `text` once, and fails evaluation unless it
      # occurs exactly once: a map that ran the suite twice, or not at all,
      # would still build.
      # The count is taken on copies without string context, because a
      # regex may not name a store path, and the line names two.
      replaceOnce = what: old: new: text:
        let
          bare = builtins.unsafeDiscardStringContext;
          count = (builtins.length (builtins.split (lib.escapeRegex (bare old)) (bare text)) - 1) / 2;
        in
        assert lib.assertMsg (count == 1)
          "muta-cr: ${what}: expected the line `${lib.removeSuffix "\n" (bare old)}` exactly once, found it ${toString count} times";
        builtins.replaceStrings [ old ] [ new ] text;

      # Sets `jobs`, how many processes a check of this file runs at once:
      # NIX_BUILD_CORES, and never more than `most`. Nix's 0 means every
      # core, so it gives `most` too.
      jobsUpTo = most: ''
        jobs=''${NIX_BUILD_CORES:-1}
        [ "$jobs" -ge 1 ] && [ "$jobs" -le ${toString most} ] || jobs=${toString most}'';

      # The guard suites' limit. Each arm is a `crystal spec` compile of
      # 1.0 to 1.2 GB, and nix gives every check all the cores: on
      # 2026-12-24 two suites together ran 32 each on the desk (32 cores,
      # 46 GB), which put 23 GB in swap, took the load to 386 and made ssh
      # time out. Six are about 7 GB a suite, 14 GB for both.
      compilesAtOnce = 6;

      # `muta-cr map` for one root, in place of the line that runs its
      # suite. Everything the spec check sets up before that line (shards,
      # fixtures, environment) is kept, so the map runs the suite the check
      # passes. Up to 8 runs at a time.
      mapLine = root: extra: ''
        ${jobsUpTo 8}
        muta-cr map --config ${config-file} --root ${root} --root-dir "$PWD" \
          --bare --jobs "$jobs" --out "$out" ${extra}
      '';

      mapOf = root: check: old: extra: check.overrideAttrs (prev: {
        name = "muta-cr-coverage-map-${root}";
        nativeBuildInputs = (prev.nativeBuildInputs or [ ]) ++ [ pkgs.kcov muta-cr ];
        buildPhase = replaceOnce "the ${root} map" old (mapLine root extra) prev.buildPhase;
        installPhase = "true";
      });

      backend-check = config.checks.burl-backend-spec;
      backend-map = mapOf "backend" backend-check backend-check.passthru.suiteRun
        "--binary ${backend-check.passthru.bin}/bin/spec-binary";
      # ui's spec check compiles with `crystal spec`; muta-cr compiles the
      # same specs itself, with -no-pie for kcov.
      ui-map = mapOf "ui" config.checks.burl-ui-spec "crystal spec --no-color\n" "";

      # burl's own sources, as `muta-cr sites` reads them: every .cr file
      # under backend/src and ui/src, a superset of the population a run
      # mutates (mutation/population.sh), with the config whose macro
      # flags decide the live branches.
      burl-tree = lib.fileset.toSource {
        root = ../.;
        fileset = lib.fileset.unions [
          ../muta-cr.yml
          (lib.fileset.fileFilter (f: f.hasExt "cr") ../backend/src)
          (lib.fileset.fileFilter (f: f.hasExt "cr") ../ui/src)
        ];
      };
      bash-sites = lib.fileset.toSource {
        root = ../mutation;
        fileset = lib.fileset.unions [ ../mutation/mask.awk ../mutation/sites.awk ];
      };
      listTree = ''
        cp -r ${burl-tree} tree && chmod -R u+w tree
        (cd tree && find backend/src ui/src -name '*.cr' | LC_ALL=C sort) > files
      '';

      # The sites of every file in burl's tree from muta-cr and from the
      # bash tool, with the rows only one of them lists. A report, not a
      # check: which rows differ changes with the tree, and plan 310's
      # slice 5-2 explains each at a named master.
      sites-tree = pkgs.runCommand "muta-cr-sites-tree" { nativeBuildInputs = [ muta-cr ]; } ''
        ${listTree}
        mkdir -p $out
        (cd tree && muta-cr sites --config muta-cr.yml --rev tree --files ../files) > $out/muta-cr.txt
        (cd tree && xargs grep -Hn ''' < ../files | awk -f ${bash-sites}/mask.awk -f ${bash-sites}/sites.awk) > $out/awk.txt
        tail -n +2 $out/muta-cr.txt | LC_ALL=C sort > m
        LC_ALL=C sort $out/awk.txt > a
        LC_ALL=C comm -23 m a > $out/muta-cr-only.txt
        LC_ALL=C comm -13 m a > $out/awk-only.txt
        echo "files $(wc -l < files) muta-cr $(wc -l < m) awk $(wc -l < a) muta-cr-only $(wc -l < $out/muta-cr-only.txt) awk-only $(wc -l < $out/awk-only.txt)" | tee $out/summary
      '';

      sitesChecks = {
        # Every fixture under spec/fixtures/sites differs from the bash tool
        # by exactly the rows awk-parity.tsv lists, each naming an awk defect.
        # Over burl's tree it names each site the bash tool lists inside a
        # `macro` definition, which muta-cr leaves unlisted, and counts them
        # in the verdict.
        muta-cr-sites-parity = pkgs.runCommand "muta-cr-sites-parity" { } ''
          set -o pipefail
          ${listTree}
          bash ${./sites-parity.sh} ${muta-cr}/bin/muta-cr ${bash-sites} ${./spec/fixtures/sites} tree files | tee verdict
          tail -1 verdict > $out
        '';

        # Every site muta-cr lists in burl's tree applies, and its edit lands
        # on the site's own line (mutation/lib.sh, mut_assert_landed). The
        # floor stops an empty listing passing: 33,953 sites in 729 files at
        # 51ea6ca6.
        muta-cr-sites-landed = pkgs.runCommand "muta-cr-sites-landed" { nativeBuildInputs = [ muta-cr ]; } ''
          ${listTree}
          (cd tree && muta-cr sites --config muta-cr.yml --rev tree --files ../files --check-landed) > sites
          n="$(($(wc -l < sites) - 1))"
          [ "$n" -ge 20000 ] || { echo "muta-cr-sites-landed: $n sites is under the floor of 20000" >&2; exit 1; }
          echo "muta-cr-sites-landed: $n sites in $(wc -l < files) files, each landed on its line" | tee $out
        '';
      };

      # Each guard of one spec suite neutered in turn, and exactly the
      # examples spec/<suite>/mutants.tsv names must go red
      # (guard-mutants.sh). One compile per arm, compilesAtOnce of them at a
      # time.
      mutantsOf = name: suites: pkgs.stdenv.mkDerivation {
        inherit name src;
        nativeBuildInputs = [ pkgs.crystal pkgs.git pkgs.util-linux ];
        buildInputs = [ pkgs.libyaml ];
        buildPhase = ''
          export HOME=$TMPDIR
          ${jobsUpTo compilesAtOnce}
          echo "$jobs compiles at a time (NIX_BUILD_CORES ''${NIX_BUILD_CORES:-unset})"
          : > $TMPDIR/mutants.log
          status=0
          for suite in ${lib.concatStringsSep " " suites}; do
            set +e
            bash ${./guard-mutants.sh} . "$jobs" "$suite" > $TMPDIR/suite.log 2>&1
            one=$?
            set -e
            cat $TMPDIR/suite.log
            cat $TMPDIR/suite.log >> $TMPDIR/mutants.log
            [ "$one" = 0 ] || status=$one
          done
          [ "$status" = 0 ] || exit "$status"
        '';
        installPhase = ''
          mkdir -p $out
          cp $TMPDIR/mutants.log $out/
        '';
      };

      # The release gate's guards (spec/gate), and the runner's: each guard
      # by itself (spec/runner) and each call the run loop makes to one
      # (spec/run).
      gateChecks = lib.optionalAttrs isLinux {
        muta-cr-gate-mutants = mutantsOf "muta-cr-gate-mutants" [ "gate" ];
        muta-cr-runner-mutants = mutantsOf "muta-cr-runner-mutants" [ "runner" "run" ];
      };
    in
    {
      packages = {
        inherit muta-cr;
      } // lib.optionalAttrs isLinux {
        muta-cr-coverage-map = pkgs.runCommand "muta-cr-coverage-map" { } ''
          mkdir -p $out
          ln -s ${backend-map}/backend.tsv $out/backend.tsv
          ln -s ${ui-map}/ui.tsv $out/ui.tsv
        '';
        muta-cr-sites-tree = sites-tree;
      };

      # kcov is Linux only, and the suite's integration specs need it.
      checks = lib.optionalAttrs isLinux {
        muta-cr-spec = suiteFor "muta-cr-spec" pkgs;
        muta-cr-spec-floor = suiteFor "muta-cr-spec-floor" inputs'.nixpkgs.legacyPackages;
      } // {
        muta-cr-no-burl = pkgs.runCommand "muta-cr-no-burl" { } ''
          cp -r ${src} shard && chmod -R u+w shard
          bash ${./no-burl-check.sh} shard

          # Two planted violations, each of which must be refused by name.
          plant() {
            local label="$1" line="$2"
            rm -rf planted && cp -r shard planted
            printf '%s\n' "$line" >> planted/src/muta/oracle.cr
            if bash ${./no-burl-check.sh} planted 2> planted.err; then
              echo "muta-cr-no-burl: the planted $label was not refused" >&2
              exit 1
            fi
            grep -q 'planted/src/muta/oracle.cr' planted.err || {
              echo "muta-cr-no-burl: the planted $label was refused without naming its file:" >&2
              cat planted.err >&2
              exit 1
            }
            echo "planted $label: refused"
          }
          plant "Burl:: reference" "x = Burl::Notes"
          plant "require out of muta-cr" 'require "../../../backend/src/burl"'
          touch $out
        '';
      } // sitesChecks // gateChecks;
    };
}
