# checks.burl-format: `crystal tool format --check` over the whole
# Crystal tree, gating on the formatter's own idea of "clean" rather
# than a hand-kept style guide (#303).
#
# Nothing ran this before. Measured on master ahead of the check landing
# (crystal 1.19.1, 2026-09-02): 51 files were out of layout across
# backend/, todotxt/, raylib-widgets/, ui/, play.cr and
# seed_playground.cr. A formatting commit fixed the drift in one pass;
# this is what keeps it from reaccumulating -- `crystal tool format` was
# always something anyone could run and nothing meant anyone had to.
#
# Same shape as `todotxt-conformance` and `todotxt-doc-examples`
# (todotxt/flake-module.nix): a command, and its exit code is the
# answer. `crystal tool format --check` already exits non-zero the
# moment any file would change, so there is nothing here to parse.
#
# One derivation covering every path rather than one per shard, because
# `crystal tool format backend todotxt raylib-widgets ui play.cr
# seed_playground.cr` is the one invocation the ticket measured and
# splitting it would mean re-deriving which paths travel together a
# second time. `play.cr` and `seed_playground.cr` live at the repo root
# and belong to no shard, which is the other reason this sits under
# `nix/` rather than beside one of them -- the same placement
# `nix/adr/` and `nix/diagrams/` use for a check that reads more than
# one directory.
{ ... }:
{
  perSystem = { pkgs, lib, ... }:
    let
      formatSrc = lib.fileset.toSource {
        root = ../..;
        fileset = lib.fileset.unions [
          ../../backend
          ../../todotxt
          ../../raylib-widgets
          ../../ui
          ../../play.cr
          ../../seed_playground.cr
        ];
      };
    in
    {
      checks.burl-format = pkgs.stdenv.mkDerivation {
        name = "burl-format";
        src = formatSrc;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = ''
          export HOME=$TMPDIR
          crystal tool format --check backend todotxt raylib-widgets ui play.cr seed_playground.cr
        '';
        installPhase = "touch $out";
      };
    };
}
