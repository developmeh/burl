# todotxt: a parser and writer for the todo.txt line format (see
# shard.yml). Zero shard dependencies -- plain Crystal over plain
# records, with no C library behind it -- so like raylib-widgets and
# unlike backend/ and ui/ there is nothing to vendor here and no binary
# to build. The one artifact worth a nix check is that its specs pass.
#
# That is also what makes it the only shard in this repo besides
# raylib-widgets whose specs run *outside* nix: `cd todotxt && crystal
# spec` needs no shell at all. backend/ and ui/ cannot, because the
# cmark shard's postinstall git-clones and cmake-builds cmark-gfm --
# which is precisely one of the couplings #280 took this file out of.
{ ... }:
{
  perSystem = { pkgs, burlVersion, ... }:
    {
      devShells.todotxt = pkgs.mkShell {
        packages = with pkgs; [ crystal shards ];
      };

      # `crystal docs` over the shard. Cheap for the same reason the
      # check is: zero dependencies means no `vendorShards` step.
      #
      # Versioned from `VERSION` like every other derivation, which is
      # the root flake's one-place-a-version-is-written rule -- and the
      # rule raylib-widgets' module already flags as the thing that
      # changes if the shard is ever actually extracted to its own
      # repo. It is worth restating here because this shard is a
      # publication candidate rather than a hypothetical one: the
      # moment it has its own repo, `shard.yml`'s own version becomes
      # the source of truth and this argument leaves with it.
      packages.todotxt-docs = pkgs.stdenv.mkDerivation {
        pname = "todotxt-docs";
        version = burlVersion;
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = ''
          export HOME=$TMPDIR
          crystal docs --no-color \
            --project-name=todotxt \
            --project-version=${burlVersion} \
            --output=generated-docs
        '';
        installPhase = ''
          mkdir -p $out
          cp -r generated-docs/. $out/
        '';
      };

      checks.todotxt-spec = pkgs.stdenv.mkDerivation {
        name = "todotxt-spec";
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = ''
          export HOME=$TMPDIR
          crystal spec --no-color
        '';
        installPhase = "touch $out";
      };

      # CONFORMANCE.md's citations, checked (ticket #281).
      #
      # The table there names, for every rule in the format, the spec
      # example that proves this shard follows it. That is only worth
      # anything if the citations are real, and the way such a table
      # rots is not that somebody edits it wrongly -- it is that
      # somebody renames an example and the prose still reads
      # perfectly. #205's lesson, one shard over.
      #
      # `bash` is named rather than assumed: the script is `#!/usr/bin/
      # env bash` and a nix builder's PATH has only what is listed here.
      checks.todotxt-conformance = pkgs.stdenv.mkDerivation {
        name = "todotxt-conformance";
        src = ./.;
        nativeBuildInputs = [ pkgs.bash ];
        buildPhase = ''
          patchShebangs conformance-check.sh
          ./conformance-check.sh
        '';
        installPhase = "touch $out";
      };
    };
}
