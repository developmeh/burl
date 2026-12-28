{
  description = "burl - personal FOSS successor to myBase";

  # Offered to anyone who builds this flake: burl's own outputs, so they
  # are fetched rather than compiled. Nix asks before honouring these
  # unless the user trusts them or passes --accept-flake-config.
  nixConfig = {
    extra-substituters = [ "https://burl.cachix.org" ];
    extra-trusted-public-keys = [
      "burl.cachix.org-1:ewYCyu4A3UHWdalT3iTl0/9cfXQsu6sb36I9WqCYXUg="
    ];
  };

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    # Intel Macs only, for the trial named under `systems` below: nixpkgs
    # 26.11 dropped x86_64-darwin, and this is the branch that still has it.
    nixpkgs-intel.url = "github:NixOS/nixpkgs/nixpkgs-26.05-darwin";
    flake-parts.url = "github:hercules-ci/flake-parts";
    # The claude that checks claude-mod/: see nix/claude-mod/flake-module.nix.
    # Pinned to the rev /etc/nixos uses; bump the two together.
    claude-code-nix = {
      url = "github:sadjow/claude-code-nix/1ce054c09e8a10c4480c281178ff7e2a737aec17";
      flake = false;
    };
    # kwike, which the build box runs to report itself (plan 1272). Only
    # its source: nix/buildbox/kwike.nix builds it, here for box.sh and on
    # the box at boot, and main.tf reads this lock entry's rev into the
    # box's configuration. A kwike change can break `box up`, so it moves
    # only by a deliberate lock change.
    # The nixpkgs the build box boots: its image and its channel are
    # nix/buildbox/variables.tf's nixos_release, 26.05.13297.fa1373130d5a,
    # and this is that revision. Only checks.burl-buildbox-userdata reads
    # it, for the image's ec2-metadata-fetcher.sh, which gunzips the box's
    # user data (plan 1272). The check fails if the two revisions part.
    nixpkgs-buildbox = {
      url = "github:NixOS/nixpkgs/fa1373130d5a21c040a47c5dbe1913d59ed91808";
      flake = false;
    };
    kwik-e-mart = {
      url = "git+https://git.sr.ht/~ninjapanzer/kwike?rev=080e8d158f80e1f2933932efb4121d94465af8af";
      flake = false;
    };
  };

  outputs = inputs@{ flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      # x86_64-darwin is here for a TRIAL of an Intel Mac build (plan 282,
      # Paul 2026-11-20). It is not a promise: burl claims a platform once
      # it has been run there (HANDOFF.md, "Platform reach"), and nothing
      # has run on an Intel Mac.
      #
      # nixpkgs 26.11 (which nixpkgs-unstable now is) dropped support for
      # Intel Macs outright, so through `nixpkgs` the system does not fail
      # at build time — it fails at *eval* time, taking `nix flake show`/
      # `nix flake check` down with it. So only that one system takes its
      # nixpkgs from `nixpkgs-intel`, the 26.05 darwin branch
      # (security-supported to end of 2026), in `_module.args.pkgs` below,
      # and every other system keeps `nixpkgs`. Remove the system, the
      # input and that `if` together if the trial is dropped or 26.05
      # stops receiving fixes.
      systems = [ "x86_64-linux" "aarch64-linux" "aarch64-darwin" "x86_64-darwin" ];

      imports = [
        ./db/flake-module.nix
        # Before backend/, which depends on it by path.
        ./todotxt/flake-module.nix
        # Likewise: backend/ takes burl-otel as a path dependency, and
        # ui/ reaches it transitively (ADR-0044).
        ./burl-otel/flake-module.nix
        ./backend/flake-module.nix
        # A notebook as a read-only folder (ADR-0076). Linux only; it uses
        # the backend and nothing uses it.
        ./burl-mount/flake-module.nix
        ./plantuml/flake-module.nix
        ./raylib-widgets/flake-module.nix
        ./raylib-compose/flake-module.nix
        # burl's markdown extensions (plan 308), over the cmark pin
        # in nix/cmark-gfm.nix.
        ./burl-md/flake-module.nix
        # burl's recipe language (ADR-0064), which the backend uses and
        # which uses burl-md for its links.
        ./burl-recipe/flake-module.nix
        ./ui/flake-module.nix
        # burl on Android (plan 1507): the engine as libburl.so and the APK.
        # Packages only, x86_64-linux only; it adds no check.
        ./android/flake-module.nix
        # The always-on serve unit for the phone (plan 1507), a home-manager
        # module: flake.homeManagerModules.burl-serve. No package, no check.
        ./nix/serve-unit/flake-module.nix
        ./pglite-embed/flake-module.nix
        # Developer tooling rather than a burl component -- see the
        # module's own header for why it exists at all.
        ./nix/crystalline/flake-module.nix
        ./nix/docs/flake-module.nix
        ./nix/diagrams/flake-module.nix
        ./nix/adr/flake-module.nix
        ./nix/deskgpu/flake-module.nix
        ./nix/handoff/flake-module.nix
        ./nix/arch/flake-module.nix
        ./nix/mutation/flake-module.nix
        ./nix/coverage/flake-module.nix
        ./nix/format/flake-module.nix
        ./nix/lint/flake-module.nix
        ./nix/paired-lists/flake-module.nix
        ./nix/hermes-memory/flake-module.nix
        ./nix/claude-mod/flake-module.nix
        ./nix/claude-skill/flake-module.nix
        # The non-nix Linux release tarball (plan 282 slice A).
        ./nix/dist/flake-module.nix
        # The guard on Crystal binaries' symbol-version count (VERSYM).
        ./nix/versym/flake-module.nix
        ./nix/man-verbs/flake-module.nix
        ./nix/check-components/flake-module.nix
        # The AWS tools for the remote builder, as a shell of their own
        # (plan 281, BUILDBOX).
        ./nix/buildbox/flake-module.nix
        # Spec runs as derivations, for the box to run (plan 281, BUILDBOX).
        ./nix/boxrun/flake-module.nix
        # Builders as config: burl-route and burl-boxd (plan 1352).
        ./nix/builders/flake-module.nix
        # The performance harness (plan 1509 slice 0).
        ./perf/flake-module.nix
        # muta-cr, the mutation and reverse-coverage shard, kept here until
        # plan 310 slice 5-6 and then moved to its own repository (Paul,
        # 2026-12-10).
        ./muta-cr/flake-module.nix
        # codeql-cr, a CodeQL extractor for Crystal and its queries (plan
        # 2459), kept here until it is promoted and then moved to its own
        # repository (Paul, 2026-12-10).
        ./codeql-cr/flake-module.nix
      ];

      perSystem = { config, pkgs, lib, system, ... }:
      let
        glLibPath = import ./ui/gl.nix { inherit lib pkgs; };
      in {
        # The one place a version number is written down. Every
        # flake-module takes `burlVersion` as a perSystem argument and
        # every derivation's `version` comes from here, so a release is
        # "edit VERSION, commit, tag" and cannot half-land — before this,
        # `0.1.0` was typed out in three derivations independently.
        #
        # `_module.args`, the same mechanism `pkgs` is overridden with
        # below, because flake-parts modules are separate files that
        # share nothing else. `lib.fileContents` (not `readFile`) strips
        # the trailing newline: with it, the store path would end
        # `burl-ui-0.1.0\n`, which is not a legal derivation name.
        #
        # It is *not* derived from `git describe`. A flake evaluated from
        # a store copy has no git metadata at all, so that would make
        # `nix build github:...` and a local build disagree — and the tag
        # would then be the source of truth for a number the built
        # artifact could not see. VERSION is committed; the tag names the
        # commit that carries it.
        #
        # **Two exceptions, since #281 and #339, and they are a scope
        # correction rather than a hole.** `todotxt/` and `plantuml/`
        # take their versions from their own `shard.yml` and never read
        # this. The rule above is about *the product*: burl-ui,
        # burl-backend and burl-mcp ship together, so one number for the
        # three of them is exactly right. A library's version is a
        # different statement -- what a dependent may rely on and what
        # broke -- and burl's release cadence is not a fact about
        # todo.txt parsing, nor about PlantUML's. Those shards' modules
        # argue it at length and read the value out of one place, just
        # not this one.
        #
        # `plantuml/`'s number has a second thing to say that the rule
        # cannot cover from here: the dialect it parses is defined by
        # one implementation and moves under it, so a bump there can
        # mean "the oracle moved" as easily as "the API moved".
        # `plantuml/CONFORMANCE.md`'s Oracle row is what tells those
        # two apart, and `plantumlChecks.plantuml-conformance` refuses without
        # it.
        _module.args.burlVersion = lib.fileContents ./VERSION;
        # **What an installable build says it is** (plan 282, DEVVERSION;
        # Paul, 2026-12-08). VERSION on master reads the next release with
        # `-dev` (`1.82.0-dev`), and a build of it reports that plus the
        # commit it was built from, as one semver string:
        # `1.82.0-dev+d8e73f1de`, or `+dirty` from a tree with uncommitted
        # changes, which has no commit to name. A release commit's VERSION
        # has no `-dev`, so a tag builds the plain number, as before.
        #
        # Only the installable outputs carry it: `packages.burl-ui`,
        # `burl-backend` and `burl-mcp` and what bundles them (the dist
        # tarball, the Mac apps, the install routes, the mod and skill).
        # Checks build `legacyPackages.plain-burl-*` with VERSION as
        # written, because a commit-stamped string compiled into every
        # binary would rebuild every check and golden on every commit and
        # stop two trees with the same sources sharing their builds
        # (burl-coordinator's ruling). `burl-version-stamp` pins both halves.
        _module.args.burlStamp =
          let v = lib.fileContents ./VERSION; in
          if lib.hasSuffix "-dev" v
          then "${v}+${if inputs.self ? rev then builtins.substring 0 9 inputs.self.rev else "dirty"}"
          else v;
        # nixpkgs builds raylib with -DINCLUDE_EVERYTHING=TRUE, which
        # switches on every optional raylib feature — including
        # SUPPORT_BUSY_WAIT_LOOP, which replaces WaitTime's sleep with a
        # pure `while (GetTime() < target) {}` spin. That is the CPU bug:
        # EndDrawing's frame pacer burned the entire ~16ms frame budget
        # spinning on clock_gettime, pinning one core at ~100% regardless
        # of vsync (root-caused with strace -c — zero nanosleep calls —
        # and gdb stack samples all landing in WaitTime → glfwGetTime;
        # confirmed in the .so: WaitTime disassembles to two GetTime
        # calls and a ret, no nanosleep). Turning the flag off restores
        # raylib's own default pacer (SUPPORT_PARTIALBUSY_WAIT_LOOP, also
        # on via INCLUDE_EVERYTHING): nanosleep ~95% of the wait, spin
        # only the last 5% for precision.
        #
        # **That remaining 5% spin was itself most of the idle cost, and
        # the first fix stopped one step short of it.** `perf record` on
        # an idle window over an empty `.burl`: 57.2% of all samples in
        # WaitTime, 36.0% of them in __vdso_clock_gettime alone, against
        # ~17% for the rest of EndDrawing and ~6% for glyph drawing. A
        # pacer that sleeps 95% of a frame can still dominate a profile,
        # because the app has almost nothing else to do — the 5% is 5% of
        # the *wait*, not of the work.
        #
        # So the second flag turns that off too and WaitTime becomes one
        # nanosleep (checked the same way the first fix was: WaitTime now
        # disassembles to a single nanosleep call and a ret, with no
        # GetTime at all). Idle goes 7.1-7.9% of a core -> 3.0-3.4%,
        # measured on both binaries over the same intervals, and the
        # frame rate does not move: 600 frames in 10.33s either way,
        # 58.1 fps against 58.1. The precision the spin buys is real and
        # is worth nothing here — vsync is already requested, and burl
        # draws text.
        _module.args.pkgs = import (if system == "x86_64-darwin" then inputs.nixpkgs-intel else inputs.nixpkgs) {
          inherit system;
          overlays = [
            (final: prev: {
              raylib = prev.raylib.overrideAttrs (old: {
                cmakeFlags = (old.cmakeFlags or [ ])
                  ++ [ "-DSUPPORT_BUSY_WAIT_LOOP:BOOL=FALSE" "-DSUPPORT_PARTIALBUSY_WAIT_LOOP:BOOL=FALSE" ];
                # Plan 1509: raylib queues at most 16 typed characters and 16
                # key presses per frame (MAX_CHAR_PRESSED_QUEUE and
                # MAX_KEY_PRESSED_QUEUE, rcore.c, each behind an #ifndef) and
                # its GLFW callbacks drop the rest without a word
                # (rcore_desktop_glfw.c, the `< MAX_..._QUEUE` tests). So a
                # frame long enough for more than 16 keys to arrive lost the
                # excess before burl could read it: measured 2026-11-18, 114
                # characters typed into a slow note saved as 65-104, burl
                # draining exactly what raylib held, 16 a frame at most.
                # v1.73.0 did it too. 512 is a stall of over 5 s at 100
                # keys a second; each queue is an int array, 2 KB.
                NIX_CFLAGS_COMPILE = (old.NIX_CFLAGS_COMPILE or "")
                  + " -DMAX_CHAR_PRESSED_QUEUE=512 -DMAX_KEY_PRESSED_QUEUE=512";
                # Plan 1857 S1d: raylib 6.0 (and 6.2) vendor stb_image v2.30,
                # whose GIF decoder is wrong for a frame with disposal 3,
                # "restore to previous". It restores from `out - 2 * stride`
                # (stbi__load_gif_main), two frames BEFORE its own buffer, so
                # such a frame copies heap memory into its transparent pixels
                # (CVE-2023-45661, stb #1538). Measured 2026-11-27: burl's GIF
                # stickers drew other pictures' pixels, and a decode-only probe
                # crashed with signal 11 in LoadImageAnimFromMemory.
                #
                # Pointing that pointer into the buffer is not enough: v2.30's
                # model of the previous frame is itself wrong when two frames
                # in a row restore to previous. Patched that way, four of
                # burl's six GIFs still decoded 5 or 6 of 8 frames differently
                # from ImageMagick's composite. stb fixed both in v2.31 by
                # rewriting the loop, and raylib master vendored v2.32
                # (b37bb4e2c, 2026-11-14), after both releases. So the vendored
                # header is replaced with stb's v2.34, pinned by commit and
                # hash. A person's GIF can use any disposal, so this is done
                # here, where every GIF is decoded.
                postPatch = (old.postPatch or "") + ''
                  cp ${final.fetchurl {
                    url = "https://raw.githubusercontent.com/nothings/stb/1da9ade1e66195252114f5da497f244704a6c58d/stb_image.h";
                    hash = "sha256-38Kq3aYpX2f2d1h3c/JeW/jIrUJ+0Nt8UYUlyR5y4CA=";
                  }} src/external/stb_image.h
                  grep -q 'stb_image - v2.34' src/external/stb_image.h
                '';
              });
            })
            # #569: Crystal 1.21.0 from Paul's nixpkgs PR 563879
            # (https://github.com/NixOS/nixpkgs/pull/563879, head
            # dd950bb1ac5285600e345f5b8ea26559e28d75c0). The pinned
            # nixpkgs stops at 1.19.1, and ADR-0049 was ruled on the
            # condition that the compiler is bumped first (Paul,
            # 2026-09-25).
            #
            # `nix/crystal-pr/` holds that commit's three files,
            # byte-identical to it except two `x86_64-darwin` lines in
            # default.nix for the Intel trial (the PR's head does not
            # list that system). They are called against THIS
            # nixpkgs, so the compiler changes and the libraries it
            # links do not. The PR's head is newer than our pin, and one
            # line of its build-package.nix (CRYSTAL_WORKERS in
            # preConfigure) comes from nixpkgs master rather than from
            # the PR.
            #
            # This replaces `crystal` itself rather than adding a second
            # attribute. So everything here that names `pkgs.crystal`
            # compiles with 1.21, and that includes `shards` and
            # crystalline's `buildCrystalPackage`. Delete this overlay
            # and the directory once `inputs.nixpkgs` carries the PR.
            #
            # VERSYM: wrapped on Linux so that no executable exports every
            # symbol; nix/crystal-versym/default.nix says why (a Crystal
            # binary past 32767 symbol versions dies at load).
            (final: prev: {
              crystal = final.callPackage ./nix/crystal-versym/default.nix {
                crystal = (final.callPackage ./nix/crystal-pr/default.nix { }).crystal_1_21;
              };
            })
          ];
        };
        devShells.default = pkgs.mkShell {
          # `just` (ticket #199): this project's runbook lives in
          # ./justfile now, rather than in prose that cannot fail. It
          # goes in the default shell rather than in one of the five
          # component shells because none of them owns it — and it is
          # here at all because a runbook nobody can run is worse than
          # none. Before this, `just` was on no path this project
          # provides, so `nix shell nixpkgs#just -c just check` was the
          # only way in.
          #
          # That form still works and is still the right call for a
          # one-off. It is worth knowing which one you are in, though:
          # *this* shell exports LD_LIBRARY_PATH a few lines down, and
          # that is one of the variables that makes
          # `nix run .#update-render-golden` fail with a GLX error about
          # something else entirely. The justfile strips it in every
          # recipe that starts an Xvfb, so both entry points behave the
          # same — but that is a fix in the justfile, not a property of
          # this shell.
          packages = [ pkgs.just ];
          inputsFrom = [
            config.devShells.db
            config.devShells.backend
            config.devShells.todotxt
            config.devShells.plantuml
            config.devShells.raylib-widgets
            config.devShells.ui
            config.devShells.pglite-embed
          ];
          # inputsFrom merges package lists, not env vars, so the ui
          # shell's raylib linker paths, backend/ui's sqlite linker paths
          # (ADR-0011/0012), and pglite-embed's wasmer linker paths all
          # need restating here too.
          LIBRARY_PATH = "${pkgs.raylib}/lib:${pkgs.resvg}/lib:${pkgs.sqlite.out}/lib:${pkgs.wasmer}/lib";
          C_INCLUDE_PATH = "${pkgs.raylib}/include:${pkgs.sqlite.dev}/include:${pkgs.wasmer}/include";
          # The GL vendor path (ADR-0013) has the same restating problem:
          # the ui shell's LD_LIBRARY_PATH does not survive inputsFrom
          # either, so without this raylib fails at InitWindow in *this*
          # shell while working fine in `nix develop .#ui`. ui/gl.nix is
          # empty on darwin, leaving this as just the wasmer path there.
          LD_LIBRARY_PATH = lib.concatStringsSep ":" (
            [ "${pkgs.wasmer}/lib" ]
            ++ lib.optional (glLibPath != "") glLibPath
          );
          WASMER_DIR = pkgs.wasmer;
        };
      };
    };
}
