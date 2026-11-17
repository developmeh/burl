# Builders as config (plan 1352): one Go module with two programs.
#
#   burl-route  the laptop side. It reads builders.toml and decides where
#               a build wrapper run goes. In slice S1 it is read-only:
#               `burl-route plan <BURL_BUILD_KIND> <cmd...>` says what
#               ~/.claude/burl-buildslot.sh would do and why, and does none
#               of it. `burl-route machines` prints /etc/nix/machines.
#   burl-boxd   the box side (slice S2): the gate a builder's ssh key is
#               forced through, its ask, and its stat, ported from
#               nix/deskbox/deskbox.sh and nix/buildbox/stat.sh. Idle and
#               sleep are slice S3.
#
# Its own module, not part of nix/buildbox/ (Paul, 2026-11-16: "this tool
# should be its own flake-module"). The bash tools stay in charge until
# the cutover slice; nothing here is installed anywhere.
#
# Checks:
#   burl-route          the build of both programs, whose check phase runs
#                       `go test`.
#   burl-route-parity   parity.sh: every routing and refusal case run
#                       against the bash wrapper and against burl-route,
#                       which must agree. The wrapper is the snapshot in
#                       testdata/, since a build cannot read ~/.claude;
#                       run parity.sh by hand against the live one too.
#   burl-boxd-parity    boxd-parity.sh: deskbox-spec.sh and stat-spec.sh
#                       against the bash scripts and against burl-boxd,
#                       with the transcripts compared byte for byte, and
#                       stat's native readings against df and ps here.
#   burl-route-mutants  mutants.sh: one mutant per rule in mutants.txt,
#                       each of which must turn go test or its side's
#                       harness red, after an unmutated control is green.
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
          ./boxd-parity.sh
          ./mutants.sh
          ./mutants.txt
          ../deskbox/deskbox.sh
          ../deskbox/deskbox-spec.sh
          ../buildbox/stat.sh
          ../buildbox/stat-spec.sh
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
      # and the real `ps`, which part D compares /proc with.
      boxdInputs = [ pkgs.python3 pkgs.procps pkgs.diffutils ];
      makeSocket = pkgs.writeShellScript "make-socket" ''
        exec ${pkgs.python3}/bin/python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$1"
      '';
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
            [ "$(grep -c '^ok: ' $TMPDIR/parity.log)" -ge 40 ] || { echo "too few cases ran"; exit 1; }
            cp $TMPDIR/parity.log $out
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

        # About 17 burl-route mutants at ~50 s of parity each, then 17
        # burl-boxd mutants at a few seconds each, one after another: the
        # harnesses time real waits, so they are not run side by side.
        burl-route-mutants = pkgs.runCommand "burl-route-mutants"
          { nativeBuildInputs = harnessInputs ++ boxdInputs ++ [ pkgs.go pkgs.perl ]; }
          ''
            cp -r ${src} $TMPDIR/src; chmod -R u+w $TMPDIR/src
            cp -r ${burlRoute.goModules} $TMPDIR/src/nix/builders/vendor
            export GOFLAGS=-mod=vendor GOCACHE=$TMPDIR/gocache HOME=$TMPDIR CGO_ENABLED=0
            m=$TMPDIR/src/nix/builders
            bash $m/mutants.sh $TMPDIR/src $m/testdata/burl-buildslot.sh $m/builders.example.toml ${makeSocket} | tee $TMPDIR/mutants.log
            rc=''${PIPESTATUS[0]}
            [ "$rc" = 0 ] || exit "$rc"
            # Every mutant listed ran and went red.
            [ "$(grep -c '^ok: [^:]*: red' $TMPDIR/mutants.log)" = "$(grep -c '^[a-z]' $m/mutants.txt)" ] || { echo "not every mutant ran"; exit 1; }
            cp $TMPDIR/mutants.log $out
          '';
      };
    };
}
