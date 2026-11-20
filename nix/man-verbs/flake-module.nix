# checks.burl-man-verbs: burl-backend(1) and the burl-backend CLI name
# the same verbs, and each verb the same options. Both are read as text,
# so nothing is compiled; check.sh says how each side is read and when
# it fails.
{ ... }:
{
  perSystem = { pkgs, ... }: {
    checks.burl-man-verbs = pkgs.runCommand "burl-man-verbs"
      { nativeBuildInputs = [ pkgs.gawk pkgs.gnugrep pkgs.gnused pkgs.coreutils ]; }
      ''
        bash ${./check.sh} ${../../backend/src/burl/cli.cr} ${../../docs/man/burl-backend.1.scd}
        touch $out
      '';
  };
}
