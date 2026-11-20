# checks.burl-check-components: every flake check belongs to exactly one
# of the components `just check <component>` runs (plan 281, CHECKSPLIT).
# The names come from the evaluated flake, never from a list kept by hand,
# so a check added anywhere is seen here. PlantUML's checks live in
# `legacyPackages.<system>.plantumlChecks`, outside `checks`, so that
# `nix flake check` leaves them out. They are components too. The two
# sets go in separately because a PlantUML check must be in the plantuml
# component and nothing else may be (check.sh says why).
#
# The same run reads docs/checks.md, the catalog that says what each
# check guards. It fails when a check has no row there, when a row names
# no check, and when a row sits under another component's heading.
{ ... }:
{
  perSystem = { config, pkgs, lib, ... }:
    let
      checks = builtins.attrNames config.checks;
      plantuml = builtins.attrNames config.legacyPackages.plantumlChecks;
    in
    {
      checks.burl-check-components = pkgs.runCommand "burl-check-components"
        { nativeBuildInputs = [ pkgs.gnugrep pkgs.gnused pkgs.coreutils ]; }
        ''
          printf '%s\n' ${lib.escapeShellArgs checks} > checks
          printf '%s\n' ${lib.escapeShellArgs plantuml} > plantuml
          bash ${./check.sh} checks plantuml ${../check-components.tsv} ${../../docs/checks.md}
          touch $out
        '';
    };
}
