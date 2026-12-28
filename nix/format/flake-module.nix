# checks.burl-format: `crystal tool format --check` over the whole
# Crystal tree, gating on the formatter's own idea of "clean" rather
# than a hand-kept style guide (#303).
#
# Nothing ran this before. Measured on master ahead of the check landing
# (crystal 1.19.1, 2026-09-02): 51 files were out of layout across
# backend/, todotxt/, raylib-widgets/, ui/, play.cr and
# seed_playground.cr. A formatting commit fixed the drift -- in one pass
# for fifty of them and in two for `backend/src/burl/cli.cr`, which is
# #310 and the reason for the note this prints on failure. This is what
# keeps the drift from reaccumulating: `crystal tool format` was always
# something anyone could run and nothing meant anyone had to.
#
# Same shape as `todotxt-conformance` and `todotxt-doc-examples`
# (todotxt/flake-module.nix): a command, and its exit code is the
# answer. `crystal tool format --check` already exits non-zero the
# moment any file would change, so there is nothing here to parse.
#
# **It stays a single `--check`, and the note it prints is not a
# loophole in that** (#310). A check that reformats in order to decide
# whether reformatting is needed can never fail, so the fix for the
# formatter's non-idempotence lives in `just format` -- which writes --
# and all this does is say so at the moment somebody is staring at the
# red wondering why running the formatter did not clear it. Explaining a
# failure is not the same act as repairing one, and only the second
# would cost this check its meaning.
#
# One derivation covering every path rather than one per shard, because
# `crystal tool format backend burl-otel todotxt plantuml raylib-widgets ui play.cr
# seed_playground.cr` is the one invocation the ticket measured and
# splitting it would mean re-deriving which paths travel together a
# second time. `play.cr` and `seed_playground.cr` live at the repo root
# and belong to no shard, which is the other reason this sits under
# `nix/` rather than beside one of them -- the same placement
# `nix/adr/` and `nix/diagrams/` use for a check that reads more than
# one directory.
#
# **The fileset and the argument list are one list now, `formatPaths`.**
# They were two, and a shard had to be in both: a fileset entry without
# a matching argument copies the source into the sandbox and never opens
# it, and an argument without a fileset entry fails on a path that is
# not there. Both are rendered from the list below. `just
# format`'s `paths=()` is a second copy of the same list, and it is the
# *fixer* to these two's detector -- the asymmetry that let #563 S1
# report "clean after one pass" over a shard it had never read.
# CONTRIBUTING.md's "Adding a shard" has the full grid of which
# instrument holds which list.
{ ... }:
{
  perSystem = { pkgs, lib, ... }:
    let
      # Repo-relative, in the order the formatter is given them.
      formatPaths = [
        "backend"
        "burl-otel"
        "todotxt"
        "plantuml"
        "burl-md"
        "burl-mount"
        "burl-recipe"
        "raylib-widgets"
        "raylib-compose"
        "ui"
        "muta-cr"
        "codeql-cr"
        "play.cr"
        "seed_playground.cr"
      ];
      # Inputs kept exactly as written, so the formatter never opens them:
      # codeql-cr's extractor is tested on code that does not parse or is
      # not formatted. `just format`'s `excludes=()` is the same list.
      formatExcludes = [
        "codeql-cr/fixtures"
        "codeql-cr/demo/broken"
      ];
      excludeArgs = lib.concatMapStringsSep " " (e: "-e ${e}") formatExcludes;
      formatSrc = lib.fileset.toSource {
        root = ../..;
        fileset = lib.fileset.unions (map (p: ../.. + "/${p}") formatPaths);
      };
    in
    {
      checks.burl-format = pkgs.stdenv.mkDerivation {
        name = "burl-format";
        src = formatSrc;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = ''
          export HOME=$TMPDIR
          # One `--check`, and its status read off the command rather
          # than off a pipe. `set +e` because stdenv runs this under
          # `-e`, where a non-zero exit would end the phase before the
          # note below could be printed -- and the note is the entire
          # point of catching it.
          set +e
          crystal tool format --check ${excludeArgs} ${lib.concatStringsSep " " formatPaths}
          rc=$?
          set -e
          if [ "$rc" -ne 0 ]; then
            cat >&2 <<'NOTE'

          If you just ran `crystal tool format` and this still failed, run it again.
          `crystal tool format` is not idempotent (#310, measured on crystal 1.19.1):
          a multi-paragraph comment directly above a def-level `rescue` settles on a
          layout with two blank lines there, and one pass only ever adds one -- so a
          file that had none needs two passes, and after the first the formatter and
          `--check` genuinely disagree. `just format` runs to that fixed point and
          refuses if a third pass is ever needed. This check stays a single --check
          on the committed tree on purpose: one that reformatted in order to decide
          whether reformatting was needed could never fail.
          NOTE
            exit "$rc"
          fi
        '';
        installPhase = "touch $out";
      };
    };
}
