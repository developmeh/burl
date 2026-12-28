# checks.burl-lint: `ameba` over the Crystal tree, gating on its exit
# code (#304).
#
# Nothing ran a linter here before. Measured on master with ameba 1.6.4
# straight after #303's formatting pass: 125 files, 371 findings. The
# argument for every one of the six rules that is now configured
# differently -- and for the four methods that carry an inline
# exemption -- lives in `.ameba.yml` at the repo root, next to the
# setting it justifies rather than in this derivation.
#
# The one property worth restating here, because it is the property a
# check has or does not have: **this fails on a single finding.** ameba
# exits 1 the moment it reports one, so there is nothing to parse and
# no count to compare against a remembered baseline -- which is
# deliberate. #205, #290 and #194 were each a gate that reported a
# number and passed anyway, and a linter is the easiest possible place
# to make that mistake a fourth time.
#
# Same shape as `checks.burl-format` (nix/format/flake-module.nix): a
# command, and its exit code is the answer. It shares that check's path
# list too -- the four shards' `src/` plus the two root scripts that
# belong to no shard -- except that here the list lives in `.ameba.yml`'s
# `Globs` rather than on the command line, so `ameba` typed by hand in a
# checkout inspects exactly what CI does. That is why `.ameba.yml` is in
# the fileset below and why the build phase takes no arguments.
#
# ameba parses rather than compiles, so this needs no shard, no `lib/`
# and none of the C libraries the real builds link against. That is what
# makes it seconds rather than minutes, and it is also why `spec/` being
# out of scope is a decision about noise and not about cost -- see
# `.ameba.yml`'s header.
{ ... }:
{
  perSystem = { pkgs, lib, ... }:
    let
      lintSrc = lib.fileset.toSource {
        root = ../..;
        fileset = lib.fileset.unions [
          ../../.ameba.yml
          ../../backend/src
          ../../burl-otel/src
          ../../todotxt/src
          ../../plantuml/src
          ../../burl-md/src
          ../../burl-mount/src
          ../../burl-recipe/src
          ../../raylib-widgets/src
          ../../raylib-compose/src
          ../../ui/src
          ../../muta-cr/src
          ../../codeql-cr/src
          ../../play.cr
          ../../seed_playground.cr
        ];
      };
    in
    {
      checks.burl-lint = pkgs.stdenv.mkDerivation {
        name = "burl-lint";
        src = lintSrc;
        nativeBuildInputs = [ pkgs.ameba ];
        buildPhase = ''
          export HOME=$TMPDIR
          ameba --no-color
        '';
        installPhase = "touch $out";
      };
    };
}
