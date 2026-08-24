# `checks.burl-diagrams-manifest`: docs/diagrams/manifest.tsv still
# agrees with the sha256 of every .drawio/.svg pair it names (#228).
#
# The failure this closes: edit a .drawio, forget `just diagrams`, and
# the README keeps serving an SVG that no longer matches the source
# somebody will next open -- silently, because nothing read the pair
# together. Goldens get exactly this shape already (`just goldens`
# writes, `checks.burl-ui-render` verifies); diagrams only had the write
# half until this.
#
# What makes this check unusual for the sandbox is what it does *not*
# need. Verifying by re-exporting would mean drawio-headless, which
# nixpkgs marks unfree, is Electron-sized, and starts an Xvfb -- none of
# which belongs in `nix flake check` (see `just diagrams` in the root
# justfile, which pays that cost so this never has to). Hashing needs
# none of it: `docs/diagrams/manifest.sh check` reads the four .drawio
# and four .svg files already sitting in the source tree and compares
# sha256sums that `just diagrams` already committed, so this check is
# coreutils and nothing else.
#
# The script is shared with `just diagrams-check` rather than
# reimplemented here, for the same reason `burl-ui-render` and
# `nix run .#verify-render` share one harness instead of two: a check
# that could disagree with the local loop that told you it was safe to
# commit is worse than not having the local loop.
{ ... }:
{
  perSystem = { pkgs, ... }:
    {
      checks.burl-diagrams-manifest = pkgs.stdenv.mkDerivation {
        name = "burl-diagrams-manifest";
        src = ../../docs/diagrams;
        dontConfigure = true;
        buildPhase = ''
          bash manifest.sh check
        '';
        installPhase = "touch $out";
      };
    };
}
