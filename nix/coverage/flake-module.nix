# checks.burl-coverage: line coverage over the four display-free spec
# suites, with a floor under each one so the number is a gate rather
# than decoration (#305).
#
# kcov 43 out of nixpkgs, reading DWARF the Crystal compiler already
# emits -- `crystal build` keeps debug info unless asked not to, and no
# spec derivation here passes `--no-debug`, so there was nothing to
# change on the build side to make this possible.
#
# ## ui/ is out of scope, on purpose
#
# Not an oversight and not "later". Two reasons, and the second is the
# one that would make the number actively misleading:
#
#   * `ui/`'s specs need the Xvfb-and-GL setup, which is where #233's
#     flakiness lives -- a probe that gave three different answers in
#     three sessions, ~3-6% failure idle and ~58% with the cores busy.
#     A coverage job there inherits that coin toss and pays for it in
#     wall clock.
#   * `ui/` is tested by two mechanisms -- 738 examples *and* 241
#     render scenarios -- and kcov sees only the first. A percentage
#     computed over the examples alone would report the
#     best-photographed code in the tree as the worst-covered, and the
#     obvious way to "improve" that reading is to write worse tests.
#
# The four suites here account for 1559 of the tree's 2297 examples;
# ui/'s 738 are the remainder, which is one way to check that this
# runs the same population the per-suite spec checks do.
#
# ## What a percentage here does not say
#
# Coverage says which lines ran. It does not say anything asserted
# about them, and it is the weakest of the four population gates in
# this tree rather than the headline: `ui/spec/render/census.sh`
# (every scenario has real expectations), `todotxt/doc-examples-
# check.sh` (every documented example is executed) and
# `todotxt/conformance-check.sh` (every cited example exists) all make
# a stronger claim than this file does. This replaces none of them.
#
# ## The Crystal-specific catch, measured rather than assumed
#
# Crystal only generates code for methods something actually calls, so
# a method no spec reaches emits no instructions, gets no DWARF line
# entries, and is invisible to kcov -- it leaves the *denominator*, it
# does not sit in it as uncovered. Measured on todotxt by deleting 37
# of its 95 examples, a 39% cut of the suite:
#
#     full suite    100.00%   207 / 207 lines
#     37 removed     97.88%   185 / 189 lines
#
# The denominator fell with the numerator, so gutting two fifths of a
# suite moved the percentage 2.12 points. That is #205/#290/#194's
# shape -- a healthy-looking number over a population that quietly
# narrowed -- arriving here by construction rather than by mistake,
# and it is why every suite below carries **two** floors. The
# covered-line count is the sensitive one: deleting a test always
# takes lines out of it, and there is no denominator to shrink in
# sympathy. The percentage is what catches new code landing untested.
#
# Line attribution is approximate for the same reason, and a smaller
# probe shows it directly: an `if/else` where only the true branch ran
# reported the `else` body as hit and the `if` body as absent, LLVM
# having attributed the merged value to the last line it saw. Read a
# per-file number as a signal, never as an audit of which lines ran.
#
# ## Why `-no-pie`, which is the load-bearing flag here
#
# **Without it this check is a coin toss under load, in exactly #233's
# shape and with the opposite tell** -- #233's probe reported failure
# when it succeeded; this one exits 0 while reporting nothing. Crystal
# links a PIE by default, and kcov learns a PIE's load bias from the
# dynamic linker's rendezvous. Lose that handshake and every
# breakpoint lands at the wrong address, so the run collects zero
# hits, kcov exits 0, and the suite's own 627 passing examples scroll
# past underneath.
#
# Measured on raylib-widgets' suite, `covered_lines` over 40 runs each,
# machine otherwise idle vs. 20 spinners on 14 cores:
#
#     PIE, idle           40 x 1514                (0% loss)
#     PIE, loaded         30 x 1514,  10 x 0      (25% loss)
#     PIE, --skip-solibs  40 x 0                 (100% loss)
#     no-pie, loaded      40 x 1514                (0% loss)
#
# Two things make that a diagnosis rather than a symptom: the
# distribution is strictly bimodal -- never once an intermediate
# value, so a lost run loses *everything* -- and `--skip-solibs`
# reproduces it 40 times out of 40, which is what names the solib
# rendezvous as the mechanism rather than leaving it a guess. The
# numbers are identical with the flag and without, per file and in
# total, so it costs nothing: it changes how kcov finds the code, not
# what the code does.
#
# Load is not hypothetical here. Several worktrees run
# `nix flake check` at once in this repo by design, which is the same
# condition that made #233's probe a coin toss exactly when the
# machine was busiest.
#
# The zero-hit guard below stays anyway, because a check that cannot
# tell "kcov collected nothing" from "somebody deleted a test" sends
# the next person hunting for a spec that was never removed.
#
# ## What it costs
#
# Three to seven minutes, essentially all of it `backend`: its 769
# examples took 2:33 on an idle machine and 6:41 with three other
# worktrees building, against tens of milliseconds for todotxt and
# raylib-widgets and half a second for pglite-embed. kcov's own
# overhead is small -- raylib-widgets runs 20ms bare and 400ms traced,
# nearly all of that process startup -- so the spread is the
# backend's own I/O competing for the machine, not the tracer.
#
# ## Re-baselining
#
# The floors came from the first measurement minus a margin, never
# from an aspiration -- a floor that fails on the day it lands teaches
# everyone to ignore it. Raise them when a suite genuinely improves.
# Lowering one is a normal thing to do when code is *deleted* (the
# covered-line count falls and nothing is wrong), and is a sentence in
# the commit message either way.
#
# ## Shape
#
# One derivation over four shards rather than four derivations, so the
# floors are one table in one file, and so a suite that is listed but
# never measured -- or measured but never listed -- fails instead of
# vanishing. `nix/` rather than beside a shard for the reason
# `nix/format/` gives: it reads more than one directory.
{ ... }:
{
  perSystem = { config, pkgs, lib, ... }:
    let
      # The suites, in the order `measure` runs them. The `measure` lines
      # are rendered from this, `floors` below is asserted to name
      # exactly these, and nix/paired-lists reads the names out of this
      # literal list. Each suite's spec binary is the one its own spec
      # check runs (nix/spec-binary.nix), so coverage measures the binary
      # that check passed, and the suite is compiled once per check.
      suites = [
        { name = "todotxt"; }
        { name = "backend"; }
        { name = "raylib-widgets"; }
        { name = "pglite-embed"; }
      ];
      suiteNames = map (s: s.name) suites;
      suiteBins = map (s: s // { bin = config.packages."${s.name}-spec-binary"; }) suites;

      # backend/'s vendored shard tree, out of the file it moved to in
      # #305 precisely so this check could have it without restating
      # four pins. `backend/flake-module.nix` says why a second copy of
      # that list is the thing to avoid.
      inherit (import ../../backend/shards.nix { inherit pkgs lib; }) vendorShards;

      # suite -> percent floor, covered-line floor.
      #
      # First measured 2026-09-02 on af6235e, kcov 43 / crystal 1.19.1:
      #
      #   todotxt         100.00%   207 / 207     95 examples
      #   backend          96.94%  3800 / 3920   769 examples
      #   raylib-widgets   99.54%  1514 / 1521   627 examples
      #   pglite-embed     97.61%   612 / 627     68 examples
      #
      # Percent floors sit ~1.5 points under the measurement and line
      # floors ~2% under. Neither margin is for noise: with `-no-pie`
      # there is none to leave room for -- 88 successful runs of the
      # raylib-widgets suite, idle and loaded, returned the same 1514
      # every time, and six of todotxt returned the same 207. The
      # margin is for honest churn, a branch landing with its spec in
      # the same commit and dipping a point on the way past.
      #
      # 2% of the backend is ~76 lines, and the truncation experiment
      # in this file's header took out 22 by deleting 37 examples. So
      # the line floor catches a suite losing roughly a describe
      # block's worth of reach, which is about the smallest thing worth
      # failing a build over.
      floors = {
        todotxt = { percent = "98.50"; lines = 203; };
        backend = { percent = "95.40"; lines = 3724; };
        raylib-widgets = { percent = "98.00"; lines = 1483; };
        pglite-embed = { percent = "96.10"; lines = 600; };
      };

      floorRows =
        assert lib.assertMsg (lib.sort lib.lessThan (builtins.attrNames floors) == lib.sort lib.lessThan suiteNames)
          "nix/coverage: `floors` names ${toString (builtins.attrNames floors)} but `suites` names ${toString suiteNames}; a suite needs both a measure and a floor";
        lib.escapeShellArgs
          (lib.mapAttrsToList (n: f: "${n} ${f.percent} ${toString f.lines}") floors);
    in
    {
      # Linux only. kcov is a ptrace tool and nixpkgs marks it
      # linux-platforms, so naming it on darwin would fail *evaluation*
      # -- taking `nix flake show` and `nix flake check` down with it,
      # the same way the root flake explains for x86_64-darwin. All
      # four suites still build and run on darwin; only their coverage
      # goes unmeasured there.
      checks = lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
        # run-suite.sh turns a suite that did not pass red, shown on a
        # suite of one example that leaves a child running (selftest.sh).
        burl-coverage-selftest = pkgs.runCommand "burl-coverage-selftest"
          { nativeBuildInputs = [ pkgs.crystal pkgs.kcov ]; }
          ''
            export HOME=$TMPDIR
            cat > tiny_spec.cr <<'CR'
            require "spec"

            describe "the tiny suite" do
              it "leaves a child running, then does what SUITE_CASE says" do
                Process.new("sleep", ["2"])
                case ENV["SUITE_CASE"]
                when "fails"  then 1.should eq 2
                when "errors" then raise "an error"
                when "silent" then LibC._exit(0)
                end
              end
            end
            CR
            crystal build --link-flags=-no-pie tiny_spec.cr -o tiny
            bash ${./selftest.sh} ${./run-suite.sh} "$PWD/tiny"
            touch $out
          '';
        burl-coverage = pkgs.stdenv.mkDerivation ({
          name = "burl-coverage";
          # Each suite's source is unpacked by `measure`, one at a time, at
          # the path its binary was compiled in.
          dontUnpack = true;
          # crystal: backend's mcp_spec builds a probe at run time.
          # openssh: backend's ssh_agent_spec starts a real ssh-agent.
          nativeBuildInputs = [ pkgs.crystal pkgs.kcov pkgs.jq pkgs.gnutar pkgs.openssh ];
          buildInputs = [ pkgs.sqlite pkgs.cmark-gfm ];
          # pglite-embed's own spec check sets both of these: one spec
          # reads the pinned data image and another the fs manifest.
          PGLITE_DATA_PATH = config.packages.pglite-data;
          PGLITE_FS_MANIFEST_PATH = config.packages.pglite-fs-manifest;
          buildPhase = ''
            export HOME=$TMPDIR
            mkdir -p "$TMPDIR/cov"
            : > "$TMPDIR/cov/results"

            # The binary is the one the suite's own spec check runs
            # (nix/spec-binary.nix), so the example count under coverage
            # is the count that check prints. It reads fixtures by
            # `__DIR__` and kcov maps it by its line tables, and both name
            # the directory it was compiled in, so each suite's source is
            # unpacked there, under $NIX_BUILD_TOP/source. The four
            # sources hold disjoint directories, so they share one tree
            # and nothing is ever removed.
            mkdir "$NIX_BUILD_TOP/source"
            ${lib.concatMapStringsSep "\n" (s: ''cp -r ${s.bin.src}/${s.name} "$NIX_BUILD_TOP/source/${s.name}"'') suiteBins}
            chmod -R u+w "$NIX_BUILD_TOP/source"

            # Called plainly, never inside `( ... ) || ...` or an `if`:
            # bash ignores errexit in a context that tests a failure, and
            # then only the last command's status would count.
            measure() {
              local name="$1" bin="$2"

              cd "$NIX_BUILD_TOP/source/$name"
              if [ "$name" = backend ]; then
                ${vendorShards}
              fi
              local want
              want="$(cat "$bin/compiled-in")"
              if [ "$PWD" != "$want" ]; then
                echo "burl-coverage: $name's spec binary was compiled in $want"
                echo "but would run from $PWD; see nix/spec-binary.nix."
                exit 1
              fi
              # A failing example fails this check too, and it does
              # mean a red line here can mean either thing -- read the
              # per-suite spec check first. run-suite.sh says how.
              bash ${./run-suite.sh} "$name" "$TMPDIR/cov/$name" \
                "$PWD/src" "$bin/bin/spec-binary"

              local json="$TMPDIR/cov/$name/spec-binary/coverage.json"
              # Read off a file, never off a pipe: a `producer | grep
              # -q` under `pipefail` can report failure because it
              # succeeded, which is what #233 cost months on.
              local pct cov tot
              pct=$(jq -r '.percent_covered' "$json")
              cov=$(jq -r '.covered_lines' "$json")
              tot=$(jq -r '.total_lines' "$json")

              # A suite whose examples all passed cannot have covered
              # none of its own source. If it says so, kcov lost the
              # run rather than the tree losing a test -- fail on the
              # true reason rather than letting the line floor below
              # report a deletion that never happened.
              if [ "$cov" -eq 0 ]; then
                echo "burl-coverage: $name reported 0 covered lines of $tot."
                echo "That is kcov collecting nothing, not a coverage drop:"
                echo "see the -no-pie section of nix/coverage/flake-module.nix."
                exit 1
              fi

              echo "$name $pct $cov $tot" >> "$TMPDIR/cov/results"
            }

            ${lib.concatMapStringsSep "\n" (s: "measure ${s.name} ${s.bin}") suiteBins}

            printf '%s\n' ${floorRows} > "$TMPDIR/cov/floors"

            echo
            echo "burl-coverage: line coverage over the display-free suites (kcov)."
            echo "ui/ is excluded on purpose -- see nix/coverage/flake-module.nix."
            echo "Coverage says which lines ran, not that anything asserted about them."
            echo

            awk '
              NR == FNR { fp[$1] = $2; fl[$1] = $3; next }
              {
                seen[$1] = 1
                if (fp[$1] == "") {
                  print "  " $1 ": measured but has no floor"
                  bad = 1
                  next
                }
                verdict = "ok"
                if ($2 + 0 < fp[$1] + 0) { verdict = "FAIL percent"; bad = 1 }
                else if ($3 + 0 < fl[$1] + 0) { verdict = "FAIL lines"; bad = 1 }
                printf "  %-16s %7s%%  %5d / %-5d lines   floor %s%% / %d   %s\n", \
                  $1, $2, $3, $4, fp[$1], fl[$1], verdict
              }
              END {
                for (n in fp) if (!(n in seen)) {
                  print "  " n ": has a floor but was never measured"
                  bad = 1
                }
                print ""
                if (bad) {
                  print "burl-coverage: below floor."
                  print "Re-baseline in nix/coverage/flake-module.nix only when the drop is"
                  print "understood -- deleted code lowers the line count legitimately, a"
                  print "deleted test lowers it for the wrong reason, and the two look alike."
                  exit 1
                }
                print "burl-coverage: all four suites at or above their floors."
              }
            ' "$TMPDIR/cov/floors" "$TMPDIR/cov/results"
          '';
          # kcov's own per-file and per-line report for each suite, so a
          # change in the line counts above can be traced to the lines:
          # `nix build .#checks.x86_64-linux.burl-coverage`, then diff
          # result/<suite>/cobertura.xml against an earlier build's.
          installPhase = ''
            mkdir -p $out
            cp "$TMPDIR/cov/results" $out/results
            for s in ${toString suiteNames}; do
              mkdir -p "$out/$s"
              cp "$TMPDIR/cov/$s/spec-binary/coverage.json" \
                 "$TMPDIR/cov/$s/spec-binary/cobertura.xml" "$out/$s/"
            done
          '';
        }
        # Each suite is one process under kcov, which is slower and holds more
        # than a shard (nix/spec-cap-watch.sh).
        // (import ../spec-cap.nix).env { mb = 6144; quiet = 1800; });
      };
    };
}
