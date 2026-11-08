# box-run.sh's entry: the derivation for one `just box-judge` or
# `just box-spec`, from the flakes it names by URL. `tool` is the checkout
# whose derivations and judge.sh run; `old`, `new` and `tree` are commits.
#
# A non-empty `rerun` is set as an attribute of the derivation, which makes
# it a derivation nix has not built, so the run happens again rather than
# coming back from the store. A run's result is stored whatever it found,
# a failure included, so without it a flaky failure is only ever read back.
{ tool, kind, src ? "", list ? "", old ? "", new ? "", tree ? "", files ? "", rerun ? "" }:
let
  system = builtins.currentSystem;
  outputs = url:
    let f = builtins.getFlake url;
    in { checks = f.checks.${system}; legacyPackages = f.legacyPackages.${system}; packages = f.packages.${system}; };
  here = outputs tool;
  run =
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
    else throw "run.nix: kind is judge or spec, not ${kind}";
in
if rerun == "" then run else run.overrideAttrs (_: { boxRerun = rerun; })
