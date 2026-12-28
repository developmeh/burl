# burl-mount (ADR-0076): a notebook's notes as a read-only folder, through
# FUSE. Linux only, since it speaks `/dev/fuse`.
#
# It uses the backend's library and nothing of the backend uses it, so no
# other package or check changes with or without this module. Its specs run
# only in `checks.burl-mount-spec`, because the backend's cmark binding needs
# the vendored archives; `just spec burl-mount` builds that check.
{ self, lib, ... }:
{
  # The switch a person turns on; the home-manager one is listed in
  # ../nix/serve-unit/flake-module.nix, where that set is defined.
  flake.nixosModules.burl-mount = import ./nixos-module.nix { inherit self; };

  perSystem = { config, pkgs, lib, system, burlVersion, burlStamp, ... }:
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

      # Both modules evaluated as NixOS and home-manager would, with stand-ins
      # for the options they set. Nothing is built or mounted.
      stub = {
        options.environment.systemPackages = lib.mkOption { type = lib.types.listOf lib.types.anything; default = [ ]; };
        options.programs.fuse.enable = lib.mkOption { type = lib.types.bool; default = false; };
        options.home.packages = lib.mkOption { type = lib.types.listOf lib.types.anything; default = [ ]; };
        options.assertions = lib.mkOption { type = lib.types.listOf lib.types.anything; default = [ ]; };
      };
      evaluate = module: { settings, onLinux ? true }:
        let
          hostPkgs = if onLinux then pkgs else pkgs // {
            stdenv = pkgs.stdenv // { hostPlatform = pkgs.stdenv.hostPlatform // { isLinux = false; }; };
          };
          c = (lib.evalModules {
            modules = [ stub module { config.programs.burl-mount = settings; } ];
            specialArgs.pkgs = hostPkgs;
          }).config;
          paths = map (p: builtins.unsafeDiscardStringContext p.outPath);
        in
        {
          system = paths c.environment.systemPackages;
          user = paths c.home.packages;
          fuse = c.programs.fuse.enable;
          failed = map (a: a.message) (lib.filter (a: !a.assertion) c.assertions);
        };
      nixos = evaluate self.nixosModules.burl-mount;
      home = evaluate self.homeManagerModules.burl-mount;
      own = builtins.unsafeDiscardStringContext self.packages.${system}.burl-mount.outPath;
      other = builtins.unsafeDiscardStringContext pkgs.hello.outPath;
      nothing = { system = [ ]; user = [ ]; fuse = false; failed = [ ]; };
      cases = [
        { name = "NixOS, off by default"; got = nixos { settings = { }; }; want = nothing; }
        { name = "home-manager, off by default"; got = home { settings = { }; }; want = nothing; }
        {
          name = "NixOS, on: the flake's burl-mount and FUSE";
          got = nixos { settings.enable = true; };
          want = nothing // { system = [ own ]; fuse = true; };
        }
        {
          name = "home-manager, on: the flake's burl-mount and no system setting";
          got = home { settings.enable = true; };
          want = nothing // { user = [ own ]; };
        }
        {
          name = "a given package is the one installed";
          got = nixos { settings = { enable = true; package = pkgs.hello; }; };
          want = nothing // { system = [ other ]; fuse = true; };
        }
        {
          name = "macOS fails the assertion and installs nothing";
          got = home { settings.enable = true; onLinux = false; };
          want = nothing // { failed = [ "programs.burl-mount mounts through FUSE on Linux, so Linux only." ]; };
        }
      ];
      line = each:
        if each.got == each.want then "ok    ${each.name}"
        else "FAIL  ${each.name}: got ${builtins.toJSON each.got}, want ${builtins.toJSON each.want}";
      report = lib.concatMapStringsSep "\n" line cases;
      failures = lib.length (lib.filter (each: each.got != each.want) cases);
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
          nativeBuildInputs = [ pkgs.crystal pkgs.sqlite ];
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

        burl-mount-unit = pkgs.runCommand "burl-mount-unit" { inherit report; passAsFile = [ "report" ]; } ''
          cat "$reportPath"; echo
          if [ ${toString failures} -ne 0 ]; then
            echo "burl-mount-unit: ${toString failures} case(s) FAILED"
            exit 1
          fi
          echo "burl-mount-unit: all ${toString (lib.length cases)} cases ok"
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
