# Plan 1509: the performance harness (slice 0) and its gate (slice 2).
# checks.burl-perf fails only when a measure could not be taken (a write
# with no pickup, an input that missed, a server that refused);
# checks.burl-perf-gate fails on a slow number, against perf/budgets.tsv.
#
#   packages.burl-perf-synth  the synthetic large notebook's generator
#                             (perf/synth.cr)
#   packages.burl-perf-complexity  two parsers timed at 100 and 800 KB
#                             (perf/complexity.cr)
#   packages.burl-perf        `burl-perf NOTEBOOK N OUTDIR ...`: the whole
#                             harness (perf/run.sh) with everything it runs
#                             on PATH, the tree's burl-ui and burl-mcp, and
#                             software GL pinned
#   checks.burl-perf          every measure taken, from the gate's n=5 run
#                             on a synthetic notebook; $out holds summary.txt
#   checks.burl-perf-gate     that run judged against perf/budgets.tsv
#   checks.burl-perf-gate-selftest  perf/gate.sh on fixture summaries
#   checks.burl-perf-complexity-selftest  perf/complexity.cr's early stops (exponent, ceiling)
#   checks.burl-perf-summarize-selftest  perf/summarize.sh's impossible-value rule
#   checks.burl-perf-hold-selftest  perf/hold.sh: a held key is released, a missed one fails
#   checks.burl-perf-unjudged-selftest  perf/unjudged.sh: an unjudged gate is red for a
#                             maintainer, NOT JUDGED for an outsider
#   checks.burl-perf-evidence-selftest  perf/hoststat.sh and perf/worst-frames.sh on fixtures
#
# **The GL is pinned to llvmpipe, as the render harness pins it**
# (ui/flake-module.nix, softwareGlPreamble, ticket #74): Xvfb with +iglx,
# LIBGL_DRIVERS_PATH for the server and the app's unwrapped binary with
# mesa first on LD_LIBRARY_PATH. A frame time is a fact about one renderer,
# and the numbers are only comparable run to run if the renderer cannot
# change under them. On the box that is the CPU's llvmpipe; it is not
# Paul's GPU, and the frame numbers say so in their header.
#
# Linux only: Xvfb, fincore and the frame log's thread column are.
{ ... }:
{
  perSystem = { config, pkgs, lib, burlVersion, ... }:
    let
      isLinux = pkgs.stdenv.hostPlatform.isLinux;
      inherit (import ../backend/shards.nix { inherit pkgs lib; }) vendorShards;

      # The app as the render harness runs it: the unwrapped binary, mesa
      # first, LC_ALL=C.
      perfUi = pkgs.runCommand "burl-perf-ui" { nativeBuildInputs = [ pkgs.makeWrapper ]; } ''
        makeWrapper ${config.legacyPackages.plain-burl-ui}/bin/.burl-ui-wrapped $out/bin/burl-ui \
          --set LD_LIBRARY_PATH "${pkgs.mesa}/lib" \
          --set LC_ALL C
      '';

      perfDeps = with pkgs; [
        bash coreutils util-linux gawk gnugrep gnused perl socat imagemagick
        xorg-server xdpyinfo xdotool
      ];

      # Shebangs patched to the store: collector.sh hands each connection to
      # `socat EXEC:$0`, which runs it through its `#!/usr/bin/env bash`,
      # and the build sandbox has no /usr/bin/env -- so checks.burl-perf's
      # collector answered nothing and its pickup failed (2026-11-18).
      perfScripts = pkgs.runCommand "burl-perf-scripts" { buildInputs = [ pkgs.bash pkgs.perl ]; } ''
        cp -r ${lib.fileset.toSource {
          root = ../.;
          fileset = lib.fileset.unions [
            ./run.sh ./ui.sh ./hold.sh ./hoststat.sh ./mcp-latency.pl ./pickup-match.pl ./summarize.sh
            ../ui/spec/realdisplay/collector.sh ../ui/spec/realdisplay/xvfb.sh
          ];
        }} $out
        chmod -R u+w $out
        chmod +x $out/ui/spec/realdisplay/collector.sh
        patchShebangs --host $out
      '';

      # The synthetic notebook and one harness run on it, into $out: the
      # notebook generator's ids, then `burl-perf` with the opens labelled
      # so the 1,500-row table's open is a measure of its own
      # (open.frame.table). Used by checks.burl-perf (n=2) and the gate.
      synthRun = n: ''
        export HOME=$TMPDIR/home
        mkdir -p $HOME
        [ -f $TMPDIR/synth.burl ] || burl-perf-synth $TMPDIR/synth.burl > $TMPDIR/synth.json
        cat $TMPDIR/synth.json
        field() { sed -E "s/.*\"$1\":\"?([^\",}]*)\"?.*/\1/" $TMPDIR/synth.json; }
        burl-perf $TMPDIR/synth.burl ${toString n} "$1" \
          "$(field small_id)" "$(field long_id)" "$(field word)" \
          "$(field long)" "long=$(field long)" "table=$(field table)" "todo=$(field todo)" "small=$(field small)"
      '';

      # Plan 1509 slice 2: the harness at n=5, with nothing judged yet. Its
      # own derivation so that a change to the budgets or the gate re-judges
      # these samples instead of taking them again (about 10 minutes of a
      # builder).
      perfGateRun = pkgs.runCommand "burl-perf-gate-run"
        { nativeBuildInputs = [ config.packages.burl-perf config.packages.burl-perf-synth pkgs.gnused ]; } ''
        run() { ${synthRun 5} }
        run $out
        cp $TMPDIR/synth.json $out/
      '';
    in
    {
      packages = lib.optionalAttrs isLinux { burl-perf-synth = pkgs.stdenv.mkDerivation {
        pname = "burl-perf-synth";
        version = burlVersion;
        src = lib.fileset.toSource {
          root = ../.;
          fileset = lib.fileset.unions [
            ../backend/src ../backend/shard.yml ../backend/shard.lock ../backend/db/schema.sql
            ./synth.cr
          ];
        };
        nativeBuildInputs = [ pkgs.crystal ];
        buildInputs = [ pkgs.sqlite pkgs.cmark-gfm ];
        # From backend/, where vendorShards puts lib/ for `require "cmark"`
        # and the rest of the backend's dependencies to resolve against.
        buildPhase = ''
          cd backend
          ${vendorShards}
          export BURL_VERSION=${burlVersion}
          crystal build ../perf/synth.cr -o burl-perf-synth --release
        '';
        installPhase = ''
          mkdir -p $out/bin
          cp burl-perf-synth $out/bin/
        '';
      };

      # perf/complexity.cr: Markdown.parse and SourceAlign on non-ASCII
      # bodies at 100 and 800 KB, as a growth exponent (plan 1509; moved from two
      # specs by plan 281 LOADBOUNDS). Built from backend/, whose vendored
      # shards carry the same `cmark` (0.1.3) the ui pins.
      # The ui files it measures require `burl-backend/...`, the ui's name for
      # this directory, so the build links that name to it, and
      # perf/complexity.cr loads the backend by the same name: a file reached by
      # two paths is loaded twice.
      burl-perf-complexity = pkgs.stdenv.mkDerivation {
        pname = "burl-perf-complexity";
        version = burlVersion;
        src = lib.fileset.toSource {
          root = ../.;
          fileset = lib.fileset.unions [
            ../backend/src ../backend/shard.yml ../backend/shard.lock ../backend/db/schema.sql
            ../ui/src/burl_ui/markdown.cr ../ui/src/burl_ui/source_align.cr
            ./complexity.cr
          ];
        };
        nativeBuildInputs = [ pkgs.crystal ];
        buildInputs = [ pkgs.sqlite pkgs.cmark-gfm ];
        buildPhase = ''
          cd backend
          ${vendorShards}
          ln -s .. lib/burl-backend
          export BURL_VERSION=${burlVersion}
          crystal build ../perf/complexity.cr -o burl-perf-complexity --release
        '';
        installPhase = ''
          mkdir -p $out/bin
          cp burl-perf-complexity $out/bin/
        '';
      };

      burl-perf = pkgs.writeShellApplication {
        name = "burl-perf";
        runtimeInputs = perfDeps;
        text = ''
          export BURL_UI=${perfUi}/bin/burl-ui
          export BURL_MCP=${config.legacyPackages.plain-burl-mcp}/bin/burl-mcp
          export BURL_PERF_COMPLEXITY=${config.packages.burl-perf-complexity}/bin/burl-perf-complexity
          export PERF_COLLECTOR=${perfScripts}/ui/spec/realdisplay/collector.sh
          export LIBGL_DRIVERS_PATH=${pkgs.mesa}/lib/dri
          export LIBGL_ALWAYS_SOFTWARE=1
          exec bash ${perfScripts}/perf/run.sh "$@"
        '';
      };
      };

      # checks.burl-perf asserts that every measure was taken, from the
      # gate's n=5 run (perfGateRun), so the harness runs once per check
      # rather than once at n=2 for this and again at n=5 for the gate.
      # It ran its own n=2 before slice 2 (ruled by burl-coordinator, plan
      # 281, for its 9-10 minutes of box time at n=5); the gate needs n=5,
      # and sharing the run costs one harness, not two.
      #
      # checks.burl-perf-gate judges that run against perf/budgets.tsv
      # (perf/gate.sh says how). A FAIL candidate takes the harness again,
      # once, and only a budget over in both runs fails the check; one over
      # in the first only prints FLAKY. Both summaries and the verdict
      # lines are in $out and in the log.
      checks = lib.optionalAttrs isLinux {
        # perf/summarize.sh on hand-made samples: an impossible value (a
        # negative, or over ten minutes) fails the summary. Seconds.
        burl-perf-summarize-selftest = pkgs.runCommand "burl-perf-summarize-selftest"
          { nativeBuildInputs = [ pkgs.gawk pkgs.gnugrep ]; summarize = ./summarize.sh; selftest = ./summarize-selftest.sh; } ''
          bash $selftest $summarize
          touch $out
        '';

        # perf/hold.sh against stubs: the type step holds Enter until the badge
        # changes, releases it on every way out, and a key the app ignores
        # still fails at the ceiling, with no second press. Seconds.
        burl-perf-hold-selftest = pkgs.runCommand "burl-perf-hold-selftest"
          { nativeBuildInputs = [ pkgs.gnugrep ]; hold = ./hold.sh; selftest = ./hold-selftest.sh; } ''
          bash $selftest $hold
          touch $out
        '';

        # perf/ui.sh's window report: a stub app killed by SIGSEGV on the launch the
        # run measures must read "died ... signal 11" with its own words quoted, and
        # an idle live one "hung", not died. About 70 s (the idle case waits for a
        # window that never comes).
        burl-perf-window-death-selftest = pkgs.runCommand "burl-perf-window-death-selftest"
          { nativeBuildInputs = perfDeps; } ''
          export LIBGL_DRIVERS_PATH=${pkgs.mesa}/lib/dri
          export LIBGL_ALWAYS_SOFTWARE=1
          bash ${./window-death-selftest.sh} ${perfScripts}/perf/ui.sh
          touch $out
        '';

        # perf/unjudged.sh, `just check`'s reading of the gate's verdict,
        # against stubbed verdicts and builders configs: a maintainer's
        # unjudged gate is red, an outsider's is NOT JUDGED and green, and
        # a missing verdict is never a pass. Seconds.
        burl-perf-unjudged-selftest = pkgs.runCommand "burl-perf-unjudged-selftest"
          { nativeBuildInputs = [ pkgs.gnugrep ]; step = ./unjudged.sh; selftest = ./unjudged-selftest.sh; } ''
          bash $selftest $step
          touch $out
        '';

        # perf/hoststat.sh (how busy the host was across a run) and
        # perf/worst-frames.sh (a run's slowest frames, which the gate prints)
        # on hand-made inputs. Seconds.
        burl-perf-evidence-selftest = pkgs.runCommand "burl-perf-evidence-selftest"
          { nativeBuildInputs = [ pkgs.gawk pkgs.gnugrep ]; hoststat = ./hoststat.sh; worst = ./worst-frames.sh; selftest = ./evidence-selftest.sh; } ''
          bash $selftest $hoststat $worst
          touch $out
        '';

        burl-perf = pkgs.runCommand "burl-perf-check" { nativeBuildInputs = [ pkgs.gnugrep ]; } ''
          out1=${perfGateRun}
          cat $out1/summary.txt
          for m in start.cold start.warm tools_list read.small read.large grep.large search tree \
                   write.set_line write.insert write.append question.ask question.answers \
                   startup.cold startup.warm pickup.detect pickup.adopted pickup.frame pickup.answer \
                   frames.idle frames.scroll frames.type frames.type.slow_share frames.type.max frames.tree \
                   open.frame open.frame.table open.frame.dirty leave.frame open.handoff complexity.markdown.exponent complexity.align.exponent \
                   type.hold leave.hold host.busy host.iowait host.steal host.load1 \
                   host.busy.scroll host.busy.tree \
                   complexity.paragraph.exponent complexity.fence.exponent; do
            grep -q "^$m " $out1/summary.txt || { echo "burl-perf: no $m in the summary" >&2; exit 1; }
          done
          # The frame logs a red stall budget is read from (plan 1509).
          [ -s $out1/frames/frames-1.tsv ] || { echo "burl-perf: no frame log kept in $out1/frames" >&2; exit 1; }
          mkdir -p $out
          cp $out1/summary.txt $out1/synth.json $out/
        '';

        # gate.sh on fixture summaries: every verdict, the re-run, and a
        # machine with no budgets. Seconds, no harness.
        burl-perf-gate-selftest = pkgs.runCommand "burl-perf-gate-selftest"
          { nativeBuildInputs = [ pkgs.gawk pkgs.gnugrep ]; gate = ./gate.sh; selftest = ./gate-selftest.sh; budgets = ./budgets.tsv; } ''
          bash $selftest $gate $budgets
          touch $out
        '';

        # perf/ab.sh against a stub build slot and a stub nix: the two
        # revisions take turns, each run has a stamp of its own, the parts
        # are passed, a slot refusal is retried, a failed build ends it,
        # and bad arguments build nothing (plan 281, PERF-QUIET-A). Seconds.
        burl-perf-ab-selftest = pkgs.runCommand "burl-perf-ab-selftest"
          {
            nativeBuildInputs = [ pkgs.bash pkgs.git pkgs.coreutils pkgs.gawk pkgs.gnugrep pkgs.gnused pkgs.diffutils ];
            ab = ./ab.sh; abnix = ./ab.nix; fetch = ../nix/boxrun/box-fetch.sh; selftest = ./ab-selftest.sh;
          } ''
          bash $selftest $ab $abnix $fetch > $TMPDIR/log 2>&1 || { cat $TMPDIR/log; exit 1; }
          cat $TMPDIR/log
          grep -q '^8 ok, 0 not ok$' $TMPDIR/log
          touch $out
        '';

        # A call over complexity.cr's ceiling ends the run with its reason,
        # and a run under it finishes (burl-coordinator, plan 1509).
        burl-perf-complexity-selftest = pkgs.runCommand "burl-perf-complexity-selftest"
          { nativeBuildInputs = [ pkgs.gnugrep ]; selftest = ./complexity-selftest.sh; } ''
          bash $selftest ${config.packages.burl-perf-complexity}/bin/burl-perf-complexity
          touch $out
        '';

        burl-perf-gate = pkgs.runCommand "burl-perf-gate"
          {
            nativeBuildInputs = [ config.packages.burl-perf config.packages.burl-perf-synth pkgs.gnused pkgs.gawk ];
            gate = ./gate.sh;
            budgets = ./budgets.tsv;
          } ''
          mkdir -p $out
          cp ${perfGateRun}/summary.txt $out/summary-1.txt
          cat $out/summary-1.txt
          # Each run's slowest frames and every stall in the windows a stall
          # budget judges, with draw, composite and the window: a red stall
          # budget says how many frames ran long, this says which and how. The
          # gate run is its own derivation, so its frame logs stay in the store
          # when this check fails (plan 1509). Under the builder's set -e a
          # failing listing would end the check before its verdict, so its
          # exit is printed, never passed on (burl-support2).
          echo "== worst frames, run 1 (perf/worst-frames.sh; the logs: ${perfGateRun}/frames)"
          bash ${./worst-frames.sh} 5 ${perfGateRun}/frames/frames-*.tsv || echo "worst-frames: exit $? (the gate below is unaffected)"
          echo "== perf gate, run 1"
          rc=0; bash $gate $budgets $out/summary-1.txt > $out/gate-1.txt || rc=$?
          cat $out/gate-1.txt
          # $out/verdict is `judged`, or `not-judged <machine key>` when
          # budgets.tsv has no rows for this machine (gate.sh exit 3). That
          # one is not a failure HERE: inside the sandbox an outsider's
          # machine and one of our builders whose key moved look the same.
          # `just check` reads the verdict on the host (perf/unjudged.sh),
          # where a maintainer -- burl's builders config present -- is red
          # and an outsider is told NOT JUDGED (plan 1509; ruled by
          # burl-coordinator, 2026-11-20). A FAIL (1) and a broken gate (2)
          # stay red everywhere.
          case $rc in
            0) cp $out/gate-1.txt $out/gate.txt; echo judged > $out/verdict; exit 0 ;;
            1) ;;
            3)
              cp $out/gate-1.txt $out/gate.txt
              key=$(sed -nE 's/^# machine: [^,]*, //; T; s/, [0-9.]+ GiB.*//; p; q' $out/summary-1.txt)
              [ -n "$key" ] || { echo "perf gate: nothing was judged, and the summary has no machine line to name" >&2; exit 2; }
              echo "not-judged $key" > $out/verdict
              echo "perf gate: NOT JUDGED: perf/budgets.tsv has no budgets for \"$key\". The n=5 summary above is its measurement. Not failed here; \`just check\` decides (perf/unjudged.sh)." >&2
              exit 0 ;;
            *) echo "perf gate: the gate itself failed (exit $rc)" >&2; exit 1 ;;
          esac
          echo "== perf gate: a budget is over in run 1; taking the harness again, once"
          run() { ${synthRun 5} }
          run $TMPDIR/run2
          cp $TMPDIR/run2/summary.txt $out/summary-2.txt
          # The re-run lives in $TMPDIR, which a failed build discards: its
          # worst frames are printed here, in the log, which is kept.
          echo "== worst frames, run 2"
          bash ${./worst-frames.sh} 5 $TMPDIR/run2/frames/frames-*.tsv || echo "worst-frames: exit $? (the gate below is unaffected)"
          echo "== perf gate, run 1 judged again with run 2"
          rc=0; bash $gate $budgets $out/summary-1.txt $out/summary-2.txt > $out/gate.txt || rc=$?
          cat $out/gate.txt
          [ $rc = 2 ] && echo "perf gate: the re-run could not be judged with run 1 (above): a FAIL candidate that is not cleared fails" >&2
          [ $rc = 0 ] && echo judged > $out/verdict
          exit $rc
        '';
      };

      # SENDSNAPSHOT's measurement (plan 411; Paul, 2026-11-29): the frame's
      # longest gap while Send snapshots the synthetic notebook (about
      # 330 MB), in-process and as a child process, alternating. A measure,
      # judging nothing; `stamp` makes a fresh run (a routed --rebuild
      # prints no log). perf/sendsnap.cr says how.
      legacyPackages = lib.optionalAttrs isLinux rec {
        sendsnapMeasure = sendsnapMeasureWith { };
        sendsnapMeasureWith = { stamp ? "2", runs ? "3", notes ? "9000" }: pkgs.runCommand "sendsnap-measure-${stamp}"
          { nativeBuildInputs = [ pkgs.crystal pkgs.sqlite config.packages.burl-perf-synth config.legacyPackages.plain-burl-backend ]; } ''
          export HOME=$TMPDIR/home
          mkdir -p $HOME $out
          crystal build ${./sendsnap.cr} -o $TMPDIR/sendsnap --link-flags "-L${pkgs.sqlite.out}/lib -lsqlite3"
          burl-perf-synth $TMPDIR/synth.burl ${notes} > $TMPDIR/synth.json
          LD_LIBRARY_PATH=${pkgs.sqlite.out}/lib $TMPDIR/sendsnap $TMPDIR/synth.burl $TMPDIR/out ${runs} | tee $out/log
        '';

        # SENDSPEED's measurement (plan 411): where a whole-file Send's time
        # goes over localhost, upload and answer apart, per progress hook.
        # perf/sendspeed.cr says how. Built from backend/, as burl-perf-synth.
        sendspeedTool = pkgs.stdenv.mkDerivation {
          pname = "burl-perf-sendspeed";
          version = burlVersion;
          src = lib.fileset.toSource {
            root = ../.;
            fileset = lib.fileset.unions [
              ../backend/src ../backend/shard.yml ../backend/shard.lock ../backend/db/schema.sql
              ./sendspeed.cr
            ];
          };
          nativeBuildInputs = [ pkgs.crystal ];
          buildInputs = [ pkgs.sqlite pkgs.cmark-gfm ];
          buildPhase = ''
            cd backend
            ${vendorShards}
            export BURL_VERSION=${burlVersion}
            crystal build ../perf/sendspeed.cr -o burl-perf-sendspeed --release
          '';
          installPhase = ''
            mkdir -p $out/bin
            cp burl-perf-sendspeed $out/bin/
          '';
        };
        sendspeedMeasure = sendspeedMeasureWith { };
        sendspeedMeasureWith = { stamp ? "2", runs ? "2", notes ? "9000" }: pkgs.runCommand "sendspeed-measure-${stamp}"
          { nativeBuildInputs = [ sendspeedTool config.packages.burl-perf-synth config.packages.burl-backend ]; } ''
          export HOME=$TMPDIR/home
          mkdir -p $HOME $out $TMPDIR/work
          burl-perf-synth $TMPDIR/work/synth.burl ${notes} > $TMPDIR/synth.json
          burl-perf-sendspeed $TMPDIR/work/synth.burl ${config.packages.burl-backend}/bin/burl-backend ${runs} | tee $out/log
          cp $TMPDIR/work/host.log $out/host.log || true
        '';

        # SENDINGEST's measurement (plan 411): where the host's time goes
        # between a whole-file Send's last byte and its answer, step by step
        # through the import. perf/sendingest.cr says how.
        sendingestTool = pkgs.stdenv.mkDerivation {
          pname = "burl-perf-sendingest";
          version = burlVersion;
          src = lib.fileset.toSource {
            root = ../.;
            fileset = lib.fileset.unions [
              ../backend/src ../backend/shard.yml ../backend/shard.lock ../backend/db/schema.sql
              ./sendingest.cr
            ];
          };
          nativeBuildInputs = [ pkgs.crystal ];
          buildInputs = [ pkgs.sqlite pkgs.cmark-gfm ];
          buildPhase = ''
            cd backend
            ${vendorShards}
            export BURL_VERSION=${burlVersion}
            crystal build ../perf/sendingest.cr -o burl-perf-sendingest --release
          '';
          installPhase = ''
            mkdir -p $out/bin
            cp burl-perf-sendingest $out/bin/
          '';
        };
        sendingestMeasure = sendingestMeasureWith { };
        sendingestMeasureWith = { stamp ? "4", runs ? "2", notes ? "9000" }: pkgs.runCommand "sendingest-measure-${stamp}"
          { nativeBuildInputs = [ sendingestTool config.packages.burl-perf-synth ]; } ''
          export HOME=$TMPDIR/home
          mkdir -p $HOME $out $TMPDIR/work
          burl-perf-synth $TMPDIR/work/synth.burl ${notes} > $TMPDIR/synth.json
          burl-perf-sendingest $TMPDIR/work/synth.burl ${runs} | tee $out/log
        '';

        # The pass that reads a recipe's names (plan 430, slice NAMES): how
        # long it takes, and the longest it can keep other work waiting.
        # perf/namespass.cr says how. Built from backend/, as burl-perf-synth.
        namespassTool = pkgs.stdenv.mkDerivation {
          pname = "burl-perf-namespass";
          version = burlVersion;
          src = lib.fileset.toSource {
            root = ../.;
            fileset = lib.fileset.unions [
              ../backend/src ../backend/shard.yml ../backend/shard.lock ../backend/db/schema.sql
              ./namespass.cr
            ];
          };
          nativeBuildInputs = [ pkgs.crystal ];
          buildInputs = [ pkgs.sqlite pkgs.cmark-gfm ];
          buildPhase = ''
            cd backend
            ${vendorShards}
            export BURL_VERSION=${burlVersion}
            crystal build ../perf/namespass.cr -o burl-perf-namespass --release
          '';
          installPhase = ''
            mkdir -p $out/bin
            cp burl-perf-namespass $out/bin/
          '';
        };
        namespassMeasure = namespassMeasureWith { };
        namespassMeasureWith = { stamp ? "1", tasks ? "20000", notes ? "5000", passes ? "20" }: pkgs.runCommand "namespass-measure-${stamp}"
          { nativeBuildInputs = [ namespassTool ]; } ''
          export HOME=$TMPDIR/home
          mkdir -p $HOME $out
          burl-perf-namespass ${tasks} ${notes} ${passes} | tee $out/log
        '';

        # How long a list a recipe's preview and run each stand, and what
        # they cost (plan 430). perf/listdepth.cr says how; `tries` holds
        # its arguments, one try a line. Built from backend/, as
        # burl-perf-synth.
        listdepthTool = pkgs.stdenv.mkDerivation {
          pname = "burl-perf-listdepth";
          version = burlVersion;
          src = lib.fileset.toSource {
            root = ../.;
            fileset = lib.fileset.unions [
              ../backend/src ../backend/shard.yml ../backend/shard.lock ../backend/db/schema.sql
              ./listdepth.cr
              ./listparts.cr
            ];
          };
          nativeBuildInputs = [ pkgs.crystal ];
          buildInputs = [ pkgs.sqlite pkgs.cmark-gfm ];
          buildPhase = ''
            cd backend
            ${vendorShards}
            export BURL_VERSION=${burlVersion}
            crystal build ../perf/listdepth.cr -o burl-perf-listdepth --release
            crystal build ../perf/listdepth.cr -o burl-perf-listparts --release -Dparts
          '';
          installPhase = ''
            mkdir -p $out/bin
            cp burl-perf-listdepth burl-perf-listparts $out/bin/
          '';
        };
        # Where one item's time goes (note 2897 unit 1): the same tries, each
        # with its parts. The runs without parts show what the timing adds.
        listpartsMeasure = pkgs.runCommand "listparts-measure-1" { nativeBuildInputs = [ listdepthTool ]; } ''
          export HOME=$TMPDIR/home
          mkdir -p $HOME $out
          for try in "move undo 1000" "own undo 1000" "pages undo 500"; do
            timeout 100 burl-perf-listdepth once $try 2>&1 | tee -a $out/log || echo "did not end: $try" | tee -a $out/log
            timeout 100 burl-perf-listparts once $try 2>&1 | tee -a $out/log || echo "did not end: $try" | tee -a $out/log
          done
          for try in "move undo 2000" "own undo 2000" "pages undo 1000"; do
            timeout 300 burl-perf-listparts once $try 2>&1 | tee -a $out/log || echo "did not end: $try" | tee -a $out/log
          done
        '';
        listdepthMeasure = listdepthMeasureWith { };
        listdepthMeasureWith =
          { stamp ? "1", tries ? [ "once move preview 1000" "once move preview 10000" "once rows preview 10000" "once own preview 10000" "once middle preview 10000" "once move run 1000" "once move run 2000" "once own run 1000" "once own run 2000" "once move undo 1000" "limit move run 10000" ] }:
          pkgs.runCommand "listdepth-measure-${stamp}" { nativeBuildInputs = [ listdepthTool ]; } ''
            export HOME=$TMPDIR/home
            mkdir -p $HOME $out
            ulimit -s
            ${lib.concatMapStringsSep "\n" (try: "timeout 200 burl-perf-listdepth ${try} 2>&1 | tee -a $out/log || true") tries}
          '';

        # What Find costs over many notes (epic RECIPES 2, note 2883).
        # perf/findpass.cr says how. Built from backend/, as burl-perf-synth.
        findpassTool = pkgs.stdenv.mkDerivation {
          pname = "burl-perf-findpass";
          version = burlVersion;
          src = lib.fileset.toSource {
            root = ../.;
            fileset = lib.fileset.unions [
              ../backend/src ../backend/shard.yml ../backend/shard.lock ../backend/db/schema.sql
              ./findpass.cr
            ];
          };
          nativeBuildInputs = [ pkgs.crystal ];
          buildInputs = [ pkgs.sqlite pkgs.cmark-gfm ];
          buildPhase = ''
            cd backend
            ${vendorShards}
            export BURL_VERSION=${burlVersion}
            crystal build ../perf/findpass.cr -o burl-perf-findpass --release
          '';
          installPhase = ''
            mkdir -p $out/bin
            cp burl-perf-findpass $out/bin/
          '';
        };
        findpassMeasure = findpassMeasureWith { };
        findpassMeasureWith = { stamp ? "1", pages ? "1000", notes ? "5000", passes ? "20" }: pkgs.runCommand "findpass-measure-${stamp}"
          { nativeBuildInputs = [ findpassTool ]; } ''
          export HOME=$TMPDIR/home
          mkdir -p $HOME $out
          burl-perf-findpass ${pages} ${notes} ${passes} | tee $out/log
        '';
      };
    };
}
