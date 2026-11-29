# todotxt: a parser and writer for the todo.txt line format (see
# shard.yml). Zero shard dependencies -- plain Crystal over plain
# records, with no C library behind it -- so like raylib-widgets and
# unlike backend/ and ui/ there is nothing to vendor here and no binary
# to build. Three things here are worth a nix check: that its specs
# pass, that CONFORMANCE.md still cites examples that exist, and that
# the examples in the doc comments still produce what they claim.
#
# That is also what makes it the only shard in this repo besides
# raylib-widgets whose specs run *outside* nix: `cd todotxt && crystal
# spec` needs no shell at all. backend/ and ui/ cannot, because the
# cmark shard's postinstall git-clones and cmake-builds cmark-gfm --
# which is precisely one of the couplings #280 took this file out of.
{ ... }:
{
  perSystem = { config, pkgs, lib, ... }:
    let
      specBinary = import ../nix/spec-binary.nix { inherit pkgs lib; };
      # **This shard's version comes from its own `shard.yml`, and it is
      # the one derivation here that does not take `burlVersion`.**
      #
      # That is a deliberate exception to the root flake's
      # one-place-a-version-is-written rule, and the rule is right for
      # everything it still covers: `burl-ui`, `burl-backend` and
      # `burl-mcp` are one product released together, so a release there
      # is "edit VERSION, commit, tag".
      #
      # This is not that. A library's version is a statement about *its*
      # API -- what a dependent may rely on and what broke -- and
      # nothing about burl's release cadence is a fact about todo.txt
      # parsing. Stamping `burl-ui`'s number on it would have said
      # 1.23.0 for a shard whose first published API this is, and every
      # burl release after would have claimed a change here that never
      # happened. raylib-widgets' module flags this as the thing that
      # flips "if this shard is ever actually extracted"; #281 flips it
      # a step early, because the version is read by `shards` today and
      # extraction only changes who hosts the repository.
      #
      # Read out of `shard.yml` rather than duplicated into nix, so
      # there is still exactly one place -- just a different one.
      # `lib.head` on an empty list is an eval error, so a `version:`
      # key that disappears fails the flake rather than defaulting to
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
      devShells.todotxt = pkgs.mkShell {
        # A per-worktree CRYSTAL_CACHE_DIR, as `just` exports (plan 281, 121).
        shellHook = builtins.readFile ../nix/crystal-cache-hook.sh;
        packages = with pkgs; [ crystal shards ];
      };

      # `crystal docs` over the shard. Cheap for the same reason the
      # check is: zero dependencies means no `vendorShards` step.
      #
      # Versioned from `VERSION` like every other derivation, which is
      # the root flake's one-place-a-version-is-written rule -- and the
      # rule raylib-widgets' module already flags as the thing that
      # changes if the shard is ever actually extracted to its own
      # repo. It is worth restating here because this shard is a
      # publication candidate rather than a hypothetical one: the
      # moment it has its own repo, `shard.yml`'s own version becomes
      # the source of truth and this argument leaves with it.
      packages.todotxt-docs = pkgs.stdenv.mkDerivation {
        pname = "todotxt-docs";
        version = shardVersion;
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = ''
          export HOME=$TMPDIR
          crystal docs --no-color \
            --project-name=todotxt \
            --project-version=${shardVersion} \
            --output=generated-docs
        '';
        installPhase = ''
          mkdir -p $out
          cp -r generated-docs/. $out/
        '';
      };

      # Compiled once and also run under kcov by checks.burl-coverage
      # (nix/spec-binary.nix).
      packages.todotxt-spec-binary = specBinary.mkSpecBinary {
        dir = "todotxt";
        src = specBinary.suiteSrc { dir = "todotxt"; files = [ "src" "spec" "shard.yml" ]; };
      };
      checks.todotxt-spec = specBinary.mkSpecCheck {
        name = "todotxt-spec";
        dir = "todotxt";
        bin = config.packages.todotxt-spec-binary;
      };

      # CONFORMANCE.md's citations, checked (ticket #281).
      #
      # The table there names, for every rule in the format, the spec
      # example that proves this shard follows it. That is only worth
      # anything if the citations are real, and the way such a table
      # rots is not that somebody edits it wrongly -- it is that
      # somebody renames an example and the prose still reads
      # perfectly. #205's lesson, one shard over.
      #
      # `bash` is named rather than assumed: the script is `#!/usr/bin/
      # env bash` and a nix builder's PATH has only what is listed here.
      checks.todotxt-conformance = pkgs.stdenv.mkDerivation {
        name = "todotxt-conformance";
        src = ./.;
        nativeBuildInputs = [ pkgs.bash ];
        buildPhase = ''
          patchShebangs conformance-check.sh
          ./conformance-check.sh
        '';
        installPhase = "touch $out";
      };

      # The examples in src/todotxt.cr's doc comments, run.
      #
      # Crystal has no doctest runner, and examples are the first thing
      # a reader trusts and the last thing anyone re-runs -- one in this
      # shard was wrong on the day it was written. This compiles and
      # executes every fenced block and checks each `# => ` against the
      # real `#inspect`.
      checks.todotxt-doc-examples = pkgs.stdenv.mkDerivation {
        name = "todotxt-doc-examples";
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal pkgs.bash ];
        buildPhase = ''
          export HOME=$TMPDIR
          patchShebangs doc-examples-check.sh
          ./doc-examples-check.sh
        '';
        installPhase = "touch $out";
      };
    };
}
