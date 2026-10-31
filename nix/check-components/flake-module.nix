# checks.burl-check-components: every flake check belongs to exactly one
# of the components `just check <component>` runs (plan 281, CHECKSPLIT).
# The names come from the evaluated flake, never from a list kept by hand,
# so a check added anywhere is seen here. PlantUML's checks live in
# `legacyPackages.<system>.plantumlChecks`, outside `checks`, so that
# `nix flake check` leaves them out. They are components too. The two
# sets go in separately because a PlantUML check must be in the plantuml
# component and nothing else may be (check.sh says why).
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
          bash ${./check.sh} checks plantuml ${../check-components.tsv}
          touch $out
        '';
    };
}
