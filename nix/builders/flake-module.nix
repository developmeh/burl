# Builders as config (plan 1352): one Go module with two programs.
#
#   burl-route  the laptop side. It reads builders.toml and decides where
#               a build wrapper run goes. In slice S1 it is read-only:
#               `burl-route plan <BURL_BUILD_KIND> <cmd...>` says what
#               ~/.claude/burl-buildslot.sh would do and why, and does none
#               of it. `burl-route machines` prints /etc/nix/machines.
#   burl-boxd   the box side: the gate, idle sleep and stats. A stub until
#               slice S2.
#
# Its own module, not part of nix/buildbox/ (Paul, 2026-11-16: "this tool
# should be its own flake-module"). The bash tools stay in charge until
# the cutover slice; nothing here is installed anywhere.
#
# Checks:
#   burl-route          the build, whose check phase runs `go test`
#                       (config parsing and validation, the machines text
#                       against today's file, every routing rule).
#   burl-route-parity   parity.sh: every routing and refusal case run
#                       against the bash wrapper and against burl-route,
#                       which must agree. The wrapper is the snapshot in
#                       testdata/, since a build cannot read ~/.claude;
#                       run parity.sh by hand against the live one too.
#   burl-route-mutants  mutants.sh: one mutant per rule in mutants.txt,
#                       each of which must turn go test or the parity
#                       harness red, after an unmutated control is green.
{ ... }:
{
  perSystem = { pkgs, lib, ... }:
    let
      src = lib.fileset.toSource {
        root = ./.;
        fileset = lib.fileset.unions [
          ./go.mod
          ./go.sum
          ./cmd
          ./internal
          ./testdata
          ./builders.example.toml
          ./parity.sh
          ./mutants.sh
          ./mutants.txt
        ];
      };
      burlRoute = pkgs.buildGoModule {
        pname = "burl-route";
        version = "0.1.0";
        inherit src;
        # github.com/BurntSushi/toml v1.5.0, the only dependency.
        vendorHash = "sha256-CVycV7wxo7nOHm7qjZKfJrIkNcIApUNzN1mSIIwQN0g=";
        env.CGO_ENABLED = "0";
        meta.mainProgram = "burl-route";
      };
      # What parity.sh and the wrapper need. The harness builds its stub
      # PATH from the directories these land in.
      harnessInputs = [ pkgs.bash pkgs.coreutils pkgs.util-linux pkgs.gnused pkgs.gnugrep pkgs.gawk ];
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
            cd ${src}
            bash parity.sh testdata/burl-buildslot.sh ${burlRoute}/bin/burl-route builders.example.toml | tee $TMPDIR/parity.log
            rc=''${PIPESTATUS[0]}
            [ "$rc" = 0 ] || exit "$rc"
            # The harness ran its cases: an empty run must not pass.
            [ "$(grep -c '^ok: ' $TMPDIR/parity.log)" -ge 40 ] || { echo "too few cases ran"; exit 1; }
            cp $TMPDIR/parity.log $out
          '';

        # About 17 parity runs of ~50 s each, one after another: the
        # harness's cases time real waits, so they are not run side by side.
        burl-route-mutants = pkgs.runCommand "burl-route-mutants"
          { nativeBuildInputs = harnessInputs ++ [ pkgs.go pkgs.perl pkgs.diffutils ]; }
          ''
            cp -r ${src} $TMPDIR/src; chmod -R u+w $TMPDIR/src
            cp -r ${burlRoute.goModules} $TMPDIR/src/vendor
            export GOFLAGS=-mod=vendor GOCACHE=$TMPDIR/gocache HOME=$TMPDIR CGO_ENABLED=0
            bash $TMPDIR/src/mutants.sh $TMPDIR/src $TMPDIR/src/testdata/burl-buildslot.sh $TMPDIR/src/builders.example.toml | tee $TMPDIR/mutants.log
            rc=''${PIPESTATUS[0]}
            [ "$rc" = 0 ] || exit "$rc"
            # Every mutant listed ran and went red.
            [ "$(grep -c '^ok: [a-z]*: red' $TMPDIR/mutants.log)" = "$(grep -c '^[a-z]' $TMPDIR/src/mutants.txt)" ] || { echo "not every mutant ran"; exit 1; }
            cp $TMPDIR/mutants.log $out
          '';
      };
    };
}
