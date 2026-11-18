# box-run.sh's entry: the derivation for one `just box-judge`,
# `just box-control`, `just box-spec`, `just box-txt-diff` or `just box-corpus-oracle`, from
# the flakes it names by URL. `tool` is the checkout whose derivations and
# scripts run; `old`, `new` and `tree` are commits.
#
# A non-empty `rerun` is set as an attribute of the derivation, which makes
# it a derivation nix has not built, so the run happens again rather than
# coming back from the store. A run's result is stored whatever it found,
# a failure included, so without it a flaky failure is only ever read back.
{ tool, kind, src ? "", list ? "", old ? "", new ? "", a ? "", b ? "", tree ? "", files ? ""
, construct ? "", seed ? "1", count ? "100", rerun ? "", oracle ? "" }:
let
  system = builtins.currentSystem;
  outputs = url:
    let f = builtins.getFlake url;
    in { checks = f.checks.${system}; legacyPackages = f.legacyPackages.${system}; packages = f.packages.${system}; };
  here = outputs tool;
  run =
    if kind == "judge" then
      here.legacyPackages.plantumlJudge
      ({
        src = builtins.path { path = /. + src; name = "judge-sources"; };
        list = if list == "" then null else builtins.path { path = /. + list; name = "judge-list"; };
        old = (outputs old).packages.plantuml;
        new = (outputs new).packages.plantuml;
      }
      // (if oracle == "" then { } else { inherit oracle; }))
    else if kind == "control" then
      here.legacyPackages.plantumlControl
      {
        src = builtins.path { path = /. + src; name = "control-sources"; };
        list = builtins.path { path = /. + list; name = "control-list"; };
        old = (outputs old).packages.plantuml;
        new = (outputs new).packages.plantuml;
        prefix = "/";
      }
    else if kind == "oraclecmp" then
      here.legacyPackages.plantumlJarCmp
      {
        src = builtins.path { path = /. + src; name = "oracle-cmp-sources"; };
        list = builtins.path { path = /. + list; name = "oracle-cmp-list"; };
        inherit a b;
      }
    else if kind == "spec" then
      here.legacyPackages.boxSpecRun
      {
        tree = outputs tree;
        files = builtins.filter (f: builtins.isString f && f != "") (builtins.split " " files);
      }
    else if kind == "txtdiff" then
      here.legacyPackages.boxTxtDiff
      (if src != "" then { dir = builtins.path { path = /. + src; name = "txt-diff-sources"; }; }
       else { inherit construct seed count; })
    else if kind == "corpus" then
      here.legacyPackages.boxCorpusOracle { }
    else if kind == "pixeldiff" then
      here.legacyPackages.boxPixelDiff
      {
        a = builtins.path { path = /. + src; name = "pixel-diff-a"; };
        b = builtins.path { path = /. + list; name = "pixel-diff-b"; };
        fuzz = construct;
      }
    else throw "run.nix: kind is judge, control, oraclecmp, spec, txtdiff, corpus or pixeldiff, not ${kind}";
in
if rerun == "" then run else run.overrideAttrs (_: { boxRerun = rerun; })
