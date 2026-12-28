# `checks.burl-layering`, `burl-seams`, `burl-shape` and `burl-arch-selftest`:
# #518 phase 0's code-shape instruments, over baselines of named violations.
# `burl-spec-clash` and its selftest share the library and the store, and
# read the spec files rather than the sources (plan 281's backlog).
#
# ## Why these run here and not from a worktree
#
# The local `just layering` recipe exists and says, in its own output,
# that its answer is weaker than this one. That is not modesty. Two
# measured facts make a worktree run untrustworthy for these rules in
# particular:
#
#   - `backend/lib` is **not tracked**. A fresh worktree has none, and
#     the older worktrees have it only because somebody created it by
#     hand months ago. Without it `crystal tool dependencies` dies on a
#     missing shard -- and it dies *after* printing a partial graph.
#   - Two of the three vendored shard symlinks are **absolute**, into the
#     main checkout. So a worktree's UI analysis resolves backend sources
#     from master rather than from the branch under test.
#
# Both mean a local run can silently measure a different tree. Here the
# source is git's tracked set and the shards are `vendorShards`, the same
# pinned tree the binaries and the spec suites use, so the graph is the
# branch's own.
{ ... }:
{
  perSystem = { pkgs, lib, ... }:
    let
      inherit (import ../../backend/shards.nix { inherit pkgs lib; }) vendorShards;

      archSrc = lib.fileset.toSource {
        root = ../..;
        fileset = lib.fileset.unions [
          ../../nix/arch
          ../../backend/src
          ../../backend/shard.yml
          ../../backend/shard.lock
          ../../db
          # Plan 281 item 178: shape-check reads it for comments inside a
          # CREATE statement, which SQLite stores in every new .burl.
          ../../backend/db/schema.sql
          ../../raylib-widgets/src
          ../../ui/src
          ../../todotxt/src
          ../../plantuml/src
          # #563: burl-otel joins the shape rules. **Measured free
          # before it was added** -- 251 files became 263 and 3668 defs
          # became 3793, with **zero** new baseline rows, because no
          # burl-otel file is over 500 non-comment lines (the largest is
          # `transport.cr` at 306) and no def is over 60 code lines.
          #
          # This is one of arch's **two** lists; the other is the `find`
          # in `shape-check.sh`. A shard in one and not the other is
          # silent both ways -- without this line that `find` matches
          # nothing, and without the `find` entry the source arrives in
          # the sandbox and nothing walks it.
          ../../burl-otel/src
          # #571: the composition kit, in both of arch's lists, and read
          # by `layering-check.sh`'s rule 4 as well as the shape rules.
          ../../raylib-compose/src
          # Plan 308: burl-md, in both of arch's lists.
          ../../burl-md/src
          ../../burl-mount/src
          # ADR-0064: burl-recipe, in both of arch's lists, and read by
          # `layering-check.sh`'s rule 8.
          ../../burl-recipe/src
          # Plan 310 slice 5: muta-cr, in both of arch's lists.
          ../../muta-cr/src
          # Plan 2459: codeql-cr, in both of arch's lists.
          ../../codeql-cr/src
        ];
      };

      # The Claude Code mod's sources, which only `checks.burl-shape`
      # reads. Kept out of `archSrc` so that editing the mod moves
      # burl-shape's derivation and leaves burl-layering's, which
      # compiles Crystal, cached.
      modSrc = lib.fileset.toSource {
        root = ../..;
        fileset = ../../claude-mod/hooks;
      };

      # Every .nix file, which only `checks.burl-shape` reads, for its
      # usr-bin-env shebang rule (plan 281, ENVSHEBANG). Kept out of
      # `archSrc` for modSrc's reason: a .nix edit moves burl-shape alone.
      nixSrc = lib.fileset.toSource {
        root = ../..;
        fileset = lib.fileset.fileFilter (f: f.hasExt "nix") ../..;
      };

      # `checks.burl-spec-clash`'s producer, built from its one file so
      # that editing a spec reruns the check and not the compile.
      specClashProducer = pkgs.stdenv.mkDerivation {
        name = "burl-specclash";
        src = lib.fileset.toSource {
          root = ./.;
          fileset = ./specclash.cr;
        };
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = ''
          export HOME=$TMPDIR
          crystal build specclash.cr -o specclash
        '';
        installPhase = "install -Dm755 specclash $out/bin/specclash";
      };

      # Every `.cr` in the tree, which is a superset of what the check
      # reads: it finds the suites by their `spec/**/*_spec.cr`, and a
      # fileset predicate sees a file's name but not its directory.
      specSrc = lib.fileset.toSource {
        root = ../..;
        fileset = lib.fileset.fileFilter (f: f.hasExt "cr") ../..;
      };
    in
    {
      # The rules themselves, against the committed baselines.
      checks.burl-layering = pkgs.stdenv.mkDerivation {
        name = "burl-layering";
        src = archSrc;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = ''
          export HOME=$TMPDIR
          cd backend
          ${vendorShards}
          cd ..
          # `bash <script>` rather than executing it: a file written at
          # 644 has its mode copied into the store, and a direct
          # invocation fails a long way from its cause.
          bash nix/arch/layering-check.sh "$PWD"
        '';
        installPhase = "touch $out";
      };

      # The checks run against inputs whose answers are known, in both

      # `checks.burl-seams`: which files write each piece of App's state,
      # with a ratchet on the ones more than one file writes.
      #
      # No crystal and no shards -- it is grep and awk over one source
      # tree, so it costs milliseconds beside the builds and fails at
      # edit time rather than after one. The same argument the region
      # checks make for living in bash.
      #
      # This is the instrument the dropped third layering rule was
      # reaching for. That rule would have counted which files *mention*
      # backend types; this counts shared mutable state, which is what
      # coupling is.
      checks.burl-seams = pkgs.runCommand "burl-seams" { } ''
        cp -r ${archSrc} src
        chmod -R u+w src
        bash src/nix/arch/seam-check.sh src
        touch $out
      '';

      # `checks.burl-shape`: how big the files and the branching defs
      # are, ratcheted on named violations.
      #
      # Thresholds came from the distribution rather than from taste --
      # `shape-rules.sh` carries the measurement and the argument for
      # sitting well past the tail rather than near the median. The
      # backlog's third measurement, ivars and constants per type, is
      # deliberately absent: `App` is one type across 53 files, a
      # per-file count is not a count per type, and `checks.burl-seams`
      # already answers the coupling question that count was a proxy for.
      checks.burl-shape = pkgs.runCommand "burl-shape" { } ''
        cp -r ${archSrc} src
        chmod -R u+w src
        cp -r ${modSrc}/claude-mod src/
        chmod -R u+w src
        cp -r --no-preserve=mode ${nixSrc}/. src/
        bash src/nix/arch/shape-check.sh src
        touch $out
      '';
      # directions. No crystal, no shards, no graph -- it drives the rule
      # functions directly with fixtures, which is why it costs
      # milliseconds and can be the thing that fails at edit time.
      #
      # A check needs a check when its finding is an absence, and #528 is
      # what that costs when nobody writes one: a branch that had never
      # executed with a subject in it, in a test or in a real run.
      checks.burl-arch-selftest = pkgs.runCommand "burl-arch-selftest" { } ''
        cp -r ${../arch} arch
        chmod -R u+w arch
        bash arch/arch-selftest.sh
        touch $out
      '';

      # `checks.burl-spec-clash`: no two spec files of one suite define the
      # same method. Every suite compiles its spec files into one binary,
      # where the copy loaded last wins and a one-file run cannot see it
      # (plan 281's backlog). `specclash-check.sh` says which way it fails.
      checks.burl-spec-clash = pkgs.runCommand "burl-spec-clash" { } ''
        cp -r ${../arch} arch
        chmod -R u+w arch
        SPECCLASH=${specClashProducer}/bin/specclash \
          bash arch/specclash-check.sh ${specSrc}
        touch $out
      '';

      # The same check over fixture trees whose answers are known: a red
      # fixture per property Crystal ignores, a silent one per property it
      # keeps, and every refusal.
      checks.burl-spec-clash-selftest = pkgs.runCommand "burl-spec-clash-selftest" { } ''
        cp -r ${../arch} arch
        chmod -R u+w arch
        SPECCLASH=${specClashProducer}/bin/specclash \
          bash arch/specclash-selftest.sh
        touch $out
      '';
    };
}
