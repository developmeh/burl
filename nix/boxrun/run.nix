# box-run.sh's entry: the derivation for one `just box-judge` or
# `just box-spec`, from the flakes it names by URL. `tool` is the checkout
# whose derivations and judge.sh run; `old`, `new` and `tree` are commits.
{ tool, kind, src ? "", list ? "", old ? "", new ? "", tree ? "", files ? "" }:
let
  system = builtins.currentSystem;
  outputs = url:
    let f = builtins.getFlake url;
    in { checks = f.checks.${system}; legacyPackages = f.legacyPackages.${system}; packages = f.packages.${system}; };
  here = outputs tool;
in
if kind == "judge" then
  here.legacyPackages.plantumlJudge
  {
    src = builtins.path { path = /. + src; name = "judge-sources"; };
    list = if list == "" then null else builtins.path { path = /. + list; name = "judge-list"; };
    old = (outputs old).packages.plantuml;
    new = (outputs new).packages.plantuml;
  }
else if kind == "spec" then
  here.legacyPackages.boxSpecRun
  {
    tree = outputs tree;
    files = builtins.filter (f: builtins.isString f && f != "") (builtins.split " " files);
  }
else throw "run.nix: kind is judge or spec, not ${kind}"
