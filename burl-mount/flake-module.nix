# burl-mount (ADR-0076): a notebook's notes as a read-only folder, through
# FUSE. Linux only, since it speaks `/dev/fuse`.
#
# It uses the backend's library and nothing of the backend uses it, so no
# other package or check changes with or without this module. Its specs run
# only in `checks.burl-mount-spec`, because the backend's cmark binding needs
# the vendored archives; `just spec burl-mount` builds that check.
{ ... }:
{
  perSystem = { config, pkgs, lib, burlVersion, burlStamp, ... }:
    let
      linux = pkgs.stdenv.hostPlatform.isLinux;
      inherit (import ../backend/shards.nix { inherit pkgs lib; }) vendorShards;
      # What the backend's library compiles from.
      backendSrc = lib.fileset.toSource {
        root = ../backend;
        fileset = lib.fileset.unions [
          ../backend/src
          ../backend/shard.yml
          ../backend/db/schema.sql
        ];
      };
      vendor = vendorShards + ''
        mkdir -p lib/burl-backend
        cp -r ${backendSrc}/. lib/burl-backend/
      '';
      narrowSrc = paths: lib.fileset.toSource {
        root = ./.;
        fileset = lib.fileset.unions paths;
      };
      inputs = [ pkgs.sqlite pkgs.cmark-gfm ];
    in
    {
      packages = lib.optionalAttrs linux {
        burl-mount = config.legacyPackages.burlMountAt burlStamp;
      };

      legacyPackages = lib.optionalAttrs linux {
        plain-burl-mount = config.legacyPackages.burlMountAt burlVersion;
        burlMountAt = burlVersion: pkgs.stdenv.mkDerivation {
          pname = "burl-mount";
          version = burlVersion;
          src = narrowSrc [ ./src ./shard.yml ];
          nativeBuildInputs = [ pkgs.crystal pkgs.scdoc ];
          buildInputs = inputs;
          buildPhase = ''
            ${vendor}
            export BURL_VERSION=${burlVersion}
            crystal build src/mount.cr -o burl-mount --release
          '';
          installPhase = ''
            mkdir -p $out/bin $out/share/man/man1
            cp burl-mount $out/bin/
            scdoc < ${../docs/man/burl-mount.1.scd} > $out/share/man/man1/burl-mount.1
          '';
          meta.platforms = lib.platforms.linux;
        };
      };

      checks = lib.optionalAttrs linux {
        burl-mount-spec = pkgs.stdenv.mkDerivation ({
          name = "burl-mount-spec";
          src = narrowSrc [ ./src ./spec ./shard.yml ];
          nativeBuildInputs = [ pkgs.crystal ];
          buildInputs = inputs;
          buildPhase = ''
            export HOME=$TMPDIR
            ${vendor}
            ${(import ../nix/spec-cap.nix).install}
            crystal spec --no-color
          '';
          installPhase = "touch $out";
        } // (import ../nix/spec-cap.nix).env { mb = 2048; });

        # What burl-mount refuses before it mounts anything, which needs no
        # `/dev/fuse`: the sandbox has none (spec/refusals.sh).
        burl-mount = pkgs.runCommand "burl-mount"
          { nativeBuildInputs = [ pkgs.sqlite pkgs.coreutils pkgs.gnugrep ]; } ''
          export HOME=$TMPDIR
          bash ${./spec/refusals.sh} \
            ${config.legacyPackages.plain-burl-mount}/bin/burl-mount \
            ${config.legacyPackages.plain-burl-backend}/bin/burl-backend
          touch $out
        '';

        # The wire structs against the kernel header (wire-probe/probe.c).
        burl-mount-wire = pkgs.stdenv.mkDerivation {
          name = "burl-mount-wire";
          src = narrowSrc [ ./src/burl_mount/wire.cr ./wire-probe ];
          nativeBuildInputs = [ pkgs.crystal ];
          buildInputs = [ pkgs.linuxHeaders ];
          buildPhase = ''
            export HOME=$TMPDIR
            $CC -o probe-c wire-probe/probe.c
            crystal build wire-probe/probe.cr -o probe-cr
            ./probe-c | sort > header.txt
            ./probe-cr | sort > structs.txt
            diff header.txt structs.txt
            echo "burl-mount-wire: $(wc -l < header.txt) sizes, offsets and numbers agree"
          '';
          installPhase = "touch $out";
        };
      };
    };
}
