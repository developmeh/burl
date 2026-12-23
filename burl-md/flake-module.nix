# burl-md: burl's markdown extensions as grammar and model (plan 308).
# Its one dependency is cr-cmark-gfm, vendored from the pin every
# markdown-reading shard here shares (nix/cmark-gfm.nix). That binding's
# postinstall git-clones and cmake-builds cmark-gfm, so unlike todotxt
# and raylib-widgets this shard's specs cannot run as a bare
# `crystal spec` in the checkout; this check is where they run, and
# `just spec burl-md` builds it.
{ ... }:
{
  perSystem = { pkgs, lib, ... }:
    let
      cmark = import ../nix/cmark-gfm.nix { inherit pkgs; };
      # src/, spec/ and shard.yml only: `${./.}` would hash this module
      # too, so editing a comment here would rebuild a spec run whose
      # inputs had not changed.
      src = lib.fileset.toSource {
        root = ./.;
        fileset = lib.fileset.unions [ ./src ./spec ./shard.yml ];
      };
    in
    {
      devShells.burl-md = pkgs.mkShell {
        # A per-worktree CRYSTAL_CACHE_DIR, as `just` exports (plan 281, 121).
        shellHook = builtins.readFile ../nix/crystal-cache-hook.sh;
        packages = with pkgs; [ crystal shards cmark-gfm ];
      };

      checks.burl-md-spec = pkgs.stdenv.mkDerivation ({
        name = "burl-md-spec";
        inherit src;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = ''
          export HOME=$TMPDIR
          mkdir -p lib/cmark
          cp -r ${cmark.src}/. lib/cmark/
        '' + cmark.archives + ''
          ${(import ../nix/spec-cap.nix).install}
          crystal spec --no-color
        '';
        installPhase = "touch $out";
      } // (import ../nix/spec-cap.nix).env { mb = 2048; });
    };
}
