# burl-otel: the OpenTelemetry exporter (ADR-0044). Zero shard
# dependencies -- stdlib `http/client`, `openssl`, `json` and nothing
# else -- so like `todotxt` and `raylib-widgets`, and unlike `backend/`
# and `ui/`, there is nothing to vendor here and no binary to build.
#
# That is also what makes it the third shard in this repo whose specs
# run *outside* nix: `cd burl-otel && crystal spec` needs no shell. Keep
# it that way. The moment this shard grows a dependency with a C library
# behind it, that property goes, and it is the property that makes the
# fast loop fast.
{ ... }:
{
  perSystem = { config, pkgs, lib, ... }:
    let
      # This shard's version comes from its own `shard.yml`, not from
      # `VERSION`. `todotxt/flake-module.nix` argues that exception to
      # the root flake's one-place-a-version-is-written rule in full and
      # the argument transfers whole: a library's version is a statement
      # about *its* API, and nothing about burl's release cadence is a
      # fact about OTLP encoding.
      #
      # `lib.head` on an empty list is an eval error, so a `version:` key
      # that disappears fails the flake rather than defaulting to
      # something plausible.
      shardVersion =
        let
          lines = lib.splitString "\n" (builtins.readFile ./shard.yml);
          versionLines = lib.filter (lib.hasPrefix "version:") lines;
          raw = lib.removePrefix "version:" (lib.head versionLines);
        in
        lib.trim raw;
    in
    {
      devShells.burl-otel = pkgs.mkShell {
        # A per-worktree CRYSTAL_CACHE_DIR, as `just` exports (plan 281, 121).
        shellHook = builtins.readFile ../nix/crystal-cache-hook.sh;
        packages = with pkgs; [ crystal shards ];
      };

      # The specs, with two guards the bare `crystal spec` does not give.
      #
      # **The exit code is read off a file, never off a pipe.** This
      # repo has paid for that rule twice (#233's SIGPIPE, and a
      # `just check` whose "exit 0" was `tail`'s), and a `crystal spec |
      # tee` here would report `tee`'s status.
      #
      # **A suite that did not run is a failure, and it has TWO shapes.**
      # Both were measured here rather than reasoned about, and they are
      # not the same case:
      #
      #   - an **empty spec directory** exits 0 and prints *nothing at
      #     all* -- no summary line, an empty log;
      #   - a **spec file with no examples in it** exits 0 and prints
      #     `0 examples, 0 failures, 0 errors, 0 pending`.
      #
      # So a guard that only refused a zero count would pass the first
      # case silently, which is the more likely one for a new shard: a
      # spec directory that is empty, or whose files stopped being
      # picked up. Both are refused below -- a missing summary line and
      # a zero count -- and in a build log either is otherwise
      # indistinguishable from a suite that ran and passed. That is the
      # "an absent failure list is green AND not-run" shape, and a new
      # shard is exactly where it bites, because the first commit
      # legitimately has almost nothing in it and the check goes green
      # before it can mean anything.
      checks.burl-otel-spec = pkgs.stdenv.mkDerivation {
        name = "burl-otel-spec";
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = ''
          export HOME=$TMPDIR

          set +e
          crystal spec --no-color > spec.log 2>&1
          rc=$?
          set -e
          cat spec.log

          if [ "$rc" -ne 0 ]; then
            echo "burl-otel spec: exit $rc" >&2
            exit 1
          fi

          # Crystal's summary line is "N examples, M failures, ...".
          examples=$(sed -n 's/^\([0-9][0-9]*\) examples\?,.*/\1/p' spec.log | tail -1)
          if [ -z "$examples" ]; then
            echo "burl-otel spec: exit 0 but no summary line in the output --" >&2
            echo "  the suite did not run, which is not the same as passing." >&2
            exit 1
          fi
          if [ "$examples" -eq 0 ]; then
            echo "burl-otel spec: 0 examples. A suite with nothing in it exits 0" >&2
            echo "  and reads exactly like one that passed. Refusing." >&2
            exit 1
          fi
          echo "burl-otel spec: exit 0, $examples examples"
        '';
        installPhase = "touch $out";
      };

      # `crystal docs` over the shard, on `todotxt-docs`' terms. Cheap
      # for the same reason the check is: zero dependencies means no
      # `vendorShards` step.
      packages.burl-otel-docs = pkgs.stdenv.mkDerivation {
        pname = "burl-otel-docs";
        version = shardVersion;
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = ''
          export HOME=$TMPDIR
          crystal docs --no-color \
            --project-name=burl-otel \
            --project-version=${shardVersion} \
            --output=generated-docs
        '';
        installPhase = ''
          mkdir -p $out
          cp -r generated-docs/. $out/
        '';
      };

      # The docs package, gated. `nix/docs/flake-module.nix` does exactly
      # this for the aggregate -- `checks.burl-docs =
      # config.packages.burl-docs` -- and the reason is the same: a docs
      # build that nothing in `nix flake check` evaluates is a build that
      # breaks silently, and `crystal docs` is a second compiler front end
      # over the same source, so it catches things a spec run does not.
      #
      # A line rather than a derivation: the package IS the check, and
      # wrapping it in a `runCommand` that touches `$out` would add a
      # layer that can only fail for reasons of its own.
      #
      # **This shard is NOT in the aggregated docs site**, which is a
      # separate omission and deliberately not fixed from here --
      # `nix/docs/flake-module.nix` copies `burl-backend`, `ui` and
      # `raylib-widgets` into one tree and adding a fourth is that
      # module's decision. See *Open* for the full list of places a new
      # shard has to register itself, which is longer than anybody
      # expects and is written down nowhere.
      checks.burl-otel-docs = config.packages.burl-otel-docs;
    };
}
