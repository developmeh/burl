# burl-recipe: burl's recipe language as a library (ADR-0064, plan 430).
# Its dependencies are burl-md, for the `[[link]]` grammar, and through
# it cr-cmark-gfm, whose binding's postinstall git-clones and
# cmake-builds cmark-gfm; and todotxt, for a task's parts (RL8 unit 5c).
# So, as for burl-md, this shard's specs cannot run as a bare
# `crystal spec` in the checkout; this check is where they run, and
# `just spec burl-recipe` builds it. It links no SQLite: the library
# reaches a notebook only through the host interface the backend
# implements.
{ ... }:
{
  perSystem = { config, pkgs, lib, ... }:
    let
      cmark = import ../nix/cmark-gfm.nix { inherit pkgs; };
      # src/, spec/ and shard.yml, as burl-md's module narrows its own:
      # `${./.}` would hash this file too. Plus ADR-0064 and the recipes
      # guide, whose examples `spec/grammar_spec.cr` parses, so neither the
      # record nor the guide can drift from the parser.
      src = lib.fileset.toSource {
        root = ../.;
        fileset = lib.fileset.unions [
          ./src
          ./spec
          ./shard.yml
          ../docs/adr/0064-a-recipe-note-is-a-module-of-steps-over-named-data-sets.md
          ../docs/guide/recipes.md
          # Its two numbers, which `spec/guide_trigger_spec.cr` reads.
          ../backend/src/burl/recipe/trigger_limits.cr
        ];
      };
      burlMdSrc = lib.fileset.toSource {
        root = ../burl-md;
        fileset = lib.fileset.unions [ ../burl-md/src ../burl-md/shard.yml ];
      };
      # todotxt, for a task's parts (RL8 unit 5c); it has no dependencies.
      todotxtSrc = lib.fileset.toSource {
        root = ../todotxt;
        fileset = lib.fileset.unions [ ../todotxt/src ../todotxt/shard.yml ];
      };
    in
    {
      devShells.burl-recipe = pkgs.mkShell {
        # A per-worktree CRYSTAL_CACHE_DIR, as `just` exports (plan 281, 121).
        shellHook = builtins.readFile ../nix/crystal-cache-hook.sh;
        packages = with pkgs; [ crystal shards cmark-gfm ];
      };

      # What `lib/` holds, for the check below and for `muta-cr run`, which
      # builds this shard in a checkout (`prepare` in muta-cr.yml).
      packages.burl-recipe-lib = pkgs.runCommand "burl-recipe-lib" { } (''
        mkdir -p lib/cmark lib/burl-md lib/todotxt
        cp -r ${cmark.src}/. lib/cmark/
        cp -r ${burlMdSrc}/. lib/burl-md/
        cp -r ${todotxtSrc}/. lib/todotxt/
      '' + cmark.archives + ''
        cp -r lib $out
      '');

      checks.burl-recipe-spec = pkgs.stdenv.mkDerivation ({
        name = "burl-recipe-spec";
        inherit src;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = ''
          export HOME=$TMPDIR
          cd burl-recipe
          cp -r --no-preserve=mode ${config.packages.burl-recipe-lib} lib
          ${(import ../nix/spec-cap.nix).install}
          crystal spec --no-color
        '';
        installPhase = "touch $out";
      } // (import ../nix/spec-cap.nix).env { mb = 2048; });
    };
}
