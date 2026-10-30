# checks.claude-mod: the burl mod for Claude Code (`claude-mod/`, plan 836)
# passes `claude plugin validate` and its own specs under
# `claude plugin test`.
#
# The claude that runs them comes from github:sadjow/claude-code-nix, the
# input /etc/nixos installs on this machine, pinned to the same rev so the
# check runs the claude the fleet runs. burl's nixpkgs carries 2.1.222,
# which predates function-hooks mods: its validate refuses the hooks module
# and it has no `plugin test` (measured 2026-10-29). Only `package.nix` is
# taken from the input, called against burl's nixpkgs, with unfree allowed
# for that one package.
#
# A broken copy of the mod must fail validate first. Without it, a check
# whose claude validated nothing would read as green.
{ inputs, ... }:
{
  perSystem = { pkgs, lib, system, ... }:
    let
      claudePkgs = import inputs.nixpkgs {
        inherit system;
        config.allowUnfreePredicate = p: lib.getName p == "claude-code";
      };
      claude = claudePkgs.callPackage "${inputs.claude-code-nix}/package.nix" { };
      modSrc = lib.fileset.toSource {
        root = ../../claude-mod;
        fileset = ../../claude-mod;
      };
    in
    {
      checks.claude-mod = pkgs.runCommand "claude-mod" { } ''
        export HOME=$TMPDIR/home
        mkdir -p "$HOME"
        version=$(${claude}/bin/claude --version)
        if [ -z "$version" ]; then
          echo "CONTROL FAILED claude-mod: claude --version printed nothing"
          exit 1
        fi
        echo "CONTROL claude-mod: claude $version"
        cp -r ${modSrc} mod
        chmod -R u+w mod

        # A contract may export types and nothing else, so a value export
        # is an error validate must report.
        cp -r mod broken
        echo 'export {}' >> broken/types/index.d.ts
        if ${claude}/bin/claude plugin validate broken > broken.log 2>&1; then
          echo "CONTROL FAILED claude-mod: a broken contract passed validate"
          cat broken.log
          exit 1
        fi
        echo "CONTROL claude-mod: a broken contract fails validate"

        ${claude}/bin/claude plugin validate mod
        ${claude}/bin/claude plugin test mod
        touch $out
      '';
    };
}
