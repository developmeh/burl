# checks.burl-paired-lists: every hand-kept list of shards, compared to
# the shards on disk. `check.sh` carries the argument; `exclusions.tsv`
# carries every deliberate absence with its reason.
#
# The fileset is exactly what the truth and the lists need, and no more:
# every `shard.yml` (the truth), every `flake-module.nix` (the flake
# imports and the `<shard>-spec` checks), the root `.cr` files (the loose
# members of the format and lint lists), each shard's `spec/*.cr` (which
# shards have specs -- the `.cr` only, because `ui/spec` also holds
# hundreds of golden PNGs this has no use for), and the files the other
# lists live in.
{ ... }:
{
  perSystem = { pkgs, lib, ... }:
    let
      root = ../..;
      entries = builtins.readDir root;
      rootNames = builtins.attrNames entries;
      looseCr = lib.filter (n: entries.${n} == "regular" && lib.hasSuffix ".cr" n) rootNames;
      shardDirs = lib.filter
        (n: entries.${n} == "directory" && builtins.pathExists (root + "/${n}/shard.yml"))
        rootNames;
      specDirs = lib.filter (d: builtins.pathExists (root + "/${d}/spec")) shardDirs;

      pairedSrc = lib.fileset.toSource {
        inherit root;
        fileset = lib.fileset.unions ([
          ../../flake.nix
          ../../justfile
          ../../.ameba.yml
          ../../nix/arch/shape-check.sh
          ./check.sh
          ./exclusions.tsv
          (lib.fileset.fileFilter (f: f.name == "flake-module.nix") root)
        ]
        ++ map (d: root + "/${d}/shard.yml") shardDirs
        ++ map (d: lib.fileset.fileFilter (f: f.hasExt "cr") (root + "/${d}/spec")) specDirs
        ++ map (n: root + "/${n}") looseCr);
      };
    in
    {
      checks.burl-paired-lists = pkgs.runCommand "burl-paired-lists" { } ''
        bash ${pairedSrc}/nix/paired-lists/check.sh ${pairedSrc} ${pairedSrc}/nix/paired-lists/exclusions.tsv
        touch $out
      '';
    };
}
