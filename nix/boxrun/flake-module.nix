# Named spec files of one shard, run as a derivation, so the daemon can
# send them to the build box like any build (`just box-spec`, plan 281,
# BUILDBOX). `just box-judge`'s derivation is `plantumlJudge`, in
# plantuml/flake-module.nix, beside the oracle it runs.
#
# A spec run is the tree's OWN spec check for that shard, with its
# buildPhase cut at the one command that runs the suite and
# `crystal spec --no-color <files>` run in its place. The check's vendoring, inputs and
# environment are then exactly that tree's, an older tree's included, and
# nothing here keeps a second copy of them to drift. The replacement
# must land exactly once: a buildPhase that names the suite's command
# twice, or not at all, is an eval error naming the check, never a run
# of the whole suite under the name of the files asked for.
#
# The build succeeds whatever the specs do, so a failing run's log can be
# read and is not rebuilt: `$out/rc` is `crystal spec`'s exit status (or 1
# for a run of no examples) and `$out/log` its output.
{ ... }:
{
  perSystem = { config, pkgs, lib, ... }:
    let
      # Each shard `just spec` takes, and the check that runs its suite.
      # `tree` is one system's outputs of a flake: its `checks` and
      # `legacyPackages`.
      specCheckOf = tree: {
        todotxt = tree.checks.todotxt-spec;
        plantuml = tree.legacyPackages.plantumlChecks.plantuml-spec;
        burl-md = tree.checks.burl-md-spec;
        burl-recipe = tree.checks.burl-recipe-spec;
        raylib-widgets = tree.checks.raylib-widgets-spec;
        raylib-compose = tree.checks.raylib-compose-spec;
        burl-otel = tree.checks.burl-otel-spec;
        backend = tree.checks.burl-backend-spec;
        ui = tree.checks.burl-ui-spec;
      };

      # The suite's command as each check spells it: the shared spec
      # binary (nix/spec-binary.nix), alone or as several processes
      # (spec-shards.sh N BINARY), or `crystal spec` itself.
      suiteCommand = "(bash /nix/store/[^ ]* [0-9]+ )?/nix/store/[^ ]*/bin/spec-binary --no-color|crystal spec --no-color";

      # `check` narrowed to `files`, which are relative to its shard.
      #
      # The buildPhase is cut where the suite's command starts, and the run
      # of the named files replaces everything from there on. What follows
      # the command in a check judges the suite's result (burl-otel's exits
      # 1 on output with no summary line), and would fail this build on a
      # result `$out/rc` is meant to carry.
      #
      # A check that runs the shared spec binary depends on it, and that
      # binary compiles every spec file of the shard, so one sibling that
      # does not compile would fail every narrowed run. The binary is
      # dropped from the cut buildPhase's dependencies, and the guard that
      # reads the directory it was compiled in reads the working directory
      # instead: `crystal spec <files>` compiles only the named files and
      # what they require, as `just spec` does.
      narrow = { check, name, files }:
        let
          parts = builtins.split "(${suiteCommand})" check.buildPhase;
          found = builtins.filter builtins.isList parts;
          command = lib.head (lib.head found);
          bin = lib.last (lib.splitString " " (lib.removeSuffix "/bin/spec-binary --no-color" command));
          # `substring` keeps the buildPhase's string context; `split`'s
          # pieces have none, so only the prefix's length is taken from them.
          setup = builtins.replaceStrings [ "cat ${bin}/compiled-in" ] [ "pwd" ]
            (builtins.substring 0 (lib.stringLength (lib.head parts)) check.buildPhase);
          withoutBinary = s: builtins.appendContext (builtins.unsafeDiscardStringContext s)
            (lib.filterAttrs (drv: _: !(lib.hasSuffix "-spec-binary.drv" drv)) (builtins.getContext s));
        in
        if lib.length found != 1 then
          throw "box-spec: ${check.name}'s buildPhase runs its suite ${toString (lib.length found)} times, not once, so it cannot be narrowed to the files named"
        else if bin != command && lib.hasInfix bin (builtins.unsafeDiscardStringContext setup) then
          throw "box-spec: ${check.name}'s buildPhase still names its spec binary after the cut, so a narrowed run would build the whole suite"
        else
          check.overrideAttrs (old: {
            name = "box-spec-${name}";
            # A run that exits 0 having run no example (a spec_helper, a
            # source file, a describe with no `it`) is refused, as
            # burl-otel's check refuses one: it reads exactly like a pass.
            buildPhase = withoutBinary setup + ''
              rc=0
              crystal spec --no-color ${lib.escapeShellArgs files} > $TMPDIR/box-spec.log 2>&1 || rc=$?
              examples=$(sed -n 's/^\([0-9][0-9]*\) examples\?,.*/\1/p' $TMPDIR/box-spec.log | tail -1)
              if [ "$rc" = 0 ] && [ "''${examples:-0}" = 0 ]; then
                echo "box-spec: crystal spec exited 0 having run ''${examples:-no} examples; that is not a pass" >> $TMPDIR/box-spec.log
                rc=1
              fi
              echo $rc > $TMPDIR/box-spec.rc
              cat $TMPDIR/box-spec.log
            '';
            installPhase = ''
              mkdir -p $out
              cp $TMPDIR/box-spec.log $out/log
              cp $TMPDIR/box-spec.rc $out/rc
            '';
          });

      # `files` are repo-relative (`backend/spec/x_spec.cr`), all in one
      # shard, which their first path component names.
      specRun = { tree, files }:
        let
          shards = lib.unique (map (f: lib.head (lib.splitString "/" f)) files);
          shard = lib.head shards;
          checks = specCheckOf tree;
          check = checks.${shard} or (throw
            "box-spec: ${shard} is not a shard with a spec check; expected one of ${lib.concatStringsSep ", " (builtins.attrNames checks)}");
        in
        if files == [ ] then throw "box-spec: no spec files named"
        else if lib.length shards != 1 then
          throw "box-spec: the files span shards (${lib.concatStringsSep ", " shards}); name files of one shard per run"
        else narrow { inherit check; name = shard; files = map (lib.removePrefix "${shard}/") files; };

      here = { inherit (config) checks legacyPackages; };
      # A file of a shard with no plain spec binary, small, with one `it`
      # per example and no loop making more.
      probe = "raylib-compose/spec/geometry_spec.cr";
      probeRun = specRun { tree = here; files = [ probe ]; };

      # A three-file suite, in the three shapes a shard's check takes: built
      # into the shared spec binary (nix/spec-binary.nix), run once or as
      # several processes, and run by
      # `crystal spec` and then refused when it printed no summary, as
      # burl-otel's check does. One file passes, one has no examples, and
      # one does not compile. Written here rather than kept as files, so
      # that no lint or spec tool in the repository finds the broken one.
      specBinary = import ../spec-binary.nix { inherit pkgs lib; };
      fixtureSrc = pkgs.runCommand "box-spec-fixture" { } ''
        mkdir -p $out/boxfix/spec
        printf 'require "spec"\ndescribe "ok" do\n  it "passes" do\n    1.should eq 1\n  end\nend\n' > $out/boxfix/spec/ok_spec.cr
        printf 'require "spec"\ndescribe "empty" do\nend\n' > $out/boxfix/spec/empty_spec.cr
        printf 'require "spec"\nthis_does_not_compile(\n' > $out/boxfix/spec/zz_broken_spec.cr
      '';
      fixtureBinCheck = specBinary.mkSpecCheck {
        name = "boxfix-spec";
        dir = "boxfix";
        bin = specBinary.mkSpecBinary { dir = "boxfix"; src = fixtureSrc; };
      };
      # As burl-backend-spec runs: the same binary, as two processes.
      fixtureShardsCheck = specBinary.mkSpecCheck {
        name = "boxfix-shards-spec";
        dir = "boxfix";
        bin = specBinary.mkSpecBinary { dir = "boxfix"; src = fixtureSrc; };
        shards = 2;
      };
      fixturePlainCheck = pkgs.stdenv.mkDerivation {
        name = "boxfix-plain-spec";
        src = fixtureSrc;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = ''
          export HOME=$TMPDIR
          cd boxfix
          set +e
          crystal spec --no-color > spec.log 2>&1
          rc=$?
          set -e
          cat spec.log
          if [ "$rc" -ne 0 ]; then exit 1; fi
          grep -q '^[0-9][0-9]* examples\?,' spec.log || { echo "exit 0 but no summary line" >&2; exit 1; }
        '';
        installPhase = "touch $out";
      };
      fixtureRun = check: file: narrow { inherit check; name = "boxfix"; files = [ "spec/${file}" ]; };
    in
    {
      legacyPackages.boxSpecRun = specRun;

      # `just box-txt-diff` and `just box-corpus-oracle` (plan 281,
      # BOXOFFLOAD): two hand-run oracle tools, each run unchanged as a
      # derivation so its JVMs run on the build box. Each is given the
      # binaries it would otherwise `nix build` itself (PLANTUML= and
      # SHARD=, ORACLE=), from this checkout, as the tool run here would
      # build them. The build succeeds whatever the tool finds: `$out/rc`
      # is its exit status and `$out/log` its output, beside the files it
      # writes. Four JVMs at a time, the heavy pool's size, because one
      # build has the whole box.
      legacyPackages.boxTxtDiff = { construct ? "", seed ? "1", count ? "100", dir ? null }:
        pkgs.runCommand "box-txt-diff"
          { nativeBuildInputs = [ pkgs.crystal pkgs.diffutils pkgs.findutils pkgs.gawk ]; } ''
          export HOME=$TMPDIR
          cp -r ${../../plantuml/tools/txt-diff} $TMPDIR/tool
          chmod -R u+w $TMPDIR/tool
          # run.sh runs itself once per diagram, through xargs, by its
          # `#!/usr/bin/env bash`, which a build sandbox does not have.
          patchShebangs $TMPDIR/tool
          rc=0
          PLANTUML=${config.packages.plantuml-oracle}/bin/plantuml \
          SHARD=${config.packages.plantuml}/bin/plantuml JOBS=4 \
            bash $TMPDIR/tool/run.sh ${if dir == null
              then lib.escapeShellArgs [ construct seed count ]
              else "--dir ${dir}"} $TMPDIR/work > $TMPDIR/tool.log 2>&1 || rc=$?
          mkdir -p $out
          cp $TMPDIR/tool.log $out/log
          echo $rc > $out/rc
          for f in classes.tsv differences.txt; do
            if [ -f $TMPDIR/work/$f ]; then cp $TMPDIR/work/$f $out/; fi
          done
          cat $out/log
        '';

      # `just box-pixel-diff` (plan 281, BOXOFFLOAD): diff-pixels.sh over
      # every same-named PNG pair of two directories, as
      # ui/spec/render/pixel-diff-dirs.sh runs it, so a batch of ImageMagick
      # compares runs on the build box. `$out/diffs` is that script's
      # output, `$out/stderr` its reasons, `$out/rc` its exit status.
      legacyPackages.boxPixelDiff = { a, b, fuzz ? "0" }:
        pkgs.runCommand "box-pixel-diff" { nativeBuildInputs = [ pkgs.imagemagick ]; } ''
          export HOME=$TMPDIR
          mkdir -p $TMPDIR/t $out
          cp ${../../ui/spec/render/pixel-diff-dirs.sh} $TMPDIR/t/pixel-diff-dirs.sh
          cp ${../../ui/spec/render/diff-pixels.sh} $TMPDIR/t/diff-pixels.sh
          rc=0
          bash $TMPDIR/t/pixel-diff-dirs.sh ${a} ${b} ${lib.escapeShellArg fuzz} \
            > $out/diffs 2> $out/stderr || rc=$?
          echo $rc > $out/rc
        '';

      # corpus/oracle.sh rewrites the corpus manifest in its own tree, so
      # it runs in a writable copy of the two directories it reads, and
      # $out/manifest.tsv is what it wrote.
      legacyPackages.boxCorpusOracle = { }:
        pkgs.runCommand "box-corpus-oracle" { } ''
          export HOME=$TMPDIR
          p=$TMPDIR/plantuml
          mkdir -p $p/tools/corpus $p/spec/fixtures
          cp ${../../plantuml/tools/corpus/oracle.sh} $p/tools/corpus/oracle.sh
          cp ${../../plantuml/picture-oracle.pin} $p/picture-oracle.pin
          cp -r ${../../plantuml/spec/fixtures/corpus} $p/spec/fixtures/corpus
          chmod -R u+w $p
          rc=0
          ORACLE=${config.packages.plantuml-oracle-picture}/bin/plantuml \
            bash $p/tools/corpus/oracle.sh -P 4 > $TMPDIR/tool.log 2>&1 || rc=$?
          mkdir -p $out
          cp $TMPDIR/tool.log $out/log
          echo $rc > $out/rc
          cp $p/spec/fixtures/corpus/manifest.tsv $out/manifest.tsv
          cat $out/log
        '';

      # box-spec's narrowing, held. Every shard's spec run evaluates (the
      # replacement lands once in each check's buildPhase), and a real run
      # of one file reports that file's examples and no more, fewer than
      # its shard's suite has. On the fixture suite, in each shape: a
      # healthy file passes beside a sibling that does not compile, so the
      # suite's spec binary is not built; a file that does not compile, or
      # runs no example, still builds, with a nonzero rc.
      #
      # The name must not end in `-spec`: burl-paired-lists reads every
      # `<name>-spec =` in a flake module as a shard's spec check, and would
      # take "box" for a shard.
      # `just box-spec TREE FILE...`'s TREE: a commit, a worktree or a
      # separate clone, each FILE checked in TREE's own repository before
      # anything builds (plan 281, burl-a8). box-spec-tree-spec.sh stubs
      # `nix`, so it builds nothing and asks no builder.
      checks.burl-box-spec-tree = pkgs.runCommand "burl-box-spec-tree"
        { nativeBuildInputs = [ pkgs.bash pkgs.git pkgs.coreutils pkgs.gnugrep pkgs.gnused ]; }
        ''
          rc=0
          bash ${./box-spec-tree-spec.sh} ${./box-run.sh} ${./box-fetch.sh} > $TMPDIR/spec.log 2>&1 || rc=$?
          cat $TMPDIR/spec.log
          [ "$rc" = 0 ] || exit 1
          grep -q '^6 ok, 0 not ok$' $TMPDIR/spec.log
          touch $out
        '';

      # `just box-judge`, `box-control` and `box-spec` build where burl-route
      # routes a boxbuild, the desktop or the AWS box, not only when
      # ~/.ssh/buildbox.addr exists; with no route a spec is built here and
      # the rest are refused (plan 281 BOXRUN-DESK). box-run-route-spec.sh
      # stubs nix, the router, the build-slot wrapper and ssh, so it builds
      # nothing and asks no builder.
      checks.burl-box-run-route = pkgs.runCommand "burl-box-run-route"
        { nativeBuildInputs = [ pkgs.bash pkgs.git pkgs.coreutils pkgs.gnugrep pkgs.gnused pkgs.findutils ]; }
        ''
          rc=0
          bash ${./box-run-route-spec.sh} ${./box-run.sh} ${./box-fetch.sh} > $TMPDIR/spec.log 2>&1 || rc=$?
          cat $TMPDIR/spec.log
          [ "$rc" = 0 ] || exit 1
          grep -q '^9 ok, 0 not ok$' $TMPDIR/spec.log
          touch $out
        '';

      # `just box-judge` and `just box-oracle-cmp` refuse a LIST entry
      # outside SRC however it is written, `../x.puml` included, and pass
      # the rest on relative to SRC (plan 281 BOXJAVA, leftover 2).
      # box-list-src-spec.sh stubs `nix`, the router and the build-slot
      # wrapper, so it builds nothing and asks no box.
      checks.burl-box-list-src = pkgs.runCommand "burl-box-list-src"
        { nativeBuildInputs = [ pkgs.bash pkgs.git pkgs.coreutils pkgs.gnugrep pkgs.gnused ]; }
        ''
          rc=0
          bash ${./box-list-src-spec.sh} ${./box-run.sh} ${./box-fetch.sh} > $TMPDIR/spec.log 2>&1 || rc=$?
          cat $TMPDIR/spec.log
          [ "$rc" = 0 ] || exit 1
          grep -q '^8 ok, 0 not ok$' $TMPDIR/spec.log
          touch $out
        '';

      # `just box-goldens` and `just box-render` ask the router for a builder
      # that carries burl-render-exact (plan 281, BOXGOLDENS), so a recording
      # is never planned onto a builder whose renderer is unmeasured.
      # box-needs-spec.sh stubs the build-slot wrapper, so it builds nothing
      # and asks no builder.
      checks.burl-box-needs = pkgs.runCommand "burl-box-needs"
        { nativeBuildInputs = [ pkgs.bash pkgs.git pkgs.coreutils pkgs.gnugrep pkgs.gnused ]; }
        ''
          rc=0
          bash ${./box-needs-spec.sh} ${./box-goldens.sh} ${./box-render.sh} ${./box-fetch.sh} > $TMPDIR/spec.log 2>&1 || rc=$?
          cat $TMPDIR/spec.log
          [ "$rc" = 0 ] || exit 1
          grep -q '^4 ok, 0 not ok$' $TMPDIR/spec.log
          touch $out
        '';

      # `just box-goldens` and `just box-render` while the desktop is
      # reserved: the router pins the build to the box's store, so the build
      # needs `--eval-store auto` and the result is read out of that store
      # (plan 281, BOXEVALSTORE). box-store-spec.sh stubs the wrapper, the
      # router and nix, so it builds nothing and asks no builder.
      checks.burl-box-store = pkgs.runCommand "burl-box-store"
        { nativeBuildInputs = [ pkgs.bash pkgs.git pkgs.coreutils pkgs.gnugrep pkgs.gnused pkgs.findutils ]; }
        ''
          rc=0
          bash ${./box-store-spec.sh} ${./box-goldens.sh} ${./box-render.sh} ${./box-fetch.sh} > $TMPDIR/spec.log 2>&1 || rc=$?
          cat $TMPDIR/spec.log
          [ "$rc" = 0 ] || exit 1
          grep -q '^29 ok, 0 not ok$' $TMPDIR/spec.log
          touch $out
        '';

      # `just box-mutant` gives every check a verdict, and stops a build that
      # hangs, on the desk-pinned route too, where no client setting reaches
      # the daemon (plan 281, SSHNG-MUTANT). box-mutant-spec.sh stubs the
      # wrapper, the router and nix, so it builds nothing and asks no builder.
      checks.burl-box-mutant = pkgs.runCommand "burl-box-mutant"
        { nativeBuildInputs = [ pkgs.bash pkgs.git pkgs.coreutils pkgs.gnugrep pkgs.gnused pkgs.gawk pkgs.diffutils ]; }
        ''
          rc=0
          bash ${./box-mutant-spec.sh} ${./box-mutant.sh} ${./box-fetch.sh} > $TMPDIR/spec.log 2>&1 || rc=$?
          cat $TMPDIR/spec.log
          [ "$rc" = 0 ] || exit 1
          grep -q '^7 ok, 0 not ok$' $TMPDIR/spec.log
          touch $out
        '';

      checks.burl-box-spec-narrowing = pkgs.runCommand "burl-box-spec-narrowing"
        {
          evaluated = map
            (s: builtins.unsafeDiscardStringContext (specRun { tree = here; files = [ "${s}/spec/x_spec.cr" ]; }).drvPath)
            (builtins.attrNames (specCheckOf here));
        }
        ''
          fail() { echo "burl-box-spec-narrowing: $*" >&2; exit 1; }
          if [ "$(cat ${probeRun}/rc)" != 0 ]; then
            cat ${probeRun}/log >&2
            fail "${probe} exited $(cat ${probeRun}/rc)"
          fi
          want=$(grep -cE '^\s*it ' ${../../${probe}})
          suite=$(cat ${../../raylib-compose/spec}/*_spec.cr | grep -cE '^\s*it ')
          got=$(sed -n 's/^\([0-9][0-9]*\) examples\?,.*/\1/p' ${probeRun}/log | tail -1)
          echo "burl-box-spec-narrowing: ${probe}: $got examples run, $want in the file, $suite in the suite"
          if [ "$got" != "$want" ] || [ "$want" -ge "$suite" ]; then
            cat ${probeRun}/log >&2
            fail "expected exactly the file's $want examples, out of the suite's $suite"
          fi

          ${lib.concatMapStrings (c: ''
            r=${fixtureRun c "ok_spec.cr"}
            [ "$(cat $r/rc)" = 0 ] && grep -q '^1 examples\?, 0 failures' $r/log \
              || { cat $r/log >&2; fail "${c.name}: ok_spec.cr beside a broken sibling: rc $(cat $r/rc), wanted 0 and 1 example"; }
            for f in zz_broken_spec.cr empty_spec.cr; do
              case $f in
                zz_broken_spec.cr) r=${fixtureRun c "zz_broken_spec.cr"}; why='^Error: ' ;;
                empty_spec.cr) r=${fixtureRun c "empty_spec.cr"}; why='having run 0 examples; that is not a pass' ;;
              esac
              [ "$(cat $r/rc)" != 0 ] || { cat $r/log >&2; fail "${c.name}: $f read rc 0"; }
              grep -q "$why" $r/log || { cat $r/log >&2; fail "${c.name}: $f's log does not say why ($why)"; }
              echo "burl-box-spec-narrowing: ${c.name}: $f: rc $(cat $r/rc)"
            done
          '') [ fixtureBinCheck fixtureShardsCheck fixturePlainCheck ]}
          touch $out
        '';
    };
}
