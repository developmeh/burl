# The buildbox shell: the AWS tools that drive the remote nix builder
# (plan 281, BUILDBOX). Enter it with:
#
#     nix develop .#buildbox
#
# It is a shell of its own, not part of `devShells.default`, because only
# the person running the box needs these tools. Every lane enters the
# default shell, and adding awscli2 and opentofu there would put AWS
# tooling, and the habit of reaching for it, in every session that never
# touches the box.
#
# OpenTofu rather than Terraform: nixpkgs marks terraform unfree, so it
# would need `allowUnfree` here. The two read the same configuration.
#
# Credentials live in ~/.aws, which the AWS CLI and OpenTofu both read.
# Nothing in this repository holds a key, a profile or a session token,
# and nothing here should.
{ inputs, ... }:
{
  perSystem = { config, pkgs, lib, self', ... }:
    let
      # The kwike the box runs (plan 1272), from the same pinned source and
      # the same expression; the box builds it with its own nixpkgs.
      kwike = pkgs.callPackage ./kwike.nix {
        src = inputs.kwik-e-mart;
        rev = inputs.kwik-e-mart.rev;
      };
      # The fleet pane's reader of the box's kwike stream (plan 1272,
      # slice 2; box-stream.sh). The pane runs it from a GC-rooted
      # out-link of this package, never from a checkout.
      boxStream = pkgs.writeShellApplication {
        name = "box-stream";
        runtimeInputs = [ pkgs.curl pkgs.gawk pkgs.jq pkgs.util-linux pkgs.coreutils pkgs.openssl pkgs.gnugrep pkgs.gnused ];
        text = builtins.readFile ./box-stream.sh;
      };
      # The box's own packages (nixpkgs-buildbox, the release it boots),
      # for checks.burl-buildbox-userdata, which runs the kwike units with
      # their own PATHs: these are the store paths those PATHs name.
      boxPkgs = import inputs.nixpkgs-buildbox { system = "x86_64-linux"; };
      boxKwike = boxPkgs.callPackage ./kwike.nix {
        src = inputs.kwik-e-mart;
        rev = inputs.kwik-e-mart.rev;
      };
      # stat-spec.sh needs a real unix socket, which bash cannot make.
      makeSocket = pkgs.writeShellScript "make-socket" ''
        exec ${pkgs.python3}/bin/python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$1"
      '';
    in
    {
      devShells.buildbox = pkgs.mkShell {
        # flock: box.sh serialises `tofu init` with it, and util-linux's is
        # not on every machine (macOS has none). openssl: box.sh reads and
        # fingerprints the box's kwike certificate. kwike itself is not
        # here: box.sh builds it from checks.burl-buildbox-kwike when it
        # needs it (box.sh, need_kwike), so entering this shell never
        # fetches kwik-e-mart. The boxcheck wake enters it unattended.
        packages = [ pkgs.awscli2 pkgs.opentofu pkgs.flock pkgs.openssl ];
      };

      # The buildbox.stat the box posts every 30 s (stat.sh), run here with
      # every probe faked (stat-spec.sh), including the arm with no kwike
      # daemon socket, which must fail rather than print. Needs no AWS and
      # no box.
      packages.burl-box-stream = boxStream;

      checks = {
        burl-buildbox-stat = pkgs.runCommand "burl-buildbox-stat" { } ''
          bash ${./stat-spec.sh} ${./stat.sh} ${makeSocket} --mutants
          touch $out
        '';

        # kwike built from the pinned source, as the box builds it at boot.
        burl-buildbox-kwike = kwike;

        # The idle auto-down's decision (idle.sh), run here with a fake
        # clock and every probe and the power-off stubbed (idle-spec.sh):
        # a build at 29:59 keeps the box, and so does one caught by the
        # final check. Needs no AWS and no box. python3 and curl: the
        # buildbox.stopping arms post with idle.sh's own curl to a
        # unix-socket listener.
        burl-buildbox-idle = pkgs.runCommand "burl-buildbox-idle"
          { nativeBuildInputs = [ pkgs.python3 pkgs.curl ]; } ''
          bash ${./idle-spec.sh} ${./idle.sh}
          touch $out
        '';

        # box.sh's name_orphans (plan 281, ORPHANBOX): a burl-buildbox AWS
        # holds that the state does not name is printed to stderr as
        # "box: ORPHAN ...", with the command to terminate it, by up, down
        # and status, and nothing refuses. box.sh is sourced for its
        # functions, with aws and instance_id stubbed (box-orphan-spec.sh):
        # needs no AWS and no box. Then a mutant per rule, each red.
        burl-buildbox-orphans = pkgs.runCommand "burl-buildbox-orphans" { } ''
          bash ${./box-orphan-spec.sh} ${./box.sh} --mutants | tee log
          [ "''${PIPESTATUS[0]}" = 0 ] || exit 1
          grep -q '^box-orphan-spec: every case holds' log || { echo "the cases did not run"; exit 1; }
          [ "$(grep -c '^ok: mutant [a-z]*: red' log)" = "$(grep -c '^mutate [a-z]* ' ${./box-orphan-spec.sh})" ] || { echo "not every mutant went red"; exit 1; }
          cp log $out
        '';

        # box.sh's use_types, for `just box up [type...]` (plan 281
        # BUILDBOX leftovers N1, N3, N4): a hyphen after the dot is a type,
        # a family outside the Standard vCPU quota is refused, and types of
        # different vCPU counts are refused in one message naming each
        # count. The running box's types, which `down` reads, are judged by
        # none of these. aws is stubbed (box-types-spec.sh): needs no AWS
        # and no box. Then a mutant per rule, each red.
        burl-buildbox-types = pkgs.runCommand "burl-buildbox-types" { } ''
          bash ${./box-types-spec.sh} ${./box.sh} --mutants | tee log
          [ "''${PIPESTATUS[0]}" = 0 ] || exit 1
          grep -q '^box-types-spec: every case holds' log || { echo "the cases did not run"; exit 1; }
          [ "$(grep -c '^ok: mutant [a-z]*: red' log)" = "$(grep -c '^mutate [a-z]* ' ${./box-types-spec.sh})" ] || { echo "not every mutant went red"; exit 1; }
          cp log $out
        '';

        # An idle box is destroyed with its disk, not stopped (plan 281,
        # SLICE BOXTERM; Paul, 2026-11-21): main.tf's launch template
        # terminates on a shutdown from inside, `up` replaces a gone box,
        # `status` says the box ended itself, and name_orphans never lists
        # a terminated one. box.sh and main.tf are read, and status is run
        # against stubs (box-terminate-spec.sh): needs no AWS and no box.
        # Then a mutant per rule, each red.
        burl-buildbox-terminate = pkgs.runCommand "burl-buildbox-terminate" { } ''
          bash ${./box-terminate-spec.sh} ${./box.sh} ${./main.tf} --mutants | tee log
          [ "''${PIPESTATUS[0]}" = 0 ] || exit 1
          grep -q '^box-terminate-spec: every case holds' log || { echo "the cases did not run"; exit 1; }
          [ "$(grep -c '^ok: mutant [a-z]*: red' log)" = "$(grep -c '^mutate [a-z]* ' ${./box-terminate-spec.sh})" ] || { echo "not every mutant went red"; exit 1; }
          cp log $out
        '';

        # The fleet pane's build-box line (nix/fleetwatch/claude-buildbox-
        # watch.sh, poll_box and stream_ctl; plan 1352 S4d-1): with a stopped
        # orphan listed before the running box, the running one is shown and
        # its box-stream started; one box reads as before. aws and box-stream
        # are stubs, so nothing reaches AWS (buildbox-watch-spec.sh). Then
        # the old `head -1` as a mutant, red at that case. The script is
        # Linux-only and outside the portable skill, as it runs only beside
        # this box's pane.
        burl-fleetwatch = pkgs.runCommand "burl-fleetwatch"
          { nativeBuildInputs = [ pkgs.gawk pkgs.diffutils ]; } ''
          export HOME=$TMPDIR
          # The directory, not two files: the spec reads its world and the
          # goldens beside it (plan 1352 S4d-2).
          bash ${../fleetwatch}/buildbox-watch-spec.sh ${../fleetwatch}/claude-buildbox-watch.sh --mutants | tee log
          [ "''${PIPESTATUS[0]}" = 0 ] || exit 1
          grep -q '^buildbox-watch-spec: every case holds' log || { echo "the cases did not run"; exit 1; }
          grep -q '^ok: mutant headone: red' log || { echo "the mutant did not go red"; exit 1; }
          grep -q '^ok: mutant notoml: red' log || { echo "the builders.toml mutant did not go red"; exit 1; }
          grep -q '^ok: mutant onlyfirst: red' log || { echo "the F2 mutant did not go red"; exit 1; }
          grep -q '^ok: mutant dquote: red' log || { echo "the F1 mutant did not go red"; exit 1; }
          grep -q '^ok: mutant otherskip: red' log || { echo "the other-box skip mutant did not go red"; exit 1; }
          grep -q '^ok: mutant otherhidden: red' log || { echo "the other-box drawing mutant did not go red"; exit 1; }
          cp log $out
        '';

        # The desktop builder's gate, ask, idle and stat modes (plan 281,
        # DESKBOX; nix/deskbox/deskbox.sh), run here with loginctl,
        # systemd-inhibit, nix-daemon and the suspend all stubbed
        # (deskbox-spec.sh). It needs no desktop and touches nothing on the
        # machine running it.
        burl-deskbox = pkgs.runCommand "burl-deskbox" { } ''
          bash ${../deskbox/deskbox-spec.sh} ${../deskbox/deskbox.sh}
          touch $out
        '';

        # install.sh's boxd and unboxd modes (plan 1352, S4b), which put
        # burl-boxd in deskbox.sh's place on the desktop and take it back
        # out: run against a HOME of the spec's own, with systemctl and nix
        # stubbed (install-spec.sh). After unboxd every file is byte for
        # byte as before boxd, and each rule's mutant goes red.
        burl-deskbox-install = pkgs.runCommand "burl-deskbox-install" { } ''
          mkdir -p repo/nix/deskbox repo/nix/buildbox
          cp ${../deskbox/install.sh} repo/nix/deskbox/install.sh
          cp ${../deskbox/deskbox.sh} repo/nix/deskbox/deskbox.sh
          cp ${./stat.sh} repo/nix/buildbox/stat.sh
          cp -r ${../deskbox/units} repo/nix/deskbox/units
          chmod -R u+w repo
          bash ${../deskbox/install-spec.sh} repo/nix/deskbox/install.sh --mutants | tee log
          [ "''${PIPESTATUS[0]}" = 0 ] || exit 1
          grep -q '^install-spec: every case holds' log || { echo "the cases did not run"; exit 1; }
          # The control passed, and every mutant the spec lists went red.
          grep -q '^ok: mutant control: ' log || { echo "the mutant control did not pass"; exit 1; }
          [ "$(grep -c '^ok: mutant [a-z]*: red' log)" = "$(grep '^mutate [a-z]* ' ${../deskbox/install-spec.sh} | grep -vc '^mutate control ')" ] || { echo "not every mutant went red"; exit 1; }
          cp log $out
        '';

        # The counts table `just check` ends with (plan 281, DESKLOG;
        # nix/deskbox/check-counts.sh), fed canned logs: a check whose log
        # is empty, missing or without a count line is named and the total
        # marked INCOMPLETE (check-counts-spec.sh); recount.sh, which the table names
        # to recover them, rebuilds what the box holds and builds what it does
        # not (recount-spec.sh, against a stub nix). No nix runs in it.
        burl-check-counts = pkgs.runCommand "burl-check-counts" { } ''
          bash ${../deskbox/check-counts-spec.sh} ${../deskbox/check-counts.sh}
          bash ${../deskbox/recount-spec.sh} ${../deskbox/recount.sh}
          touch $out
        '';

        # `just check` names the tree it verified and where each row came
        # from, and `just check-commit [ref]` verifies a commit, never the
        # working tree, and leaves no worktree on any exit, a Ctrl-C and a
        # SIGTERM included (plan 281 slices 1 and 2; check-commit-spec.sh).
        # The real recipes, in a throwaway repo, against a stub nix: no nix
        # runs in it.
        burl-check-commit = pkgs.runCommand "burl-check-commit"
          { nativeBuildInputs = [ pkgs.just pkgs.git ]; } ''
          bash ${../deskbox/check-commit-spec.sh} ${../../justfile} ${../deskbox/check-counts.sh} > log 2>&1 \
            || { cat log; exit 1; }
          cat log
          grep -q '^check-commit-spec: every case holds$' log || { echo "the cases did not run"; exit 1; }
          cp log $out
        '';

        # `just check` builds the perf checks first, with the builder to
        # themselves (`burl-route quiet`), prints the gate's verdict with
        # the window's start load, and a FAIL there stays red whatever the
        # unquiet build after it does (plan 281, PERF-QUIET-B';
        # perf-quiet-spec.sh).
        burl-perf-quiet = pkgs.runCommand "burl-perf-quiet"
          { nativeBuildInputs = [ pkgs.just pkgs.git ]; } ''
          bash ${../deskbox/perf-quiet-spec.sh} ${../../justfile} ${../deskbox/check-counts.sh} ${../../perf/unjudged.sh} > log 2>&1 \
            || { cat log; exit 1; }
          cat log
          grep -q '^perf-quiet-spec: every case holds$' log || { echo "the cases did not run"; exit 1; }
          cp log $out
        '';

        # `just tmp-sweep` lists a day-old temp dir nobody holds and a
        # Crystal cache whose worktree is gone, deletes nothing, and
        # `just worktree-remove` takes the worktree's cache with it (plan
        # 281, TMPLEAK and CACHEGC; tmp-sweep-spec.sh).
        burl-tmp-sweep = pkgs.runCommand "burl-tmp-sweep"
          { nativeBuildInputs = [ pkgs.just pkgs.git ]; } ''
          bash ${../tmp-sweep-spec.sh} ${../tmp-sweep.sh} ${../../justfile} > log 2>&1 \
            || { cat log; exit 1; }
          cat log
          grep -q '^tmp-sweep-spec: every case holds$' log || { echo "the cases did not run"; exit 1; }
          grep -q '^ok: worktree-remove: a worktree with changes' log || { echo "the worktree-remove cases did not run"; exit 1; }
          cp log $out
        '';

        # A sharded spec check passes only a whole, green suite: a failing
        # example, a shard that dropped examples or died before its summary
        # each fail it, every failing example is named in its last block,
        # and the shards run at once, each with its own HOME and TMPDIR
        # (plan 281, SPECSHARD; spec-shards-spec.sh).
        burl-spec-shards = pkgs.runCommand "burl-spec-shards" { } ''
          bash ${../spec-shards-spec.sh} ${../spec-shards.sh} > log 2>&1 \
            || { cat log; exit 1; }
          cat log
          grep -q '^spec-shards-spec: every case holds$' log || { echo "the cases did not run"; exit 1; }
          cp log $out
        '';

        # Every dev shell with Crystal in it runs nix/crystal-cache-hook.sh,
        # which gives a hand-typed `crystal spec` the cache `just` uses
        # (plan 281, 121), and the hook exports what the justfile does
        # (crystal-cache-hook-spec.sh). The shell list is read off
        # devShells, so a new shell without the hook fails here. db (the
        # SQLite build) and buildbox (terraform) have no Crystal.
        burl-devshell-crystal-cache =
          let
            hook = builtins.readFile ../crystal-cache-hook.sh;
            exempt = [ "db" "buildbox" ];
            shells = lib.filter (s: !(lib.elem s exempt)) (lib.attrNames config.devShells);
            missing = lib.filter (s: !(lib.hasInfix hook (config.devShells.${s}.shellHook or ""))) shells;
          in
          pkgs.runCommand "burl-devshell-crystal-cache"
            { nativeBuildInputs = [ pkgs.just pkgs.git ]; } ''
            ${lib.optionalString (missing != [ ]) ''
              echo "these dev shells do not run nix/crystal-cache-hook.sh: ${toString missing}"
              exit 1
            ''}
            echo "dev shells running the hook: ${toString shells}" > log
            bash ${../crystal-cache-hook-spec.sh} ${../crystal-cache-hook.sh} ${../../justfile} >> log 2>&1 \
              || { cat log; exit 1; }
            cat log
            grep -q '^crystal-cache-hook-spec: every case holds$' log || { echo "the cases did not run"; exit 1; }
            cp log $out
          '';
      } // lib.optionalAttrs (pkgs.stdenv.hostPlatform.system == "x86_64-linux") {
        # The box's user data, rendered by nix/buildbox/userdata (the module
        # the launch template uses) with tofu, offline: under its size
        # limit, refused past it, and given back byte for byte by the
        # image's own try_decompress, taken from the box's nixpkgs (the
        # nixpkgs-buildbox input) at build time, so one that drops it fails
        # this check. Then the rendered configuration is evaluated as the
        # box's NixOS, for kwike-build's own PATH, and the box's nix runs
        # the kwike fetch with exactly that PATH: git has to be on it
        # (userdata-spec.sh). x86_64-linux only, as the box is: the PATH
        # names the box's x86_64 store paths, and the box's nix and git
        # are put here for it to find.
        burl-buildbox-userdata = pkgs.runCommand "burl-buildbox-userdata"
          {
            nativeBuildInputs = [ pkgs.opentofu pkgs.openssl pkgs.file pkgs.gzip pkgs.nix pkgs.jq pkgs.curl ];
            repo = lib.fileset.toSource {
              root = ../..;
              fileset = lib.fileset.unions [ ./. ../../flake.lock ];
            };
            # Every package the kwike and swap units' PATHs name, so each PATH
            # resolves here as on the box. Not on PATH themselves: the spec
            # runs the units under env -i with only the unit's PATH.
            boxTools = with boxPkgs; [ nix git bash coreutils gawk procps findutils gnugrep gnused curl systemd util-linux ];
          } ''
          export HOME=$TMPDIR
          bash ${./userdata-spec.sh} "$repo" \
            ${inputs.nixpkgs-buildbox}/nixos/modules/virtualisation/ec2-metadata-fetcher.sh \
            ${inputs.nixpkgs-buildbox.rev} \
            ${inputs.nixpkgs-buildbox} \
            ${boxKwike} \
            ${boxPkgs.runtimeShell} \
            ${self'.packages.burl-route}
          touch $out
        '';

        # nix/buildbox/boxd-path, the burl-boxd store path the box's user
        # data names and the box fetches from the binary cache (plan 1352,
        # S4c), must be the flake's own burl-route: a change under
        # nix/builders moves the path, and a box would otherwise fetch the
        # old binary or none. `just boxd-path` writes it.
        burl-buildbox-boxd-path = pkgs.runCommand "burl-buildbox-boxd-path" { } ''
          want=${self'.packages.burl-route}
          have=$(tr -d '\n' < ${./boxd-path})
          if [ "$have" != "$want" ]; then
            echo "nix/buildbox/boxd-path is $have, but the flake's burl-route is $want: run \`just boxd-path\` and commit the file" >&2
            exit 1
          fi
          echo "boxd-path is the flake's burl-route: $want" > $out
        '';
      } // lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
        # A spec process that grows without end, or never ends, is stopped
        # and named, and the shards beside it finish (nix/spec-cap-watch.sh;
        # 2026-12-23, when two shards at 35 and 46 GB had the desk's kernel
        # pick what to kill). Linux only, as the shared spec binary is.
        burl-spec-cap =
          let
            specBinary = import ../spec-binary.nix { inherit pkgs lib; };
            cap = import ../spec-cap.nix;
            fixture = pkgs.writeTextDir "capfix/spec/cap_spec.cr" ''
              require "spec"

              # Run again under the compiler's name, this holds more than the cap.
              if ENV["CAPFIX_HOG"]?
                held = Bytes.new(400 * 1024 * 1024, 1_u8)
                sleep 3.seconds
                exit held[0] == 1 ? 0 : 1
              end

              describe "cap" do
                it "passes first, with a compiler that holds more than the cap" do
                  dir = File.tempname("capfix")
                  Dir.mkdir(dir)
                  compiler = File.join(dir, "crystal")
                  File.copy(Process.executable_path.not_nil!, compiler)
                  File.chmod(compiler, 0o755)
                  Process.run(compiler, env: {"CAPFIX_HOG" => "1", "SPEC_CAP_WATCH" => nil}).success?.should be_true
                end

                it "grows without end" do
                  held = [] of Bytes
                  loop do
                    held << Bytes.new(8 * 1024 * 1024, 1_u8)
                    sleep 50.milliseconds
                  end
                end

                it "never ends" do
                  loop { }
                end

                it "passes last" do
                  2.should eq 2
                end
              end
            '';
            bin = specBinary.mkSpecBinary { dir = "capfix"; src = fixture; };
          in
          pkgs.runCommand "burl-spec-cap" (cap.env { mb = 300; quiet = 10; }) ''
            export HOME=$TMPDIR
            mkdir t && export TMPDIR=$PWD/t
            bash ${../spec-cap-spec.sh} ${../spec-shards.sh} ${bin}/bin/spec-binary > log 2>&1 \
              || { cat log; exit 1; }
            cat log
            grep -q '^spec-cap-spec: every case holds$' log || { echo "the cases did not run"; exit 1; }
            cp log $out
          '';
        # box.sh's kwike trust against a real kwike daemon on loopback, in
        # a network namespace of its own, with aws stubbed
        # (box-kwike-spec.sh): trusted only when the console agrees, the
        # trusted laptop reads and strangers are refused, untrust on down,
        # a new box's certificate replaces the old. Needs no AWS and no
        # box. Linux only: it needs user, network and UTS namespaces.
        burl-buildbox-kwike-trust = pkgs.runCommand "burl-buildbox-kwike-trust"
          {
            nativeBuildInputs = [
              kwike
              pkgs.openssl
              pkgs.curl
              pkgs.util-linux
              pkgs.iproute2
              pkgs.hostname
              pkgs.flock
            ];
          } ''
          bash ${./box-kwike-spec.sh} ${./box.sh} ${./stat.sh} ${./variables.tf} ${./kwike.yaml}
          touch $out
        '';

        # The packaged box-stream against a real kwike daemon on loopback
        # (box-stream-spec.sh): the cursor only on a frame's blank line,
        # the pane's lines from `show`, a missed stat arriving once after
        # a restart, TERM by pid ending its children, waiting with no
        # address, and the real 60 s dead-link rule. Linux only, as above.
        burl-buildbox-stream = pkgs.runCommand "burl-buildbox-stream"
          {
            nativeBuildInputs = [
              boxStream
              kwike
              pkgs.curl
              pkgs.util-linux
              pkgs.iproute2
              pkgs.hostname
              pkgs.procps
              pkgs.tzdata
            ];
          } ''
          export TZDIR=${pkgs.tzdata}/share/zoneinfo
          bash ${./box-stream-spec.sh}
          touch $out
        '';
      };
    };
}
