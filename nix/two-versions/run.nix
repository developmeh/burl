# One run of drive.sh or table.sh: a released version against this tree, both named by flake URL (run.sh). A failing run is stored
# too, with its log: `$out/rc` is the script's exit status.
{ tool, old, new, rerun ? "", script ? "drive", recorded ? "", record ? "" }:
let
  system = builtins.currentSystem;
  of = url: builtins.getFlake url;
  pkgs = (of tool).inputs.nixpkgs.legacyPackages.${system};
  backend = url: (of url).legacyPackages.${system}.plain-burl-backend;
  # peer.cr built in that version's tree, by the package that builds the router check's phone.
  compile = "crystal build phone.cr -o phone";
  peer = url: (of url).packages.${system}.burl-router-phone.overrideAttrs (was: {
    pname = "burl-two-versions-peer";
    buildPhase =
      if pkgs.lib.hasInfix compile was.buildPhase
      then builtins.replaceStrings [ compile ] [ "cp ${./peer.cr} peer.cr\ncrystal build peer.cr -o phone" ] was.buildPhase
      else throw "two-versions: ${url} builds its phone some other way";
  });
in
pkgs.runCommand "burl-two-versions"
{
  nativeBuildInputs = [ pkgs.openssh pkgs.coreutils pkgs.gnused pkgs.gnugrep pkgs.gawk pkgs.sqlite ];
  OLD_BE = "${backend old}/bin/burl-backend";
  NEW_BE = "${backend new}/bin/burl-backend";
  OLD_PEER = "${peer old}/bin/phone";
  NEW_PEER = "${peer new}/bin/phone";
  LIB = "${./lib.sh}";
  TABLE = if recorded == "" then "" else "${/. + recorded}";
  RECORD = record;
  inherit rerun;
} ''
  mkdir -p $out
  rc=0
  bash ${./. + "/${script}.sh"} > $out/log 2>&1 || rc=$?
  cat $out/log
  echo $rc > $out/rc
''
