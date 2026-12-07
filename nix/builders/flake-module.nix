# Builders as config (plan 1352): one Go module with two programs.
#
#   burl-route  the laptop side. It reads builders.toml and decides where
#               a build wrapper run goes. In slice S1 it is read-only:
#               `burl-route plan <BURL_BUILD_KIND> <cmd...>` says what
#               ~/.claude/burl-buildslot.sh would do and why, and does none
#               of it. `burl-route machines` prints /etc/nix/machines.
#               Slice S3 adds `burl-route wake <builder>`, run by hand
#               only until the cutover, and plan's spill: probe. Slice
#               S4a adds `burl-route run <cmd...>`, which does what the
#               wrapper does, so the wrapper can become a two-line shim.
#   burl-boxd   the box side (slice S2): the gate a builder's ssh key is
#               forced through, its ask, and its stat, ported from
#               nix/deskbox/deskbox.sh and nix/buildbox/stat.sh. Slice S3
#               adds the desktop's idle and the AWS box's idle-poweroff,
#               from deskbox.sh and nix/buildbox/idle.sh.
#
# Its own module, not part of nix/buildbox/ (Paul, 2026-11-16: "this tool
# should be its own flake-module"). The bash tools stay in charge until
# the cutover slice; nothing here is installed anywhere.
#
# Checks:
#   burl-route          the build of both programs, whose check phase runs
#                       `go test`.
#   burl-route-parity   parity.sh: every routing and refusal case run
#                       against the bash wrapper, against burl-route plan
#                       and against burl-route run, which must agree (run
#                       on its calls, its stderr and what the command saw
#                       too), plus run's ROUTEPIN fail-fast cases. The wrapper is the snapshot in
#                       testdata/, since a build cannot read ~/.claude;
#                       run parity.sh by hand against the live one too.
#   burl-route-wake-parity
#                       wake-parity.sh: `burl-route wake` against the
#                       wrapper's own wake on the same stubbed world, the
#                       Wake-on-LAN packet byte for byte, the bounds, and
#                       plan's spill: probe.
#   burl-boxd-parity    boxd-parity.sh: deskbox-spec.sh and stat-spec.sh
#                       against the bash scripts and against burl-boxd,
#                       with the transcripts compared byte for byte, and
#                       stat's native readings against df and ps here.
#   burl-route-mutants  mutants.sh: one mutant per rule in mutants.txt,
#                       each of which must turn go test or its side's
#                       harness red (a red only on wake-parity's timing
#                       parts does not count), and an unmutated control,
#                       built three times among them, that must be green.
#                       A mutant stops at its first red that counts
#                       (MUTANT-SPEED); the controls run everything.
#                       Each mutant and control is its own derivation, so
#                       the box runs them side by side;
#                       this check requires them all and prints every
#                       verdict (MUTANTSPLIT).
{ ... }:
{
  perSystem = { pkgs, lib, ... }:
    let
      # Rooted at the repository so the bash scripts burl-boxd is compared
      # with sit at their own paths beside it; only those four are taken
      # from outside nix/builders.
      src = lib.fileset.toSource {
        root = ../..;
        fileset = lib.fileset.unions [
          ./go.mod
          ./go.sum
          ./cmd
          ./internal
          ./testdata
          ./builders.example.toml
          ./parity.sh
          ./wake-parity.sh
          ./boxd-parity.sh
          ./mutants.sh
          ./mutants.txt
          ../deskbox/deskbox.sh
          ../deskbox/deskbox-spec.sh
          ../buildbox/stat.sh
          ../buildbox/stat-spec.sh
          ../buildbox/idle.sh
          ../buildbox/idle-spec.sh
        ];
      };
      burlRoute = pkgs.buildGoModule {
        pname = "burl-route";
        version = "0.1.0";
        inherit src;
        modRoot = "nix/builders";
        # github.com/BurntSushi/toml v1.5.0, the only dependency.
        vendorHash = "sha256-CVycV7wxo7nOHm7qjZKfJrIkNcIApUNzN1mSIIwQN0g=";
        env.CGO_ENABLED = "0";
        meta.mainProgram = "burl-route";
      };
      # What parity.sh and the wrapper need. The harness builds its stub
      # PATH from the directories these land in.
      harnessInputs = [ pkgs.bash pkgs.coreutils pkgs.util-linux pkgs.gnused pkgs.gnugrep pkgs.gawk ];
      # boxd-parity.sh also needs a unix socket, which bash cannot make,
      # the real `ps`, which part D compares /proc with, the real `ss` (part
      # G), and curl, which idle.sh posts with (part F).
      boxdInputs = [ pkgs.python3 pkgs.procps pkgs.diffutils pkgs.iproute2 pkgs.curl ];
      makeSocket = pkgs.writeShellScript "make-socket" ''
        exec ${pkgs.python3}/bin/python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$1"
      '';
      # The rule names in mutants.txt, its first field; blank and comment
      # lines skipped as mutants.sh skips them. The aggregate checks this
      # list against the file again at build time, so a name this parse
      # drops cannot pass unnoticed.
      mutantRules = map (l: builtins.head (lib.splitString "\t" l))
        (builtins.filter (l: l != "" && !(lib.hasPrefix "#" l))
          (lib.splitString "\n" (builtins.readFile ./mutants.txt)));
      # One piece of mutants.sh: "control", or one mutant. It always
      # succeeds and writes its verdict, so one survivor neither hides nor
      # stops the rest; the aggregate decides. Each piece runs its
      # harnesses alone; pieces run side by side, one per job slot.
      mutantPiece = name: piece: pkgs.runCommand "burl-route-mutant-${name}"
        { nativeBuildInputs = harnessInputs ++ boxdInputs ++ [ pkgs.go pkgs.perl ]; }
        ''
          cp -r ${src} $TMPDIR/src; chmod -R u+w $TMPDIR/src
          cp -r ${burlRoute.goModules} $TMPDIR/src/nix/builders/vendor
          export GOFLAGS=-mod=vendor GOCACHE=$TMPDIR/gocache HOME=$TMPDIR CGO_ENABLED=0
          m=$TMPDIR/src/nix/builders
          bash $m/mutants.sh $TMPDIR/src $m/testdata/burl-buildslot.sh $m/builders.example.toml ${makeSocket} ${piece} >$out 2>&1 || true
          cat $out
        '';
      mutantPieces = map (r: { name = r; drv = mutantPiece r r; }) mutantRules;
      # The control three times, built among the mutants, so it is also
      # green under the load they ran at: the harnesses time real waits.
      mutantControls = map (i: mutantPiece "control-${i}" "control") [ "1" "2" "3" ];
    in
    # Linux only: lock holders are read off /proc/<pid>/fdinfo, and the
    # wrapper the harness compares against needs util-linux's flock.
    {
      packages = lib.optionalAttrs pkgs.stdenv.isLinux { burl-route = burlRoute; };

      checks = lib.optionalAttrs pkgs.stdenv.isLinux {
        burl-route = burlRoute;

        burl-route-parity = pkgs.runCommand "burl-route-parity"
          { nativeBuildInputs = harnessInputs; }
          ''
            cd ${src}/nix/builders
            bash parity.sh testdata/burl-buildslot.sh ${burlRoute}/bin/burl-route builders.example.toml | tee $TMPDIR/parity.log
            rc=''${PIPESTATUS[0]}
            [ "$rc" = 0 ] || exit "$rc"
            # The harness ran its cases: an empty run must not pass.
            [ "$(grep -c '^ok: ' $TMPDIR/parity.log)" -ge 47 ] || { echo "too few cases ran"; exit 1; }
            [ "$(grep -c '^ok: failfast: ' $TMPDIR/parity.log)" -ge 4 ] || { echo "the fail-fast cases did not all run"; exit 1; }
            [ "$(grep -c '^ok: budget: .*, and plan agrees$' $TMPDIR/parity.log)" -ge 5 ] || { echo "the budget cases did not all run, or plan did not agree"; exit 1; }
            cp $TMPDIR/parity.log $out
          '';

        burl-route-wake-parity = pkgs.runCommand "burl-route-wake-parity"
          { nativeBuildInputs = harnessInputs ++ [ pkgs.python3 ]; }
          ''
            cd ${src}/nix/builders
            bash wake-parity.sh testdata/burl-buildslot.sh ${burlRoute}/bin/burl-route builders.example.toml | tee $TMPDIR/wake.log
            rc=''${PIPESTATUS[0]}
            [ "$rc" = 0 ] || exit "$rc"
            # Every part ran.
            for p in W D A B S; do grep -q "^ok: $p:" $TMPDIR/wake.log || { echo "part $p did not run"; exit 1; }; done
            cp $TMPDIR/wake.log $out
          '';

        burl-boxd-parity = pkgs.runCommand "burl-boxd-parity"
          { nativeBuildInputs = harnessInputs ++ boxdInputs; }
          ''
            cd ${src}
            bash nix/builders/boxd-parity.sh ${burlRoute}/bin/burl-boxd ${makeSocket} | tee $TMPDIR/boxd.log
            rc=''${PIPESTATUS[0]}
            [ "$rc" = 0 ] || exit "$rc"
            # Every part ran: A, B, D, E and at least one disk for C.
            for p in A B C D E; do grep -q "^ok: $p:" $TMPDIR/boxd.log || { echo "part $p did not run"; exit 1; }; done
            cp $TMPDIR/boxd.log $out
          '';

        # Every piece of mutants.sh, each its own derivation (above), run
        # side by side. This prints every verdict, then fails on a control
        # that is not green, on any mutant not red, and on any name in
        # mutants.txt with no red verdict.
        burl-route-mutants = pkgs.runCommand "burl-route-mutants"
          { nativeBuildInputs = harnessInputs; }
          ''
            {
              ${lib.concatMapStrings (c: "cat ${c}\n") mutantControls}
              ${lib.concatMapStrings (p: "cat ${p.drv}\n") mutantPieces}
            } | tee $TMPDIR/mutants.log
            ${lib.concatMapStrings (c: ''
              grep -q '^ok: control:' ${c} || { echo "FAIL: a control (${c.name}) is not green, so no mutant's verdict counts"; exit 1; }
            '') mutantControls}
            failed=0
            ${lib.concatMapStrings (p: ''
              grep -q '^ok: ${p.name}: red' ${p.drv} || { echo "FAIL: ${p.name} is not red"; failed=1; }
            '') mutantPieces}
            [ "$failed" = 0 ] || exit 1
            # Every name in mutants.txt has a red verdict: the names here
            # against the file's, as sets.
            cut -f1 ${src}/nix/builders/mutants.txt | grep -v '^#' | grep . | sort >$TMPDIR/listed
            sed -n 's/^ok: \([^:]*\): red.*/\1/p' $TMPDIR/mutants.log | sort >$TMPDIR/red
            diff $TMPDIR/listed $TMPDIR/red || { echo "FAIL: mutants.txt and the red verdicts name different mutants"; exit 1; }
            echo "ok: control green, $(wc -l <$TMPDIR/red) mutant(s) red"
            cp $TMPDIR/mutants.log $out
          '';
      };
    };
}
