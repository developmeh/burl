# plantuml: a parser for the sequence-diagram dialect of PlantUML (see
# shard.yml and CONFORMANCE.md). Zero shard dependencies -- plain
# Crystal over plain records, with no C library behind it -- so like
# todotxt and raylib-widgets, and unlike backend/ and ui/, there is
# nothing to vendor here and no binary to build. `cd plantuml && crystal
# spec` needs no shell at all.
#
# Four things here are worth a nix check: that its specs pass, that
# CONFORMANCE.md still cites examples that exist, that the examples in
# the doc comments still produce what they claim, and that the diagrams
# this repo actually keeps still parse clean.
#
# **The oracle is not here, and that is the design.** PlantUML has no
# specification, so every rule in CONFORMANCE.md was measured against
# the official native image -- 50 MB, run by hand at generation time,
# its verdicts written into the table and into the spec suite. Putting
# that download in `nix flake check` would cost every worktree on this
# machine a fixed-output fetch to re-derive answers that are already
# committed, and this repo already declined `nixpkgs#plantuml` (930 MiB
# closure) to render four text files. What guards against drift is the
# Oracle row in CONFORMANCE.md naming the version, which
# `conformance-check.sh` refuses to run without.
{ ... }:
{
  perSystem = { pkgs, lib, ... }:
    let
      # **This shard's version comes from its own `shard.yml`, and it is
      # one of the two derivations here that does not take
      # `burlVersion`.**
      #
      # todotxt/flake-module.nix argues this at length and the argument
      # is unchanged: a library's version is a statement about *its*
      # API, and nothing about burl's release cadence is a fact about
      # PlantUML parsing. What is worth adding for this shard is that
      # its version has a second thing to say -- the dialect it tracks
      # moves under it, so a bump here can mean "the oracle moved" as
      # easily as "the API moved", and CONFORMANCE.md's Oracle row is
      # what tells the two apart.
      #
      # Read out of `shard.yml` rather than duplicated into nix, so
      # there is still exactly one place. `lib.head` on an empty list is
      # an eval error, so a `version:` key that disappears fails the
      # flake rather than defaulting to something plausible.
      shardVersion =
        let
          lines = lib.splitString "\n" (builtins.readFile ./shard.yml);
          versionLines = lib.filter (lib.hasPrefix "version:") lines;
          raw = lib.removePrefix "version:" (lib.head versionLines);
        in
        lib.trim raw;
    in
    {
      devShells.plantuml = pkgs.mkShell {
        packages = with pkgs; [ crystal shards ];
      };

      packages.plantuml-docs = pkgs.stdenv.mkDerivation {
        pname = "plantuml-docs";
        version = shardVersion;
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = ''
          export HOME=$TMPDIR
          crystal docs --no-color \
            --project-name=plantuml \
            --project-version=${shardVersion} \
            --output=generated-docs
        '';
        installPhase = ''
          mkdir -p $out
          cp -r generated-docs/. $out/
        '';
      };

      # `crystal spec` includes `spec/features_spec.cr`, which runs the
      # Gherkin scenarios in `features/` against the parser. `src = ./.`
      # already carries `features/`, so nothing is widened for it -- but
      # like every source here a feature file nix can see is a TRACKED
      # one: an untracked `.feature` silently does not run.
      checks.plantuml-spec = pkgs.stdenv.mkDerivation {
        name = "plantuml-spec";
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = ''
          export HOME=$TMPDIR
          crystal spec --no-color
        '';
        installPhase = "touch $out";
      };

      # The feature files' shape: tags, docstrings, and every step in
      # README.md's vocabulary (`features/check.sh`). The spec suite
      # runs the parser scenarios; this is what holds the renderer and
      # oracle ones, which nothing can run yet, to the same vocabulary.
      # `perl` is named because `check.sh` turns README lines into
      # patterns with `pat.pl`.
      checks.plantuml-features = pkgs.stdenv.mkDerivation {
        name = "plantuml-features";
        src = ./.;
        nativeBuildInputs = [ pkgs.bash pkgs.perl ];
        buildPhase = ''
          patchShebangs features/check.sh
          features/check.sh
        '';
        installPhase = "touch $out";
      };

      # CONFORMANCE.md's citations, checked (ticket #339).
      #
      # The table there names, for every rule in the dialect, the spec
      # example that proves this shard follows it. That is only worth
      # anything if the citations are real, and the way such a table
      # rots is not that somebody edits it wrongly -- it is that
      # somebody renames an example and the prose still reads perfectly.
      # #205's lesson, two shards over.
      #
      # This one also refuses a row that claims a behaviour and cites
      # nothing, which todotxt's does not need to: over there the last
      # column summarised a published format a reader could go and
      # check, and here it is the only evidence there is.
      #
      # `bash` is named rather than assumed: the script is `#!/usr/bin/
      # env bash` and a nix builder's PATH has only what is listed here.
      checks.plantuml-conformance = pkgs.stdenv.mkDerivation {
        name = "plantuml-conformance";
        src = ./.;
        nativeBuildInputs = [ pkgs.bash ];
        buildPhase = ''
          patchShebangs conformance-check.sh
          ./conformance-check.sh
        '';
        installPhase = "touch $out";
      };

      # The examples in the doc comments of src/**/*.cr, run.
      #
      # The same mechanism as todotxt's, lifted rather than rewritten.
      # It earns its place here for a reason that shard did not have: in
      # a library whose whole subject is what one implementation happens
      # to do, a doc comment stating a behaviour is exactly as strong a
      # claim as a row in CONFORMANCE.md, and `Diagram#participants`'
      # example asserts the `order` rule that reads backwards.
      checks.plantuml-doc-examples = pkgs.stdenv.mkDerivation {
        name = "plantuml-doc-examples";
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal pkgs.bash ];
        buildPhase = ''
          export HOME=$TMPDIR
          patchShebangs doc-examples-check.sh
          ./doc-examples-check.sh
        '';
        installPhase = "touch $out";
      };

      # The repo's own diagrams, parsed.
      #
      # `docs/design/sequences/*.puml` are four diagrams somebody wrote
      # to explain ADR-0035 and ADR-0036 -- with boxes, coloured arrows,
      # coloured and multi-line notes, dividers and skinparams in them
      # because the explanation needed those, not because a parser
      # needed testing. A corpus written with no thought for this shard
      # cannot have been fitted to it, which is the one property a
      # fixture can never have.
      #
      # The corpus is outside the shard, so it is copied in rather than
      # reached for: `src = ./.` is what keeps every other check here
      # cheap, and a `src` widened to the repo root would rebuild all
      # four of them on any change anywhere.
      checks.plantuml-corpus = pkgs.stdenv.mkDerivation {
        name = "plantuml-corpus";
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal pkgs.bash ];
        buildPhase = ''
          export HOME=$TMPDIR
          patchShebangs corpus-check.sh
          ./corpus-check.sh ${../docs/design/sequences}
        '';
        installPhase = "touch $out";
      };
    };
}
