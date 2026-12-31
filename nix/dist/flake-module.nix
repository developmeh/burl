# `packages.x86_64-linux.burl-dist-linux`: burl for a Linux machine
# WITHOUT nix (plan 282 slice A; D1 as Paul ruled it 2026-09-26: "the
# nix build creates the distributable"). The output is a directory
# holding `burl-<VERSION>-linux-x86_64.tar.gz` and its `.sha256`, which
# `.builds/release.yml` signs and attaches to a release tag.
#
# What it is: the same burl-ui, burl-mcp and burl-backend the flake
# builds, patchelf'd to the host's `/lib64/ld-linux-x86-64.so.2`, with
# every non-glibc, non-GL library they load copied beside them and found
# through RUNPATH. GL is the host's own (`libGL.so.1` and its Mesa
# driver), which is the whole reason to do it this way rather than ship
# a GL stack: the host's driver matches the host's GPU.
#
# Measured in the scouting (note 461) to run on an Ubuntu 24.04 rootfs
# with no /nix, after five fixes beyond a plain patchelf. Each is below,
# where it is applied:
#   1. gc and hunspell rebuilt with -mtls-dialect=gnu (`tls` below);
#   2. ncurses dropped from hunspell (`--remove-needed`);
#   3. `glfwPortable`, which dlopens by soname;
#   4. raylib and GLU rewritten to the host's libGL.so.1;
#   5. `gate.sh`, which refuses the build when anything needs a glibc
#      above the floor or names /nix/store, with a positive control in
#      `checks.burl-dist-gate-control`.
#
# Layout of the tree (and of an install under a prefix; install.sh
# copies it as it stands):
#   bin/              launchers (`launcher.sh`); `burl` -> `burl-ui`
#   libexec/burl/     the four binaries (burl-router is the router window)
#   lib/burl/         their libraries -- never lib/ itself: /usr/local/lib
#                     is in Ubuntu's ld.so.conf, and after an `ldconfig`
#                     our libssl would become everyone's (note 461)
#   share/burl/fonts, share/burl/hunspell
#                     found by burl-ui relative to itself (`Bundled`)
#   share/burl/desktop/
#                     burl.desktop and burl-router.desktop (Exec still
#                     `@exec@`), burl-mime.xml and the icons, for install.sh
#                     to register per user
{ lib, ... }:
{
  perSystem = { config, pkgs, system, burlVersion, ... }:
    let
      # The glibc floor, as glibc 2.<floor>: Ubuntu 24.04, Debian 13,
      # Fedora 40, Arch, openSUSE Tumbleweed and newer. install.sh refuses
      # below it with the same number. 2.38 until 2026-10-14 (Paul), when
      # it became 2.39 (Paul, the same day): resvg, linked statically into
      # burl-ui (plan 418), brings Rust std's pidfd_spawnp and
      # pidfd_getpid, each @GLIBC_2.39. The symbols are weak, but readelf
      # -V shows the version need is not ("Flags: none"), so a 2.38
      # loader would refuse the binary. The gate refused the build.
      glibcFloorMinor = 39;

      # nixpkgs' cc-wrapper defaults x86_64 to -mtls-dialect=gnu2, and
      # binutils then stamps GLIBC_ABI_GNU2_TLS -- a glibc 2.42 marker --
      # on any library with thread-local storage. 24.04's loader refuses
      # it (measured on libgc and libhunspell). Same source, same soname,
      # the classic dialect.
      tls = d: d.overrideAttrs (o: {
        env = (o.env or { }) // {
          NIX_CFLAGS_COMPILE = toString (o.env.NIX_CFLAGS_COMPILE or "") + " -mtls-dialect=gnu";
        };
      });
      gcPortable = tls pkgs.boehmgc;
      hunspellPortable = tls pkgs.hunspell;
      # Graphviz for state and C4 fences (plan 1591 slice 4): the same
      # 15.1.0 the shard is pinned to, and stock libgvc carries the same
      # GLIBC_ABI_GNU2_TLS marker (measured 2026-12-05).
      graphvizPortable = tls pkgs.graphviz;

      # nixpkgs' glfw bakes an absolute /nix/store path into every dlopen
      # (GLX, EGL, GL, Vulkan through `env`; Wayland, xkbcommon and
      # libdecor through `postPatch`). Without either it asks for each
      # library by soname, so the host's are found. The x11.patch, which
      # only adds link lines, stays.
      glfwPortable = pkgs.glfw.overrideAttrs (o: { postPatch = ""; env = { }; });

      name = "burl-${burlVersion}-linux-x86_64";

      tree = pkgs.runCommand name {
        nativeBuildInputs = [ pkgs.patchelf pkgs.glibc.bin pkgs.binutils ];
      } ''
        set -euo pipefail
        out_lib=$out/lib/burl
        mkdir -p $out/bin $out/libexec/burl $out_lib \
          $out/share/burl/fonts $out/share/burl/hunspell $out/share/burl/desktop

        ui=${config.packages.burl-ui}/bin/.burl-ui-wrapped
        mcp=${config.packages.burl-mcp}/bin/burl-mcp
        backend=${config.packages.burl-backend}/bin/burl-backend
        # The router window (plan 1629): the same raylib program as burl-ui, so the same libraries.
        router=${config.packages.burl-ui}/bin/.burl-router-wrapped

        # The libraries this replaces must be the ones the binaries
        # resolve today; a swap of a differently configured gc would be a
        # silent behaviour change, not a portability fix.
        ldd $ui | grep -qF '${lib.getLib pkgs.boehmgc}/lib/libgc.so.1' \
          || { echo "dist: burl-ui does not link pkgs.boehmgc's libgc; refusing to swap it"; ldd $ui; exit 1; }
        ldd $ui | grep -qF '${lib.getLib pkgs.hunspell}/lib/libhunspell-' \
          || { echo "dist: burl-ui does not link pkgs.hunspell; refusing to swap it"; ldd $ui; exit 1; }

        # The glibc family is the host's (its ABI is tied to the host
        # loader) and so is the libglvnd family (the host's driver stack
        # registers with the host's glvnd).
        host_re='^(linux-vdso|ld-linux-x86-64|libc|libm|libpthread|libdl|librt|libutil|libresolv|libGL|libGLX|libOpenGL|libGLdispatch|libEGL|libGLESv1_CM|libGLESv2)\.so'
        collect() {
          ldd "$1" | awk '/=> \//{print $1, $3}' | while read -r soname path; do
            # The loader appears as a full path on the left of its own `=>`.
            soname=''${soname##*/}
            [[ $soname =~ $host_re ]] && continue
            [ -e "$out_lib/$soname" ] && continue
            cp -L "$path" "$out_lib/$soname"
            chmod u+w "$out_lib/$soname"
          done
        }
        for b in $ui $mcp $backend $router; do
          n=$(basename $b); n=''${n#.}; n=''${n%-wrapped}
          cp -L $b $out/libexec/burl/$n
          chmod u+w $out/libexec/burl/$n
          collect $b
        done
        # Fix 3: replace glfw and pick up anything it needs that nix's did not.
        install -m644 ${glfwPortable}/lib/libglfw.so.3 $out_lib/libglfw.so.3
        collect ${glfwPortable}/lib/libglfw.so.3
        # Fix 1: same soname, classic TLS dialect.
        install -m644 ${gcPortable}/lib/libgc.so.1 $out_lib/libgc.so.1
        # Every name, symlinks dereferenced: the binaries NEED the soname,
        # which nixpkgs ships as a symlink, so skipping links leaves the
        # stock (gnu2) copy `collect` put there. The gate caught exactly that.
        for l in ${lib.getLib hunspellPortable}/lib/libhunspell-*.so.*; do
          rm -f "$out_lib/$(basename "$l")"
          cp -L "$l" "$out_lib/$(basename "$l")"
          chmod 644 "$out_lib/$(basename "$l")"
        done
        h=$(ldd $ui | awk '/libhunspell/{print $1}')
        [ -n "$h" ] || { echo "dist: burl-ui NEEDS no libhunspell"; exit 1; }
        # Graphviz `dot` for state and C4 fences (plan 1591 slice 4; Paul,
        # REVIEW 2205: "Ship it in all three"). burl-ui runs the `dot`
        # beside it (`PumlDot`). Only what `dot -Tsvg` loads ships: the
        # binary and the libraries it NEEDS here, and below, after the
        # RPATH pass, its two plugins.
        gv=${graphvizPortable}
        cp -L $gv/bin/dot $out/libexec/burl/dot
        chmod u+w $out/libexec/burl/dot
        collect $gv/bin/dot

        for l in $out_lib/*; do patchelf --set-rpath '$ORIGIN' "$l"; done
        # Fix 4: every Mesa distro ships libGL.so.1, while libOpenGL.so.0
        # is a separate package a minimal Ubuntu lacks (measured). glvnd's
        # libGL.so.1 exports both the GL and the GLX entry points.
        raylib=$(cd $out_lib && ls libraylib.so.* | head -1)
        patchelf --replace-needed libOpenGL.so.0 libGL.so.1 --remove-needed libGLX.so.0 $out_lib/$raylib
        patchelf --replace-needed libOpenGL.so.0 libGL.so.1 $out_lib/libGLU.so.1
        # Fix 2: hunspell NEEDS ncursesw and uses none of its symbols
        # (measured), and ncursesw alone pulls the floor to GLIBC_2.42.
        patchelf --remove-needed libncursesw.so.6 $out_lib/$h
        rm -f $out_lib/libncursesw.so.6
        # dot's plugins: `core` writes the SVG and `dot_layout` lays it out,
        # and every SVG burl's fixtures need came out byte for byte the same
        # with only these two (measured 2026-12-05, 432 of 432). libgvc
        # looks for them in `graphviz/` beside itself. Here, not in
        # $out_lib, so the RPATH pass above never meets a directory.
        # `config8` is written by the store's dot, before any of this is
        # patched away from the store, and lists exactly these two.
        mkdir $out_lib/graphviz
        for p in core dot_layout; do
          cp -L $gv/lib/graphviz/libgvplugin_$p.so.8 $out_lib/graphviz/
        done
        chmod -R u+w $out_lib/graphviz
        GVBINDIR=$out_lib/graphviz $gv/bin/dot -c
        for p in core dot_layout; do
          grep -q "libgvplugin_$p.so.8" $out_lib/graphviz/config8 \
            || { echo "dist: dot -c wrote no $p plugin into config8"; cat $out_lib/graphviz/config8; exit 1; }
        done
        for p in $out_lib/graphviz/*.so.*; do patchelf --set-rpath '$ORIGIN/..' "$p"; done
        for b in $out/libexec/burl/*; do
          patchelf --set-interpreter /lib64/ld-linux-x86-64.so.2 \
            --set-rpath '$ORIGIN/../../lib/burl' "$b"
        done

        # Data burl-ui finds relative to itself (`Burl::UI::Bundled`).
        for f in DejaVuSans DejaVuSans-Bold DejaVuSans-Oblique DejaVuSans-BoldOblique DejaVuSansMono; do
          cp -L ${pkgs.dejavu_fonts}/share/fonts/truetype/$f.ttf $out/share/burl/fonts/
        done
        # The fallback faces, as `burlFonts` in ui/flake-module.nix copies
        # them; every file `Fonts::FALLBACKS` names must be here, or ツ and
        # ಠ draw as `?` with no error anywhere.
        cp -L ${pkgs.ipaexfont}/share/fonts/truetype/ipaexg.ttf \
              ${pkgs.noto-fonts}/share/fonts/noto/NotoSansKannada.ttf $out/share/burl/fonts/
        named=$(grep -oE '\{"[^"]+\.ttf"' ${../../ui/src/burl_ui/fonts_charset.cr} | tr -d '{"')
        [ -n "$named" ] || { echo "dist: read no file names from Fonts::FALLBACKS"; exit 1; }
        for f in $named; do
          [ -f $out/share/burl/fonts/$f ] || { echo "dist: Fonts::FALLBACKS names $f, which is not shipped"; exit 1; }
        done
        cp -L ${pkgs.hunspellDicts.en_US}/share/hunspell/en_US.aff \
              ${pkgs.hunspellDicts.en_US}/share/hunspell/en_US.dic $out/share/burl/hunspell/

        # Desktop integration, registered per user by install.sh.
        cp ${../../ui/assets/burl.desktop} $out/share/burl/desktop/burl.desktop
        cp ${../../ui/assets/burl-router.desktop} $out/share/burl/desktop/burl-router.desktop
        cp ${../../ui/assets/burl-mime.xml} $out/share/burl/desktop/burl-mime.xml
        cp -rL ${config.packages.burl-ui}/share/icons $out/share/burl/desktop/icons

        # The installer travels inside the release (Paul, 2026-10-15, plan
        # 282): install.sh copies everything under lib/burl/, so this lands
        # at PREFIX/lib/burl/install.sh, listed in the manifest beside it,
        # and --uninstall and --purge work offline from there. No release
        # uploads an installer of its own any more.
        install -m 755 ${../../install.sh} $out_lib/install.sh

        for n in burl-ui burl-mcp burl-backend burl-router; do
          substitute ${./launcher.sh} $out/bin/$n --subst-var-by bin $n
          chmod 755 $out/bin/$n
        done
        ln -s burl-ui $out/bin/burl
        echo ${burlVersion} > $out/share/burl/VERSION
        # The launcher points OPENSSL_CONF here. Empty on purpose: the
        # compiled-in /nix/store config does not exist on the host, so
        # "no config" is what burl ran with; this keeps that, without the
        # lookup.
        echo "# burl ships no OpenSSL configuration; OpenSSL's defaults apply." > $out/share/burl/openssl.cnf

        chmod -R u+w $out
        # Fix 5.
        bash ${./gate.sh} ${toString glibcFloorMinor} $out/libexec/burl $out_lib

        # The shipped dot runs from the tree alone: through a loader named
        # here, since its interpreter is now the host's, it resolves no
        # Graphviz library from the store, finds its plugins beside
        # libgvc, and draws a two-node graph.
        ld=${pkgs.glibc}/lib/ld-linux-x86-64.so.2
        if $ld --list $out/libexec/burl/dot | grep -E '/nix/store/[^ ]*-graphviz'; then
          echo "dist: the shipped dot still loads the store's Graphviz"; exit 1
        fi
        echo 'digraph g { a -> b }' | $ld $out/libexec/burl/dot -Tsvg > $TMPDIR/dot-smoke.svg \
          || { echo "dist: the shipped dot did not run"; exit 1; }
        [ "$(grep -c 'class="node"' $TMPDIR/dot-smoke.svg)" = 2 ] \
          || { echo "dist: the shipped dot drew no two-node graph"; cat $TMPDIR/dot-smoke.svg; exit 1; }
      '';

      # ---- macOS (plan 282; Paul, 2026-10-14) -------------------------
      #
      # `burl-dist-macos`: on Paul's aarch64-darwin Mac, a self-contained,
      # unsigned burl.app zipped for someone with no nix. It starts from
      # the burl.app packages.burl-ui already builds (ui/flake-module.nix,
      # Info.plist with the .burl and burl:// claims) and adds:
      #   Contents/MacOS     burl-mcp, burl-backend, install-cli, uninstall
      #   Contents/Frameworks every nix dylib, by macos/relocate.sh
      #   Contents/Resources fonts/ and hunspell/, found by burl-ui through
      #                      Burl::UI::Bundled (Contents/MacOS/../Resources)
      # and beside the app in the zip, INSTALL.txt.
      #
      # LLVM's otool and install-name-tool, not cctools': the same tools
      # run on Linux, so relocate.sh and the gate are tested there, over
      # real (synthetic) Mach-O, by checks.burl-macos-relocate. Rewriting a
      # load command invalidates a signature and arm64 macOS refuses an
      # unsigned binary, so every Mach-O is re-signed ad hoc afterwards
      # with nixpkgs' own signIfRequired. That is not Apple signing; the
      # app is still unsigned in the sense that matters to Gatekeeper.
      # The Intel Mac trial (plan 282, Paul 2026-11-20) runs this same recipe
      # on x86_64-darwin. Only the zip's name and INSTALL.txt's first line
      # change; the ad hoc signing stays, which is harmless on Intel.
      macIntel = system == "x86_64-darwin";
      macName = "burl-${burlVersion}-macos-${if macIntel then "x86_64" else "arm64"}";
      macArch = if macIntel then "Intel" else "Apple Silicon";
      llvmBin = pkgs.llvmPackages.bintools-unwrapped;
      macDist = pkgs.runCommand macName {
        nativeBuildInputs = [ llvmBin pkgs.zip ];
      } ''
        set -euo pipefail
        stage=$TMPDIR/stage
        app=$stage/burl.app
        mkdir -p $stage
        cp -R ${config.packages.burl-ui}/Applications/burl.app $app
        chmod -R u+w $app

        cp -L ${config.packages.burl-mcp}/bin/burl-mcp ${config.packages.burl-backend}/bin/burl-backend $app/Contents/MacOS/
        install -m755 ${./macos/install-cli.sh} $app/Contents/MacOS/install-cli
        install -m755 ${./macos/uninstall.sh} $app/Contents/MacOS/uninstall
        chmod u+w $app/Contents/MacOS/*

        # Graphviz `dot` for state and C4 fences (plan 1591 slice 4 (B);
        # REVIEW 2205, "Ship it in all three"). burl runs the `dot` beside
        # it (`PumlDot`). Its plugins, `core` and `dot_layout`, go in
        # Frameworks/graphviz, beside where relocate.sh puts libgvc, which
        # walks them too (it is told nothing: it walks what is placed
        # there). On Apple Silicon this is the pinned 15.1.0; the Intel app
        # takes nixpkgs-intel's 12.2.1, untested against the oracle (Paul,
        # 2026-12-05: "we ship them 12 and 15 for everyone else"). The
        # plugins' file names carry Graphviz's plugin ABI number (8 on
        # 15.1.0, 6 on 12.2.1), so they are matched, not spelled.
        gv=${pkgs.graphviz}
        cp -L $gv/bin/dot $app/Contents/MacOS/dot
        chmod u+w $app/Contents/MacOS/dot
        mkdir -p $app/Contents/Frameworks/graphviz
        for p in core dot_layout; do
          found=$(ls $gv/lib/graphviz/libgvplugin_$p.[0-9]*.dylib 2>/dev/null | head -1)
          [ -n "$found" ] || { echo "dist: graphviz ${pkgs.graphviz.version} has no $p plugin"; ls $gv/lib/graphviz; exit 1; }
          cp -L "$found" $app/Contents/Frameworks/graphviz/
        done
        chmod -R u+w $app/Contents/Frameworks/graphviz
        # dot -c writes its config (config8, or config6 on 12.2.1) for
        # exactly these two, run here while they still load from the store.
        GVBINDIR=$app/Contents/Frameworks/graphviz $gv/bin/dot -c
        ls $app/Contents/Frameworks/graphviz/config[0-9]* >/dev/null \
          || { echo "dist: dot -c wrote no config"; exit 1; }

        # The same data the Linux tree ships in share/burl, and checked
        # against Fonts::FALLBACKS the same way.
        res=$app/Contents/Resources
        mkdir -p $res/fonts $res/hunspell
        for f in DejaVuSans DejaVuSans-Bold DejaVuSans-Oblique DejaVuSans-BoldOblique DejaVuSansMono; do
          cp -L ${pkgs.dejavu_fonts}/share/fonts/truetype/$f.ttf $res/fonts/
        done
        cp -L ${pkgs.ipaexfont}/share/fonts/truetype/ipaexg.ttf \
              ${pkgs.noto-fonts}/share/fonts/noto/NotoSansKannada.ttf $res/fonts/
        named=$(grep -oE '\{"[^"]+\.ttf"' ${../../ui/src/burl_ui/fonts_charset.cr} | tr -d '{"')
        [ -n "$named" ] || { echo "dist: read no file names from Fonts::FALLBACKS"; exit 1; }
        for f in $named; do
          [ -f $res/fonts/$f ] || { echo "dist: Fonts::FALLBACKS names $f, which is not shipped"; exit 1; }
        done
        cp -L ${pkgs.hunspellDicts.en_US}/share/hunspell/en_US.aff \
              ${pkgs.hunspellDicts.en_US}/share/hunspell/en_US.dic $res/hunspell/
        chmod -R u+w $res

        # `burl router.app`, beside burl.app (ROUTER-9d; Paul: "It's a second app"): the menu bar helper as its
        # own program (Objective-C, built here with the darwin compiler), the window, the service, the script
        # that writes the launchd agents, and the same fonts, which the window finds in Contents/Resources.
        # `minos` is read from burl, which this stage builds to the same deployment target.
        minos=$(llvm-otool -l $app/Contents/MacOS/burl | awk '/minos/{print $2; exit}')
        [ -n "$minos" ] || { echo "dist: no minos in burl's LC_BUILD_VERSION"; exit 1; }
        rapp="$stage/burl router.app"
        mkdir -p "$rapp/Contents/MacOS" "$rapp/Contents/Resources"
        cp -L ${config.packages.burl-ui}/libexec/burl-router "$rapp/Contents/MacOS/burl-router"
        cp -L ${config.packages.burl-backend}/bin/burl-backend "$rapp/Contents/MacOS/"
        install -m755 ${./macos/router-agent.sh} "$rapp/Contents/MacOS/router-agent"
        chmod -R u+w "$rapp"
        cp -R $res/fonts "$rapp/Contents/Resources/"
        ${pkgs.stdenv.cc}/bin/clang -fobjc-arc -framework Cocoa -mmacosx-version-min="$minos" \
          -o "$rapp/Contents/MacOS/burl-router-helper" ${./macos/router-app/main.m}
        substitute ${./macos/router-app/Info.plist.in} "$rapp/Contents/Info.plist" \
          --subst-var-by version ${burlVersion} --subst-var-by minos "$minos"
        printf 'APPL????' > "$rapp/Contents/PkgInfo"
        chmod -R u+w "$rapp"

        for a in "$app" "$rapp"; do bash ${./macos/relocate.sh} "$a"; done

        source ${pkgs.darwin.signingUtils}
        find "$app" "$rapp" -type f | while IFS= read -r f; do
          if [ "$(head -c 4 "$f" | od -An -tx1 | tr -d ' \n')" = cffaedfe ]; then signIfRequired "$f"; fi
        done

        for a in "$app" "$rapp"; do bash ${./macos/gate.sh} "$a"; done

        # The shipped dot, relocated and signed, draws from the app alone.
        # This builder has the store's Graphviz too, so a dot that fell
        # back to its compiled-in plugin directory would draw just as well
        # here and fail on a Mac with no /nix. `dot -v` prints the plugin
        # directory it loaded from as `libdir = "<dir>"` (and names each
        # plugin by file name only): it must be the app's.
        echo 'digraph g { a -> b }' | $app/Contents/MacOS/dot -v -Tsvg > $TMPDIR/dot-smoke.svg 2> $TMPDIR/dot-smoke.err \
          || { cat $TMPDIR/dot-smoke.err; echo "dist: the shipped dot did not run"; exit 1; }
        libdir=$(sed -n 's/^libdir = "\(.*\)"$/\1/p' $TMPDIR/dot-smoke.err)
        want=$(cd $app/Contents/Frameworks/graphviz && pwd -P)
        got=$(cd "$libdir" 2>/dev/null && pwd -P || echo "$libdir")
        echo "dist: the shipped dot's plugin directory is $got"
        [ "$got" = "$want" ] \
          || { cat $TMPDIR/dot-smoke.err; echo "dist: the shipped dot loads plugins from $got, not the app's $want"; exit 1; }
        [ "$(grep -c 'class="node"' $TMPDIR/dot-smoke.svg)" = 2 ] \
          || { cat $TMPDIR/dot-smoke.svg; echo "dist: the shipped dot drew no two-node graph"; exit 1; }

        substitute ${./macos/INSTALL.txt} $stage/INSTALL.txt \
          --subst-var-by version ${burlVersion} --subst-var-by minos "$minos" \
          --subst-var-by arch "${macArch}"

        mkdir -p $out
        (cd $stage && zip -qry -X $out/${macName}.zip burl.app "burl router.app" INSTALL.txt)
        (cd $out && sha256sum ${macName}.zip > ${macName}.zip.sha256)
        cp $stage/INSTALL.txt $out/INSTALL.txt
      '';
    in
    # The top-level keys are written out, and the platform gating sits on
    # the values. flake-parts proves no `formatter` is defined by reading
    # each perSystem module's keys statically. A computed attrset here
    # (lib.recursiveUpdate over two lib.optionalAttrs) made `nix flake
    # check` fail at evaluation, on `formatter.x86_64-linux` (measured).
    # And the two halves of `checks` are joined INSIDE `checks`: `//` over
    # the outer sets is shallow, and once dropped the gate control silently
    # (measured).
    {
      packages = lib.optionalAttrs (system == "x86_64-linux") {
        burl-dist-linux = pkgs.runCommand "${name}-tarball" {
          passthru = { inherit tree glfwPortable gcPortable hunspellPortable glibcFloorMinor; };
        } ''
          mkdir -p $out
          # --mode=u+w: a tar made from the store keeps its read-only
          # directories, and an unpacked tree nobody can delete is a bad
          # first impression (note 461).
          tar --sort=name --mtime=@1 --owner=0 --group=0 --numeric-owner --mode=u+w \
            -C ${tree}/.. -czf $out/${name}.tar.gz \
            --transform 's|^[^/]*-${name}|${name}|' $(basename ${tree})
          (cd $out && sha256sum ${name}.tar.gz > ${name}.tar.gz.sha256)
        '';
      } // lib.optionalAttrs (lib.hasSuffix "-darwin" system) {
        burl-dist-macos = macDist;
        # The menu bar helper alone (ROUTER-9c), so its Objective-C compiles in seconds on the Mac builder while it
        # is being written, without a whole `burl-dist-macos`: `nix build .#burl-router-helper` through the builder.
        burl-router-helper = pkgs.runCommand "burl-router-helper" { } ''
          mkdir -p $out/bin
          ${pkgs.stdenv.cc}/bin/clang -fobjc-arc -framework Cocoa -mmacosx-version-min=11.0 -o $out/bin/burl-router-helper ${./macos/router-app/main.m}
        '';

        # `burl router.app` as a nix package (v1.77.1), for `nix run .#install-router` and
        # `.#install-macos-app` to copy into /Applications. It is the zip's second app without the zip's
        # work: nothing is relocated, because a nix install's libraries are in the store and the window and
        # the service find their fonts there. The bundle's layout is the zip's (burl-router-helper is the
        # executable; burl-router, burl-backend and router-agent beside it), since the helper and
        # router-agent.sh find their siblings by it.
        burl-router-app = pkgs.runCommand "burl-router-app-${burlVersion}" { } ''
          rapp="$out/Applications/burl router.app"
          mkdir -p "$rapp/Contents/MacOS" "$rapp/Contents/Resources"
          cp -L ${config.packages.burl-ui}/libexec/burl-router "$rapp/Contents/MacOS/burl-router"
          cp -L ${config.packages.burl-backend}/bin/burl-backend "$rapp/Contents/MacOS/"
          cp -L ${config.packages.burl-router-helper}/bin/burl-router-helper "$rapp/Contents/MacOS/"
          install -m755 ${./macos/router-agent.sh} "$rapp/Contents/MacOS/router-agent"
          substitute ${./macos/router-app/Info.plist.in} "$rapp/Contents/Info.plist" \
            --subst-var-by version ${burlVersion} --subst-var-by minos 11.0
          printf 'APPL????' > "$rapp/Contents/PkgInfo"
        '';
      };

      # `nix run .#package-macos-app [outdir]`: the one command Paul runs
      # on his Mac (2026-10-14: "creating the installer should also build
      # it and then package it ... like how the install mac app target
      # does it"). Running it builds burl-dist-macos from source, then
      # copies the zip and its .sha256 out of the read-only store into
      # outdir. Defined on every system, as install-macos-app is, so that
      # off a Mac it says why instead of being a missing attribute.
      apps.package-macos-app.program = lib.getExe (pkgs.writeShellApplication {
        name = "burl-package-macos-app";
        runtimeInputs = [ pkgs.coreutils ];
        text = (if macIntel then ''
          if [ "$(uname -s)" != Darwin ] || [ "$(uname -m)" != x86_64 ]; then
            echo "package-macos-app builds burl.app for Intel, on an Intel Mac or on an Apple Silicon Mac through Rosetta (nix run --system x86_64-darwin); this is $(uname -s) $(uname -m)." >&2
            exit 1
          fi
        '' else ''
          if [ "$(uname -s)" != Darwin ] || [ "$(uname -m)" != arm64 ]; then
            echo "package-macos-app builds burl.app for Apple Silicon, on an Apple Silicon Mac; this is $(uname -s) $(uname -m)." >&2
            exit 1
          fi
        '') + (if lib.hasSuffix "-darwin" system then ''
          dist=${config.packages.burl-dist-macos}
          out="''${1:-.}"
          mkdir -p "$out"
          cp "$dist/${macName}.zip" "$dist/${macName}.zip.sha256" "$out/"
          chmod u+w "$out/${macName}.zip" "$out/${macName}.zip.sha256"
          zip=$(cd "$out" && pwd -P)/${macName}.zip
          echo "$zip"
          echo "  sha256: $(cut -d' ' -f1 "$zip.sha256")"
          echo
          echo "Send the zip. The person receiving it:"
          echo "  1. unzips it, drags burl.app into Applications, and opens it once with right-click > Open"
          echo "     (macOS 15+: System Settings > Privacy & Security > Open Anyway; INSTALL.txt in the zip has both);"
          echo "  2. for Claude / MCP, runs: /Applications/burl.app/Contents/MacOS/install-cli"
        '' else ''
          echo "no burl-dist-macos is defined for ${system}" >&2
          exit 1
        '');
      });

      checks = lib.optionalAttrs (system == "x86_64-linux") {
        # The shippable artifact itself, gate included. `nix flake check`
        # builds checks, not packages, so until this was here a change
        # that broke the release (resvg's GLIBC_2.39, above) passed the
        # full check while burl-dist-linux could not be built (burl-fb,
        # 2026-10-14).
        burl-dist-linux = config.packages.burl-dist-linux;

        # DEVVERSION (plan 282): what each half of the version split says,
        # as flake.nix's `burlStamp` defines it. The installable packages'
        # version is VERSION, plus `+<9-hex commit>` or `+dirty` when
        # VERSION ends in -dev, and the plain builds the checks run are
        # VERSION as written, which their binaries report. The stamped
        # versions are read as strings, so this check never builds a
        # stamped binary (that is the cost the split exists to avoid).
        burl-version-stamp = pkgs.runCommand "burl-version-stamp" { } ''
          fail() { echo "burl-version-stamp: $*" >&2; exit 1; }
          file=${lib.escapeShellArg burlVersion}
          case "$file" in
            *-dev) want="^''${file//./\\.}\\+([0-9a-f]{9}|dirty)\$" ;;
            *)     want="^''${file//./\\.}\$" ;;
          esac
          for pair in \
            "burl-ui ${lib.escapeShellArg config.packages.burl-ui.version}" \
            "burl-backend ${lib.escapeShellArg config.packages.burl-backend.version}" \
            "burl-mcp ${lib.escapeShellArg config.packages.burl-mcp.version}"; do
            set -- $pair
            [[ "$2" =~ $want ]] || fail "packages.$1 is version $2, not VERSION ($file) stamped as flake.nix's burlStamp says"
          done
          for pair in \
            "burl-ui ${lib.escapeShellArg config.legacyPackages.plain-burl-ui.version}" \
            "burl-backend ${lib.escapeShellArg config.legacyPackages.plain-burl-backend.version}" \
            "burl-mcp ${lib.escapeShellArg config.legacyPackages.plain-burl-mcp.version}"; do
            set -- $pair
            [ "$2" = "$file" ] || fail "legacyPackages.plain-$1 is version $2, not VERSION as written ($file): a check would rebuild on every commit"
          done
          export HOME=$TMPDIR
          said=$(${config.legacyPackages.plain-burl-backend}/bin/burl-backend --version)
          [ "$said" = "burl-backend $file" ] || fail "plain burl-backend --version says '$said', not 'burl-backend $file'"
          said=$(${config.legacyPackages.plain-burl-mcp}/bin/burl-mcp --version)
          [ "$said" = "burl-mcp $file" ] || fail "plain burl-mcp --version says '$said', not 'burl-mcp $file'"
          for prog in burl-ui burl-router; do
            said=$(${config.legacyPackages.plain-burl-ui}/bin/$prog --version)
            [ "$said" = "$prog $file" ] || fail "plain $prog --version says '$said', not '$prog $file'"
          done
          echo "burl-version-stamp: VERSION $file; installable ${lib.escapeShellArg config.packages.burl-ui.version}; plain builds report $file" | tee $out
        '';

        # DEVVERSION (plan 282): `just release` takes -dev off in a commit of
        # its own, drops that commit again on any refusal before the tag, and
        # puts the next -dev back after. release-version-selftest.sh runs the
        # real recipe on throwaway repositories with the gates stubbed, and
        # says what each example proves. Paul runs `just release`; this is
        # how it is tested without him.
        #
        # Two controls, each a copy with one protection removed, run over
        # the SAME examples. undo with its three guards gone must fail the
        # three examples where undo has to refuse, which proves the reset
        # cannot reach past the release commit unnoticed; the recipe with no
        # EXIT trap must fail the three gate refusals, which proves a
        # refused release leaves master as it was. Each must still pass the
        # happy path, so a red control means the protection and not the
        # fixture.
        burl-release-version-selftest = pkgs.runCommand "burl-release-version-selftest" {
          nativeBuildInputs = [ pkgs.git pkgs.just pkgs.perl pkgs.gnused pkgs.gawk ];
        } ''
          set -euo pipefail
          export HOME=$TMPDIR
          fail() { echo "burl-release-version-selftest: $*" >&2; exit 1; }
          bash ${./release-version-selftest.sh} ${../../justfile} ${./release-version.sh} ${./release-cache.sh} ${./release-cache.installables} > real.log 2>&1 \
            || { cat real.log; fail "red against the real recipe and release-version.sh"; }
          cat real.log

          perl -0pe 's/\n    \[ "\$head" = "\$sha" \] \|\| die[^\n]*//; s/\n    \[ "\$changed" = "VERSION" \] \|\| die[^\n]*//; s/(\n  undo\)(?:\n(?!  next\)).*)*?)\n    clean_or_die "\$W"/$1/' \
            ${./release-version.sh} > unguarded.sh
          [ "$(grep -c 'leaving it alone\|clean_or_die "\$W"' unguarded.sh)" = 2 ] || fail "the unguarded copy did not lose exactly undo's three guards"
          rc=0; bash ${./release-version-selftest.sh} ${../../justfile} unguarded.sh ${./release-cache.sh} ${./release-cache.installables} > unguarded.log 2>&1 || rc=$?
          tail -n 1 unguarded.log
          [ "$rc" -ne 0 ] || fail "the selftest passed an undo with no guards, so it cannot see a reset past the release commit"
          for line in \
            'FAIL  undo after another commit landed on the release commit' \
            'FAIL  undo of a commit that changed more than VERSION' \
            'FAIL  undo with uncommitted work in the tree' \
            'PASS  undo of the release commit alone' \
            'PASS  1.82.0-dev released as 1.82.0'; do
            grep -qF "$line" unguarded.log || { cat unguarded.log; fail "the unguarded control lacks: $line"; }
          done

          grep -v '^    trap drop_release_commit EXIT$' ${../../justfile} > notrap.justfile
          ! cmp -s ${../../justfile} notrap.justfile || fail "the recipe has no 'trap drop_release_commit EXIT' line to remove"
          rc=0; bash ${./release-version-selftest.sh} notrap.justfile ${./release-version.sh} ${./release-cache.sh} ${./release-cache.installables} > notrap.log 2>&1 || rc=$?
          tail -n 1 notrap.log
          [ "$rc" -ne 0 ] || fail "the selftest passed a recipe that never drops its release commit"
          for line in \
            'FAIL  the ratchet gate refuses after the release commit' \
            'FAIL  the cachix gate refuses after the release commit' \
            'FAIL  the darwin gate refuses after the release commit' \
            'PASS  1.82.0-dev released as 1.82.0'; do
            grep -qF "$line" notrap.log || { cat notrap.log; fail "the no-trap control lacks: $line"; }
          done
          echo "burl-release-version-selftest: real recipe green; undo without guards and the recipe without its trap both caught" | tee $out
        '';

        # LINUXCACHE (plan 282): a release pushes the Linux Nix packages
        # (default, burl-mcp) to burl.cachix.org beside the tag build's two
        # paths, from one list both pushes read. release-cache-selftest.sh says
        # what each example proves. The control is the same selftest over a
        # list with default dropped: it must fail the examples that name
        # default and still pass the ones that do not depend on it, so a red
        # control means the list and not the fixture.
        burl-release-cache-selftest = pkgs.runCommand "burl-release-cache-selftest" {
          nativeBuildInputs = [ pkgs.git pkgs.just pkgs.gnused pkgs.gawk ];
        } ''
          set -euo pipefail
          export HOME=$TMPDIR
          fail() { echo "burl-release-cache-selftest: $*" >&2; exit 1; }
          bash ${./release-cache-selftest.sh} ${../../justfile} ${../../.builds/release.yml} \
            ${./release-cache.sh} ${./release-cache.installables} ${./release-version.sh} > real.log 2>&1 \
            || { cat real.log; fail "red against the real recipe, release.yml and list"; }
          cat real.log

          grep -vxF '.#packages.x86_64-linux.default' ${./release-cache.installables} > nodefault.installables
          [ "$(grep -c . nodefault.installables)" = "$(( $(grep -c . ${./release-cache.installables}) - 1 ))" ] \
            || fail "the control list did not lose exactly the default line"
          rc=0; bash ${./release-cache-selftest.sh} ${../../justfile} ${../../.builds/release.yml} \
            ${./release-cache.sh} nodefault.installables ${./release-version.sh} > nodefault.log 2>&1 || rc=$?
          tail -n 1 nodefault.log
          [ "$rc" -ne 0 ] || fail "the selftest passed a list without default, so it cannot see the Linux packages dropped"
          for line in \
            'FAIL  the list names .#packages.x86_64-linux.default' \
            'FAIL  the list names 4 installables and no others' \
            'PASS  just release takes its paths from release-cache.sh' \
            'PASS  release-cache.sh refuses an empty list'; do
            grep -qF "$line" nodefault.log || { cat nodefault.log; fail "the no-default control lacks: $line"; }
          done
          echo "burl-release-cache-selftest: real list green; a list without default caught" | tee $out
        '';

        # The burl package carries bin/burl-backend (Paul, 2026-12-04), as a link into packages.burl-backend.
        # A home-manager config that lists default, burl-mcp and burl-backend in home.packages (Paul's own
        # does) gets one buildEnv over all three, which fails on two different files at one path. This builds
        # that buildEnv and runs what it links. The control is a buildEnv over burl and a burl-backend that
        # differs: it must fail with a collision, or the positive arm proves nothing.
        burl-package-overlap = let
          ui = config.legacyPackages.plain-burl-ui;
          be = config.legacyPackages.plain-burl-backend;
          home = pkgs.buildEnv { name = "burl-package-overlap-home"; paths = [ ui config.legacyPackages.plain-burl-mcp be ]; };
          impostor = pkgs.runCommand "burl-package-overlap-impostor" { } ''
            mkdir -p $out/bin; printf '#!/bin/sh\necho impostor\n' > $out/bin/burl-backend; chmod 755 $out/bin/burl-backend
          '';
          clash = pkgs.testers.testBuildFailure (pkgs.buildEnv { name = "burl-package-overlap-clash"; paths = [ ui impostor ]; });
        in pkgs.runCommand "burl-package-overlap" { } ''
          set -euo pipefail
          fail() { echo "FAIL: $*"; exit 1; }
          echo "burl's bin/: $(ls ${ui}/bin | tr '\n' ' ')"
          for n in burl burl-ui burl-router burl-register-desktop burl-backend; do
            [ -x ${ui}/bin/$n ] || fail "the burl package has no bin/$n"
          done
          man=$(ls ${ui}/share/man/man1/burl-backend.1* 2>/dev/null | head -1 || true)
          [ -n "$man" ] && [ -e "$man" ] || fail "the burl package has no burl-backend man page that resolves: $(ls -l ${ui}/share/man/man1)"
          for n in burl burl-ui burl-router burl-register-desktop burl-backend burl-mcp; do
            [ -x ${home}/bin/$n ] || fail "the home.packages buildEnv has no bin/$n"
          done
          [ "$(readlink -f ${home}/bin/burl-backend)" = "$(readlink -f ${be}/bin/burl-backend)" ] \
            || fail "bin/burl-backend in the buildEnv is $(readlink -f ${home}/bin/burl-backend), not packages.burl-backend's"
          v=$(${home}/bin/burl-backend --version) || fail "burl-backend --version exited $?"
          echo "home.packages [default burl-mcp burl-backend]: one buildEnv, no collision; burl-backend --version: $v"
          grep -Eq 'conflicting subpath|collision between' ${clash}/testBuildFailure.log \
            || { cat ${clash}/testBuildFailure.log; fail "the control buildEnv failed without a collision"; }
          echo "control: a differing bin/burl-backend collides ($(grep -Eo '(conflicting subpath|collision between).*' ${clash}/testBuildFailure.log | head -1))"
          touch $out
        '';

        # What the tarball holds, by program (plan 1629, ROUTER-9). The tree's loop over the programs was
        # written for burl-ui, burl-mcp and burl-backend (2026-10-14) and so left out burl-router, the router
        # window, which came later: a Linux user without Nix had a router service and no window for it. Each
        # program must have its launcher and a patched binary, and the window's launcher must make the same
        # display checks burl-ui's does, since both open a GLFW window. The launcher answers a Wayland-only
        # session before it runs anything, so no window is opened here.
        burl-dist-linux-programs = pkgs.runCommand "burl-dist-linux-programs" {
          nativeBuildInputs = [ pkgs.patchelf pkgs.desktop-file-utils ];
        } ''
          # +e: the launcher's exit status is the thing read.
          set +e -uo pipefail
          tree=${config.packages.burl-dist-linux.passthru.tree}
          # The router window's desktop entry (v1.77.1): install.sh registers it beside burl's, so the window
          # shows in the launcher. It must be in the tree with its Exec still `@exec@` for install.sh to fill
          # in, name burl's icon, and be valid once filled in.
          d=$tree/share/burl/desktop/burl-router.desktop
          [ -f "$d" ] || { echo "programs: the tarball has no share/burl/desktop/burl-router.desktop"; exit 1; }
          grep -qx 'Exec=@exec@' "$d" && grep -qx 'Name=burl router' "$d" && grep -qx 'Icon=burl' "$d" \
            || { echo "programs: burl-router.desktop is not Exec=@exec@, Name=burl router, Icon=burl: $(cat "$d")"; exit 1; }
          sed "s|@exec@|$tree/bin/burl-router|" "$d" > filled.desktop
          desktop-file-validate filled.desktop || { echo "programs: desktop-file-validate rejects the router's entry"; exit 1; }
          for n in burl-ui burl-mcp burl-backend burl-router; do
            [ -x "$tree/bin/$n" ] || { echo "programs: the tarball has no launcher bin/$n"; exit 1; }
            [ -x "$tree/libexec/burl/$n" ] || { echo "programs: the tarball has no libexec/burl/$n"; exit 1; }
            [ "$(patchelf --print-interpreter "$tree/libexec/burl/$n")" = /lib64/ld-linux-x86-64.so.2 ] \
              || { echo "programs: $n does not run on the host loader"; exit 1; }
          done
          # The display checks: a Wayland session with no XWayland is told so, by the launcher, for both windows.
          for n in burl-ui burl-router; do
            said=$(env -i PATH=${pkgs.coreutils}/bin:${pkgs.gnugrep}/bin WAYLAND_DISPLAY=wayland-0 BURL_SKIP_GL_CHECK=1 HOME=$TMPDIR "$tree/bin/$n" 2>&1)
            rc=$?
            [ "$rc" -eq 1 ] && echo "$said" | grep -q "needs X11 or XWayland" \
              || { echo "programs: $n did not stop a Wayland-only session (exit $rc): $said"; exit 1; }
          done
          touch $out
        '';

        # The gate's positive control: over the STOCK libgc (gnu2 TLS) and
        # an unpatched burl-mcp (a /nix/store interpreter and RUNPATH), it
        # must refuse and name both. And with readelf missing it must
        # refuse rather than pass, which is how its first version failed.
        burl-dist-gate-control = pkgs.runCommand "burl-dist-gate-control" {
          nativeBuildInputs = [ pkgs.binutils pkgs.stdenv.cc ];
        } ''
          # +e: stdenv runs builders under -e, and this script exists to
          # read non-zero exits rather than die on them.
          set +e -uo pipefail
          mkdir -p stock
          cp -L ${lib.getLib pkgs.boehmgc}/lib/libgc.so.1 ${config.legacyPackages.plain-burl-mcp}/bin/burl-mcp stock/
          # ncursesw needs GLIBC_2.42 (measured): the plain version arm.
          cp -L ${lib.getLib pkgs.ncurses}/lib/libncursesw.so.6 stock/

          bash ${./gate.sh} ${toString glibcFloorMinor} stock > log 2>&1
          rc=$?
          cat log
          [ "$rc" -eq 1 ] || { echo "control: expected exit 1 from the stock libs, got $rc"; exit 1; }
          grep -q 'libgc.so.1: needs GLIBC_ABI_GNU2_TLS' log || { echo "control: GNU2_TLS on libgc not named"; exit 1; }
          grep -q 'burl-mcp: /nix/store in .*interpreter' log || { echo "control: burl-mcp's interpreter not named"; exit 1; }
          grep -q 'burl-mcp: /nix/store in .*RUNPATH' log || { echo "control: burl-mcp's RUNPATH not named"; exit 1; }
          grep -q 'libncursesw.so.6: needs GLIBC_2.42 (floor is GLIBC_2.${toString glibcFloorMinor})' log \
            || { echo "control: ncursesw's GLIBC_2.42 not named"; exit 1; }

          PATH=${pkgs.coreutils}/bin:${pkgs.findutils}/bin:${pkgs.gnugrep}/bin:${pkgs.gnused}/bin \
            ${pkgs.bash}/bin/bash ${./gate.sh} ${toString glibcFloorMinor} stock > log2 2>&1
          rc=$?
          cat log2
          [ "$rc" -eq 2 ] && grep -q 'readelf is not on PATH' log2 \
            || { echo "control: a missing readelf did not refuse (exit $rc)"; exit 1; }

          mkdir -p empty
          bash ${./gate.sh} ${toString glibcFloorMinor} empty > log3 2>&1
          rc=$?
          [ "$rc" -eq 2 ] && grep -q 'no ELF files' log3 \
            || { echo "control: an empty tree did not refuse (exit $rc)"; exit 1; }

          # A library that is a symlink out of the tree, to ncursesw
          # (GLIBC_2.42), beside an object file that passes: the gate read
          # files only, so it passed this tree (burl-3a, measured).
          mkdir -p linked
          echo 'int burl_x;' > x.c && cc -c x.c -o linked/x.o || { echo "control: could not build the passing object"; exit 1; }
          ln -s ${lib.getLib pkgs.ncurses}/lib/libncursesw.so.6 linked/libncursesw.so.6
          bash ${./gate.sh} ${toString glibcFloorMinor} linked > log4 2>&1
          rc=$?
          cat log4
          [ "$rc" -eq 1 ] && grep -q 'in 1 ELF file(s)' log4 && grep -q 'linked/libncursesw.so.6: a symlink to /nix/store/.*, outside the tree' log4 \
            || { echo "control: a symlink out of the tree was not refused (exit $rc)"; exit 1; }

          echo "gate control: refused the stock libs (GNU2_TLS, GLIBC_2.42, interpreter, RUNPATH), a missing readelf, an empty tree, and a symlink out of the tree" > $out
        '';
      } // lib.optionalAttrs (lib.hasSuffix "-linux" system) {
        # The macOS distributable's logic, tested where it is developed
        # (there is no Mac here; Paul's run is the runtime AC). Synthetic
        # arm64 Mach-O, built with clang and ld64.lld against a stub
        # libSystem: an executable that loads one library by an absolute
        # store path and one by @rpath through a store LC_RPATH, the
        # second loading the first. Then:
        #   - gate.sh refuses the unrelocated app, naming the store load
        #     and the LC_RPATH (its positive control), and refuses with
        #     otool missing and with no Mach-O at all;
        #   - relocate.sh copies both libraries, rewrites every reference
        #     to @executable_path/../Frameworks, leaves libSystem alone,
        #     drops the store rpath, and the gate then passes;
        #   - relocate.sh refuses two different libraries of one name;
        #   - an Apple-style libiconv, which re-exports libcharset, is left
        #     to /usr/lib and not copied, and with that switched off is
        #     refused by name rather than by llvm-install-name-tool;
        #   - the gate refuses fat and fat64 files, and sees a weak load;
        #   - a store library's @loader_path neighbour is copied too, and
        #     the gate refuses an app where it was not;
        #   - install-cli and uninstall (run by dash, through a pty for
        #     --purge) touch only links into this app, install-cli moves
        #     links only from an app whose bundle id is burl's, both refuse
        #     a foreign file, uninstall moves the app to ~/.Trash, and
        #     every notebook stays, by any spelling.
        # The macOS router's "Start at login" (plan 1629, ROUTER-9b): the two launchd agents router-agent.sh
        # writes and asks launchctl to load, against a stub launchctl and a fake HOME, on Linux. What the Mac
        # does with them is ROUTER-9e's.
        burl-router-mac-agent = pkgs.runCommand "burl-router-mac-agent" {
          nativeBuildInputs = [ pkgs.libxml2 pkgs.gnused ];
        } ''
          set -euo pipefail
          bash ${./macos/router-agent-selftest.sh} ${./macos/router-agent.sh} | tee log
          # The zip's INSTALL.txt says only what has been seen on a Mac (v1.77.1). It once said the menu bar
          # icon "shows how many notebooks it is serving", which nobody had checked, so no sentence about
          # the icon's count is allowed back until one has been.
          if grep -qiE 'how many notebooks|shows how many|count of notebooks' ${./macos/INSTALL.txt}; then
            echo "INSTALL.txt makes a claim about the menu bar icon's count: $(grep -niE 'how many notebooks|shows how many|count of notebooks' ${./macos/INSTALL.txt})"
            exit 1
          fi
          grep -q 'burl router.app' ${./macos/INSTALL.txt} || { echo "INSTALL.txt no longer describes burl router.app"; exit 1; }
          mkdir -p $out
          tail -n 1 log > $out/result
        '';

        burl-macos-relocate = pkgs.runCommand "burl-macos-relocate" {
          nativeBuildInputs = [ pkgs.llvmPackages.clang-unwrapped pkgs.lld llvmBin pkgs.dash pkgs.util-linux ];
        } ''
          set -euo pipefail
          export LC_ALL=C
          st=$TMPDIR/nix/store
          export STORE_DIR=$st
          mkdir -p $st/aaaa-b/lib $st/bbbb-a/lib $st/cccc-b2/lib
          T="--target=arm64-apple-macos11 -nostdlib -fuse-ld=lld -Wl,-platform_version,macos,11.0,11.0"
          echo 'void stub_binder(void) __asm__("dyld_stub_binder"); void stub_binder(void){}' > sys.c
          clang $T -shared -Wl,-install_name,/usr/lib/libSystem.B.dylib -o libSystem.B.dylib sys.c
          T="$T $PWD/libSystem.B.dylib"
          echo 'int b(void){return 2;}' > b.c
          echo 'int b(void); int a(void){return b()+1;}' > a.c
          echo 'int a(void); int b(void); int main(void){return a()+b();}' > m.c
          echo 'int b(void); int main(void){return b();}' > m2.c
          clang $T -shared -Wl,-install_name,$st/aaaa-b/lib/libb.dylib -o $st/aaaa-b/lib/libb.dylib b.c
          clang $T -shared -Wl,-install_name,$st/cccc-b2/lib/libb.dylib -o $st/cccc-b2/lib/libb.dylib b.c
          clang $T -shared -Wl,-install_name,@rpath/liba.dylib -o $st/bbbb-a/lib/liba.dylib a.c $st/aaaa-b/lib/libb.dylib
          clang $T -Wl,-e,_main -o exe m.c $st/bbbb-a/lib/liba.dylib $st/aaaa-b/lib/libb.dylib -Wl,-rpath,$st/bbbb-a/lib
          clang $T -Wl,-e,_main -o exe2 m2.c $st/cccc-b2/lib/libb.dylib

          mkapp() { rm -rf "$1"; mkdir -p "$1/Contents/MacOS" "$1/Contents/Resources"; cp exe "$1/Contents/MacOS/burl"; cp exe "$1/Contents/MacOS/burl-mcp"; }
          fail() { echo "FAIL: $*"; exit 1; }

          mkapp burl.app
          rc=0; bash ${./macos/gate.sh} burl.app 2> gate.err || rc=$?
          cat gate.err
          [ $rc = 1 ] || fail "gate passed an unrelocated app (exit $rc)"
          grep -q "Contents/MacOS/burl: loads $st/aaaa-b/lib/libb.dylib" gate.err || fail "gate did not name the store load"
          grep -q "Contents/MacOS/burl: LC_RPATH $st/bbbb-a/lib" gate.err || fail "gate did not name the store rpath"

          bash ${./macos/relocate.sh} burl.app
          bash ${./macos/gate.sh} burl.app
          [ "$(ls burl.app/Contents/Frameworks | tr '\n' ' ')" = "liba.dylib libb.dylib " ] || fail "Frameworks holds $(ls burl.app/Contents/Frameworks)"
          llvm-otool -L burl.app/Contents/MacOS/burl | sed -n '2,$p' | sed -E 's/^[[:space:]]+//; s/ \(compat.*//' > loads
          printf '%s\n' /usr/lib/libSystem.B.dylib @executable_path/../Frameworks/liba.dylib @executable_path/../Frameworks/libb.dylib | diff - loads \
            || fail "burl's loads are not libSystem plus the two Frameworks libraries"
          [ "$(llvm-otool -D burl.app/Contents/Frameworks/liba.dylib | sed -n 2p)" = @executable_path/../Frameworks/liba.dylib ] || fail "liba's id was not rewritten"
          ! llvm-otool -l burl.app/Contents/MacOS/burl | grep -q LC_RPATH || fail "the store rpath is still there"

          rc=0; PATH=${pkgs.coreutils}/bin:${pkgs.findutils}/bin:${pkgs.gnugrep}/bin:${pkgs.gnused}/bin \
            ${pkgs.bash}/bin/bash ${./macos/gate.sh} burl.app 2> e || rc=$?
          [ $rc = 2 ] && grep -q 'not on PATH' e || fail "gate with no otool: exit $rc"
          mkdir -p empty.app; rc=0; bash ${./macos/gate.sh} empty.app 2> e || rc=$?
          [ $rc = 2 ] && grep -q 'no Mach-O' e || fail "gate on an app with no Mach-O: exit $rc"

          # A universal (fat) binary is refused, not skipped: llvm-lipo
          # wraps the relocated arm64 executable in a one-slice fat file.
          cp -R burl.app fat.app; llvm-lipo -create burl.app/Contents/MacOS/burl -output fat.app/Contents/MacOS/burl-backend
          rc=0; bash ${./macos/gate.sh} fat.app 2> e || rc=$?
          [ $rc = 1 ] && grep -q 'Contents/MacOS/burl-backend: a Mach-O this gate does not inspect' e || { cat e; fail "gate skipped a fat binary (exit $rc)"; }
          # And fat64 (cafebabf), over an UNRELOCATED executable, which the
          # gate skipped as not Mach-O and passed (burl-3a, measured).
          cp -R burl.app fat64.app
          llvm-lipo -create exe -output fat64.app/Contents/MacOS/burl-mcp -fat64
          [ "$(head -c 4 fat64.app/Contents/MacOS/burl-mcp | od -An -tx1 | tr -d ' \n')" = cafebabf ] || fail "llvm-lipo -fat64 did not make a fat64 file"
          rc=0; bash ${./macos/gate.sh} fat64.app 2> e || rc=$?
          [ $rc = 1 ] && grep -q 'Contents/MacOS/burl-mcp: a Mach-O this gate does not inspect' e || { cat e; fail "gate skipped a fat64 binary (exit $rc)"; }

          # A weak load of a store library is seen, and relocated, like a strong one.
          clang $T -Wl,-e,_main -o exe3 m2.c -Wl,-weak_library,$st/aaaa-b/lib/libb.dylib
          mkapp weak.app; cp exe3 weak.app/Contents/MacOS/burl-mcp
          rc=0; bash ${./macos/gate.sh} weak.app 2> e || rc=$?
          [ $rc = 1 ] && grep -q "Contents/MacOS/burl-mcp: loads $st/aaaa-b/lib/libb.dylib" e || { cat e; fail "gate did not see a weak store load (exit $rc)"; }
          bash ${./macos/relocate.sh} weak.app
          bash ${./macos/gate.sh} weak.app

          # @loader_path (burl-3a's fixture): a store libc2 loads
          # @loader_path/libd.dylib, which sits beside it in the store.
          # relocate.sh skipped that reference, so libd was never copied, and
          # the gate -- which looked only for store paths -- passed the app.
          mkdir -p $st/eeee-c2/lib
          echo 'int d(void){return 4;}' > d.c
          echo 'int d(void); int c2(void){return d();}' > c2.c
          echo 'int c2(void); int main(void){return c2();}' > m4.c
          clang $T -shared -Wl,-install_name,@loader_path/libd.dylib -o $st/eeee-c2/lib/libd.dylib d.c
          clang $T -shared -Wl,-install_name,$st/eeee-c2/lib/libc2.dylib -o $st/eeee-c2/lib/libc2.dylib c2.c $st/eeee-c2/lib/libd.dylib
          clang $T -Wl,-e,_main -o exe4 m4.c $st/eeee-c2/lib/libc2.dylib
          llvm-otool -L $st/eeee-c2/lib/libc2.dylib | grep -q '@loader_path/libd.dylib' || fail "the fixture's libc2 does not load @loader_path/libd.dylib"
          mkapp loader.app; cp exe4 loader.app/Contents/MacOS/burl; cp exe4 loader.app/Contents/MacOS/burl-mcp
          bash ${./macos/relocate.sh} loader.app
          bash ${./macos/gate.sh} loader.app
          [ "$(ls loader.app/Contents/Frameworks | tr '\n' ' ')" = "libc2.dylib libd.dylib " ] || fail "loader.app's Frameworks holds $(ls loader.app/Contents/Frameworks)"
          llvm-otool -L loader.app/Contents/Frameworks/libc2.dylib | grep -q '@executable_path/../Frameworks/libd.dylib' || fail "libc2's @loader_path load was not rewritten"
          # What the old relocate.sh left: libc2 copied and renamed, its
          # @loader_path load untouched, libd absent. The gate must refuse it.
          mkapp unloaded.app; cp exe4 unloaded.app/Contents/MacOS/burl; cp exe4 unloaded.app/Contents/MacOS/burl-mcp
          mkdir -p unloaded.app/Contents/Frameworks; cp $st/eeee-c2/lib/libc2.dylib unloaded.app/Contents/Frameworks/; chmod u+w unloaded.app/Contents/Frameworks/libc2.dylib
          llvm-install-name-tool -id @executable_path/../Frameworks/libc2.dylib unloaded.app/Contents/Frameworks/libc2.dylib
          for x in burl burl-mcp; do llvm-install-name-tool -change $st/eeee-c2/lib/libc2.dylib @executable_path/../Frameworks/libc2.dylib unloaded.app/Contents/MacOS/$x; done
          rc=0; bash ${./macos/gate.sh} unloaded.app 2> e || rc=$?
          [ $rc = 1 ] && grep -q 'Contents/Frameworks/libc2.dylib: loads @loader_path/libd.dylib, which is not in the app' e || { cat e; fail "gate passed a library whose @loader_path load is missing (exit $rc)"; }
          [ "$(grep -c '^  ' e)" = 1 ] || { cat e; fail "gate refused unloaded.app for more than the missing libd"; }

          mkapp clash.app; cp exe2 clash.app/Contents/MacOS/burl-mcp
          rc=0; bash ${./macos/relocate.sh} clash.app 2> e || rc=$?
          [ $rc = 1 ] && grep -q 'two libraries named libb.dylib' e || { cat e; fail "relocate did not refuse two libb.dylib (exit $rc)"; }

          # A plugin the caller placed in Contents/Frameworks (plan 1591
          # slice 4: Graphviz's, which dot opens at run time and no load
          # command names). It loads a store library and carries a store
          # id. The gate refuses it as placed; relocate.sh walks it,
          # copies what it loads, and renames it to where it sits.
          P=$st/hhhh-plug/lib
          mkdir -p $P
          echo 'int b(void); int plug(void){return b();}' > plug.c
          clang $T -shared -Wl,-install_name,$P/libplug.dylib -o $P/libplug.dylib plug.c $st/aaaa-b/lib/libb.dylib
          mkapp plug.app
          mkdir -p plug.app/Contents/Frameworks/graphviz
          cp $P/libplug.dylib plug.app/Contents/Frameworks/graphviz/; chmod u+w plug.app/Contents/Frameworks/graphviz/libplug.dylib
          rc=0; bash ${./macos/gate.sh} plug.app 2> e || rc=$?
          [ $rc = 1 ] && grep -q "Contents/Frameworks/graphviz/libplug.dylib: loads $st/aaaa-b/lib/libb.dylib" e \
            || { cat e; fail "gate passed a placed plugin that loads the store (exit $rc)"; }
          bash ${./macos/relocate.sh} plug.app
          bash ${./macos/gate.sh} plug.app
          [ "$(llvm-otool -D plug.app/Contents/Frameworks/graphviz/libplug.dylib | sed -n 2p)" = @executable_path/../Frameworks/graphviz/libplug.dylib ] \
            || fail "the placed plugin was not renamed to its place"
          llvm-otool -L plug.app/Contents/Frameworks/graphviz/libplug.dylib | grep -q '@executable_path/../Frameworks/libb.dylib' \
            || fail "the placed plugin's store load was not rewritten"
          [ -f plug.app/Contents/Frameworks/libb.dylib ] || fail "what the placed plugin loads was not copied"

          # Apple's libiconv, as nixpkgs ships it on darwin (Paul's first
          # package-macos-app run, 2026-10-15): libiconv.2.dylib re-exports
          # libcharset.1.dylib, llvm-install-name-tool refuses any file with
          # that load command, and libxml2 loads libiconv too. relocate.sh
          # points both references at /usr/lib and copies only libxml2.
          I=$st/ffff-libiconv/lib X=$st/gggg-libxml2/lib
          mkdir -p $I $X
          echo 'int charset_x(void){return 5;}' > cs.c
          echo 'int iconv_x(void){return 6;}' > iv.c
          echo 'int iconv_x(void); int xml_x(void){return iconv_x();}' > xm.c
          echo 'int xml_x(void); int iconv_x(void); int charset_x(void); int main(void){return xml_x()+iconv_x()+charset_x();}' > m5.c
          clang $T -shared -Wl,-install_name,$I/libcharset.1.dylib -o $I/libcharset.1.dylib cs.c
          clang $T -shared -Wl,-install_name,$I/libiconv.2.dylib -o $I/libiconv.2.dylib iv.c -Wl,-reexport_library,$I/libcharset.1.dylib
          clang $T -shared -Wl,-install_name,$X/libxml2.16.dylib -o $X/libxml2.16.dylib xm.c $I/libiconv.2.dylib
          clang $T -Wl,-e,_main -o exe5 m5.c $X/libxml2.16.dylib $I/libiconv.2.dylib
          llvm-otool -l $I/libiconv.2.dylib | grep -q 'cmd LC_REEXPORT_DYLIB' || fail "the fixture's libiconv carries no LC_REEXPORT_DYLIB"
          cp $I/libiconv.2.dylib int-probe.dylib; chmod u+w int-probe.dylib
          rc=0; llvm-install-name-tool -id x int-probe.dylib 2> e || rc=$?
          [ $rc != 0 ] && grep -q 'unsupported load command (cmd=0x8000001f)' e \
            || { cat e; fail "llvm-install-name-tool rewrote a re-exporting library (exit $rc): Paul's failure no longer reproduces here, so revisit SYSTEM_DYLIBS"; }
          mkapp iconv.app; cp exe5 iconv.app/Contents/MacOS/burl; cp exe5 iconv.app/Contents/MacOS/burl-mcp
          # Not left to the system, it is refused by name before llvm's
          # opaque error.
          cp -R iconv.app iconv-copied.app
          rc=0; SYSTEM_DYLIBS= bash ${./macos/relocate.sh} iconv-copied.app 2> e || rc=$?
          [ $rc = 1 ] && grep -q "libiconv.2.dylib ($I/libiconv.2.dylib) re-exports a library (LC_REEXPORT_DYLIB)" e \
            || { cat e; fail "relocate did not refuse to copy a re-exporting libiconv (exit $rc)"; }
          bash ${./macos/relocate.sh} iconv.app > out
          cat out; grep -q 'left to the system: libiconv.2.dylib$' out || fail "relocate did not report libiconv as left to the system"
          bash ${./macos/gate.sh} iconv.app
          [ "$(ls iconv.app/Contents/Frameworks | tr '\n' ' ')" = "libxml2.16.dylib " ] || fail "iconv.app's Frameworks holds $(ls iconv.app/Contents/Frameworks)"
          for x in MacOS/burl MacOS/burl-mcp Frameworks/libxml2.16.dylib; do
            llvm-otool -L iconv.app/Contents/$x | grep -q '^[[:space:]]*/usr/lib/libiconv.2.dylib ' || fail "$x does not load /usr/lib/libiconv.2.dylib"
          done

          # --- the scripts shipped in the app, run by dash -------------------
          export HOME=$TMPDIR/home
          scripted() { # scripted APP [BUNDLE-ID]: an app whose binaries are shell stubs, so they run here
            rm -rf "$1"; mkdir -p "$1/Contents/MacOS"
            for n in burl-mcp burl-backend; do printf '#!/bin/sh\necho "%s $*" >> "$HOME/stub-calls"\necho "%s 9.9.9"\n' $n $n > "$1/Contents/MacOS/$n"; chmod 755 "$1/Contents/MacOS/$n"; done
            cp ${./macos/install-cli.sh} "$1/Contents/MacOS/install-cli"; cp ${./macos/uninstall.sh} "$1/Contents/MacOS/uninstall"
            # burl's own Info.plist, so a renamed burl.app is recognised only if
            # install-cli reads the real file's id and it is the one it expects;
            # another vendor's, laid out the same way, with BUNDLE-ID.
            if [ -z "''${2:-}" ]; then cp ${../../ui/assets/Info.plist} "$1/Contents/Info.plist"
            else printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0">\n<dict>\n  <key>CFBundleName</key>\n  <string>x</string>\n  <key>CFBundleIdentifier</key>\n  <string>%s</string>\n</dict>\n</plist>\n' "$2" > "$1/Contents/Info.plist"; fi
          }
          mkdir -p "$HOME" apps bin other other2 other3
          scripted apps/burl.app
          dash apps/burl.app/Contents/MacOS/install-cli $TMPDIR/bin
          [ "$(readlink bin/burl-mcp)" = "$TMPDIR/apps/burl.app/Contents/MacOS/burl-mcp" ] || fail "install-cli link: $(readlink bin/burl-mcp)"
          dash apps/burl.app/Contents/MacOS/install-cli $TMPDIR/bin > /dev/null || fail "install-cli did not replace its own links"
          # A renamed copy of burl (same bundle id) takes the links over, and back.
          scripted "apps/burl 2.app"
          dash "apps/burl 2.app/Contents/MacOS/install-cli" $TMPDIR/bin > /dev/null || fail "install-cli refused links into a renamed burl.app"
          [ "$(readlink bin/burl-backend)" = "$TMPDIR/apps/burl 2.app/Contents/MacOS/burl-backend" ] || fail "renamed burl.app's link: $(readlink bin/burl-backend)"
          dash apps/burl.app/Contents/MacOS/install-cli $TMPDIR/bin > /dev/null || fail "install-cli refused links back from a renamed burl.app"
          echo mine > other/burl-mcp
          rc=0; dash apps/burl.app/Contents/MacOS/install-cli $TMPDIR/other 2> e || rc=$?
          [ $rc = 1 ] && [ "$(cat other/burl-mcp)" = mine ] || fail "install-cli overwrote a foreign burl-mcp (exit $rc)"
          rm other/burl-mcp; ln -s /Applications/Other.app/Contents/MacOS/burl-backend other/burl-backend
          # Another vendor's app with a burl-mcp of its own: refused by name,
          # and refused before anything else in that directory is touched.
          scripted apps/Other.app com.example.other
          ln -s $TMPDIR/apps/Other.app/Contents/MacOS/burl-mcp other2/burl-mcp
          rc=0; dash apps/burl.app/Contents/MacOS/install-cli $TMPDIR/other2 2> e || rc=$?
          [ $rc = 1 ] && grep -q "other2/burl-mcp is a link into $TMPDIR/apps/Other.app, whose bundle identifier is 'com.example.other'" e \
            || { cat e; fail "install-cli replaced a link into another vendor's app (exit $rc)"; }
          [ "$(readlink other2/burl-mcp)" = $TMPDIR/apps/Other.app/Contents/MacOS/burl-mcp ] && [ ! -e other2/burl-backend ] \
            || fail "a refused install-cli changed other2: $(ls -l other2)"
          # An app that is there with no Info.plist to read: refused.
          mkdir -p apps/NoPlist.app/Contents/MacOS; ln -s $TMPDIR/apps/NoPlist.app/Contents/MacOS/burl-mcp other3/burl-mcp
          rc=0; dash apps/burl.app/Contents/MacOS/install-cli $TMPDIR/other3 2> e || rc=$?
          [ $rc = 1 ] && grep -q "whose bundle identifier is 'unreadable'" e || { cat e; fail "install-cli replaced a link into an app it could not read (exit $rc)"; }
          # A link whose app is gone (an older burl.app, trashed): still
          # refused, with the exact rm that clears it -- run here as printed,
          # from a directory whose name a careless quote would break, after
          # which install-cli succeeds.
          gone="$TMPDIR/it's here"; mkdir -p "$gone"
          ln -s /Applications/Gone.app/Contents/MacOS/burl-mcp "$gone/burl-mcp"
          rc=0; dash apps/burl.app/Contents/MacOS/install-cli "$gone" 2> e || rc=$?
          [ $rc = 1 ] && grep -q "burl-mcp is a link into /Applications/Gone.app, which no longer exists" e || { cat e; fail "a dangling link: exit $rc"; }
          [ "$(readlink "$gone/burl-mcp")" = /Applications/Gone.app/Contents/MacOS/burl-mcp ] || fail "the refusal touched the dangling link"
          printed=$(sed -n 's/^    rm /rm /p' e)
          [ -n "$printed" ] || { cat e; fail "no rm command printed for the dangling link"; }
          dash -c "$printed"
          [ ! -e "$gone/burl-mcp" ] && [ ! -L "$gone/burl-mcp" ] || fail "the printed '$printed' did not remove the link"
          dash apps/burl.app/Contents/MacOS/install-cli "$gone" > /dev/null || fail "install-cli after the printed rm"

          mkdir -p "$HOME/Library/Application Support/burl/sub" "$HOME/Library/Caches/burl" "$HOME/Library/Logs/burl"
          echo s > "$HOME/Library/Application Support/burl/settings.json"
          echo n > "$HOME/Library/Application Support/burl/x.burl"; echo w > "$HOME/Library/Application Support/burl/x.burl-wal"
          echo n > "$HOME/Library/Application Support/burl/sub/deep.burl"
          # Notebooks by any other spelling, and two files that are not notebooks.
          echo n > "$HOME/Library/Application Support/burl/UPPER.BURL"; echo n > "$HOME/Library/Application Support/burl/notes.burl.bak"
          printf 'SQLite format 3\000rest' > "$HOME/Library/Application Support/burl/renamed"; echo w > "$HOME/Library/Application Support/burl/renamed-wal"
          echo t > "$HOME/Library/Application Support/burl/fake.db"; echo w > "$HOME/Library/Application Support/burl/fake.db-wal"
          echo c > "$HOME/Library/Caches/burl/c"; echo l > "$HOME/Library/Logs/burl/l"
          printf 'y\n' | script -qec "dash $TMPDIR/apps/burl.app/Contents/MacOS/uninstall --purge $TMPDIR/bin $TMPDIR/other" /dev/null | tr -d '\r'
          [ ! -e bin/burl-mcp ] && [ ! -e bin/burl-backend ] || fail "uninstall left its links"
          [ "$(readlink other/burl-backend)" = /Applications/Other.app/Contents/MacOS/burl-backend ] || fail "uninstall removed a link into another app"
          [ ! -e apps/burl.app ] && [ -d "$HOME/.Trash/burl.app" ] || fail "the app is not in ~/.Trash"
          # Plan 430 RECIPE-TIMERS T3: the app asked its own burl-backend to
          # remove the recipe timer, naming itself, before it went.
          grep -qxF "burl-backend recipes timer remove --only-for=$TMPDIR/apps/burl.app/Contents/MacOS/burl-backend" "$HOME/stub-calls" \
            || fail "uninstall did not ask its burl-backend to remove the recipe timer: $(cat "$HOME/stub-calls" 2>/dev/null)"
          left=$(cd "$HOME/Library" && find . -mindepth 1 | sort | tr '\n' ' ')
          [ "$left" = "./Application Support ./Application Support/burl ./Application Support/burl/UPPER.BURL ./Application Support/burl/notes.burl.bak ./Application Support/burl/renamed ./Application Support/burl/renamed-wal ./Application Support/burl/sub ./Application Support/burl/sub/deep.burl ./Application Support/burl/x.burl ./Application Support/burl/x.burl-wal ./Caches ./Logs " ] \
            || fail "after --purge, ~/Library holds: $left"

          echo "relocate, gate (refusals included) and the app's scripts behaved on synthetic arm64 Mach-O" > $out
        '';

        # install.sh --purge, the AC's "a .burl survives --purge" (Paul,
        # 2026-10-14: notebooks are NEVER touched). Its first version did
        # `rm -rf` and deleted a notebook saved in ~/.config/burl, and no
        # scenario put one there; this makes the case permanent. Run under
        # dash, which is Ubuntu's /bin/sh, and answered through a real pty
        # (`script`), because the script reads its answer from /dev/tty.
        # Each run asserts both directions: the notebooks stay AND the
        # rest goes, so a purge that deletes nothing cannot pass either.
        burl-install-purge = pkgs.runCommand "burl-install-purge" {
          nativeBuildInputs = [ pkgs.dash pkgs.util-linux ];
        } ''
          set -euo pipefail
          export LC_ALL=C
          fixture() { # fixture HOME: settings, cache, log, and notebooks among them
            rm -rf "$1"; mkdir -p "$1/.config/burl/sub" "$1/.cache/burl/thumbs" "$1/.local/state/burl"
            echo s > "$1/.config/burl/settings.json"; echo c > "$1/.cache/burl/thumbs/a.png"
            echo l > "$1/.local/state/burl/crash.log"
            echo n > "$1/.config/burl/x.burl"; echo w > "$1/.config/burl/x.burl-wal"
            echo n > "$1/.config/burl/sub/deep.burl"
            # Notebooks by any other spelling (burl-3a, measured deleted by the
            # name-only rule): another case, a backup, a SQLite database with
            # no .burl in its name and its WAL. And two that are not notebooks.
            echo n > "$1/.config/burl/UPPER.BURL"; echo n > "$1/.config/burl/notes.burl.bak"
            printf 'SQLite format 3\000rest' > "$1/.config/burl/renamed"; echo w > "$1/.config/burl/renamed-wal"
            echo t > "$1/.config/burl/fake.db"; echo w > "$1/.config/burl/fake.db-wal"
          }
          left() { (cd "$1" && find .config .cache .local -mindepth 1 2>/dev/null | sort | tr '\n' ' '); }
          purge() { # purge HOME ANSWER
            printf '%s\n' "$2" | HOME="$1" XDG_CONFIG_HOME= XDG_CACHE_HOME= XDG_STATE_HOME= \
              script -qec "dash ${../../install.sh} --purge" /dev/null > out 2>&1 || true
            tr -d '\r' < out
          }
          for h in "$TMPDIR/home" "$TMPDIR/sp ace"; do
            fixture "$h"; purge "$h" y
            got=$(left "$h")
            echo "answer y, HOME='$h': left $got"
            # .cache/burl goes whole; .local/state is not burl's and stays.
            [ "$got" = ".config/burl .config/burl/UPPER.BURL .config/burl/notes.burl.bak .config/burl/renamed .config/burl/renamed-wal .config/burl/sub .config/burl/sub/deep.burl .config/burl/x.burl .config/burl/x.burl-wal .local/state " ] \
              || { echo "FAIL: after --purge, expected only the notebooks (and their directories) to remain"; exit 1; }
            tr -d '\r' < out | grep -qxF "    $h/.config/burl/renamed" \
              || { echo "FAIL: the renamed notebook was kept but not listed as kept"; exit 1; }

            fixture "$h"; before=$(left "$h"); purge "$h" n
            [ "$(left "$h")" = "$before" ] || { echo "FAIL: answering n deleted something"; exit 1; }

            fixture "$h"; before=$(left "$h")
            HOME="$h" dash ${../../install.sh} --purge </dev/null > out 2>&1 || true
            grep -q 'no terminal to ask on; deleted nothing' out || { cat out; echo "FAIL: no terminal, and no refusal"; exit 1; }
            [ "$(left "$h")" = "$before" ] || { echo "FAIL: with no terminal, something was deleted"; exit 1; }
          done
          echo "--purge kept every notebook and deleted the rest (HOME with and without a space); n and no-terminal deleted nothing" > $out
        '';

        # install.sh when it finds Nix (plan 282, slice NIXCACHE; the
        # transcripts are REVIEW 1645). The real install.sh, under dash,
        # against a stubbed nix and stubbed sudo, systemctl and
        # nixos-rebuild that only record being called: nothing real is
        # touched, and the spec asserts each stub fired where it should
        # and stayed silent where it must. See install-nix-spec.sh.
        burl-install-nix = pkgs.runCommand "burl-install-nix" {
          nativeBuildInputs = [ pkgs.dash pkgs.curl pkgs.getconf pkgs.util-linux pkgs.coreutils pkgs.gnutar pkgs.gzip pkgs.findutils pkgs.gnused pkgs.gnugrep pkgs.gawk ];
        } ''
          set -euo pipefail
          bash ${./install-nix-spec.sh} ${../../install.sh} > log 2>&1 || { cat log; exit 1; }
          cat log
          grep -q "^install.sh's Nix paths held" log || { echo "the spec did not reach its last line"; exit 1; }
          cp log $out
        '';

        # An install or upgrade that dies part-way can be re-run, and can be
        # uninstalled (burl-3a, measured on 6fb57774: the manifest was
        # written only at the end, so a death after the first copy left
        # files that blocked a re-run as "not installed by burl's
        # install.sh" and that --uninstall could not see). Over a fake
        # release served by file://; the death is a data directory under a
        # read-only one, after every PREFIX file is in. Each death is
        # asserted to have happened where it is meant to, and each
        # uninstall to leave nothing at all -- including no mime cache
        # still claiming .burl, which the instrument is shown able to see.
        burl-install-manifest = pkgs.runCommand "burl-install-manifest" {
          nativeBuildInputs = [ pkgs.dash pkgs.curl pkgs.getconf pkgs.shared-mime-info pkgs.desktop-file-utils ];
        } ''
          set -euo pipefail
          export LC_ALL=C
          fail() { echo "FAIL: $*"; [ ! -f out ] || cat out; exit 1; }
          release() { # release VERSION: a fake archive and its .sha256 under rel/vVERSION
            n=burl-$1-linux-x86_64; r=$TMPDIR/build/$n
            mkdir -p $r/bin $r/libexec/burl $r/lib/burl $r/share/burl/desktop/icons/hicolor/256x256/apps
            printf '#!/bin/sh\necho "burl-ui %s"\n' $1 > $r/bin/burl-ui; chmod 755 $r/bin/burl-ui
            ln -s burl-ui $r/bin/burl
            cp $r/bin/burl-ui $r/libexec/burl/burl-ui
            # A burl-backend that logs what it was asked: --uninstall asks it to
            # remove the recipe timer (plan 430 RECIPE-TIMERS T3).
            printf '#!/bin/sh\necho "$*" >> "$HOME/backend-calls"\n' > $r/bin/burl-backend; chmod 755 $r/bin/burl-backend
            echo $1 > $r/lib/burl/libfake.so.1
            # As the real tarball does (plan 282): the installer ships inside.
            cp ${../../install.sh} $r/lib/burl/install.sh; chmod 755 $r/lib/burl/install.sh
            printf '[Desktop Entry]\nType=Application\nName=burl\nExec=@exec@ %%u\nMimeType=application/x-burl;\n' > $r/share/burl/desktop/burl.desktop
            cp ${../../ui/assets/burl-mime.xml} $r/share/burl/desktop/burl-mime.xml
            # The router window's launcher travels with the tarball as burl's does (v1.77.1).
            cp ${../../ui/assets/burl-router.desktop} $r/share/burl/desktop/burl-router.desktop
            cp $r/bin/burl-ui $r/bin/burl-router
            echo png > $r/share/burl/desktop/icons/hicolor/256x256/apps/burl.png
            mkdir -p $TMPDIR/rel/v$1
            tar -C $TMPDIR/build -czf $TMPDIR/rel/v$1/$n.tar.gz $n
            (cd $TMPDIR/rel/v$1 && sha256sum $n.tar.gz > $n.tar.gz.sha256)
          }
          release 9.9.9; release 9.9.10

          export HOME=$TMPDIR/home
          P=$HOME/.local D=$HOME/.local/share RO=$TMPDIR/ro
          mkdir -p $D $RO; chmod 555 $RO
          run() { # run VERSION [VAR=VALUE...] [-- ARGS]: install.sh, its status in $rc and output in out
            v=$1; shift; args=()
            while [ $# -gt 0 ]; do if [ "$1" = -- ]; then shift; args=("$@"); break; fi; envs+=("$1"); shift; done
            rc=0
            env PREFIX=$P XDG_DATA_HOME=$D BURL_VERSION=v$v BURL_BASE_URL=file://$TMPDIR/rel/v$v "''${envs[@]}" \
              dash ${../../install.sh} "''${args[@]}" > out 2>&1 || rc=$?
            envs=()
          }
          envs=()
          uninstall() { run 9.9.9 -- --uninstall; [ $rc = 0 ] || fail "--uninstall exited $rc"; }
          nothing_left() { # nothing of burl's anywhere, after an uninstall
            left=$(find $P -mindepth 1 ! -path $D | sort | tr '\n' ' ')
            [ -z "$left" ] || fail "$1: left behind: $left"
          }
          claims() { grep -qs x-burl $D/mime/globs2; }

          # 1. A fresh install that dies at the data directory, after the
          #    PREFIX files are in: uninstallable, and then re-runnable.
          run 9.9.9 XDG_DATA_HOME=$RO/share
          [ $rc != 0 ] && grep -q 'Permission denied' out || fail "the install did not die at the read-only data directory (exit $rc)"
          [ -x $P/bin/burl-ui ] || fail "the install died before copying anything, so this tests nothing"
          grep -qxF "f $P/bin/burl-ui" $P/lib/burl/INSTALLED || fail "a file it wrote is not in the manifest"
          uninstall; nothing_left "a dead fresh install, uninstalled"
          grep -qxF "recipes timer remove --only-for=$P/bin/burl-backend" $HOME/backend-calls \
            || fail "--uninstall did not ask its burl-backend to remove the recipe timer: $(cat $HOME/backend-calls 2>/dev/null)"

          run 9.9.9 XDG_DATA_HOME=$RO/share; [ $rc != 0 ] || fail "second death did not happen"
          run 9.9.9
          [ $rc = 0 ] && grep -q 'burl-ui 9.9.9' out || fail "re-running a dead install exited $rc"
          claims || fail "a good install does not claim .burl, so the mime assertions below cannot see one"
          # The router window's launcher is registered beside burl's, pointed at this prefix's burl-router,
          # listed in the manifest, and gone after --uninstall.
          [ -f $D/applications/burl-router.desktop ] || fail "a good install registered no launcher for the router window"
          grep -qx "Exec=$P/bin/burl-router" $D/applications/burl-router.desktop \
            || fail "the router launcher reads $(grep '^Exec=' $D/applications/burl-router.desktop), want Exec=$P/bin/burl-router"
          grep -qxF "f $D/applications/burl-router.desktop" $P/lib/burl/INSTALLED \
            || fail "the router launcher is not in the manifest"
          desktop-file-validate $D/applications/burl-router.desktop || fail "desktop-file-validate rejects the installed router launcher"
          uninstall; nothing_left "a dead install re-run, then uninstalled"
          ! claims || fail "after --uninstall the mime cache still claims .burl"
          [ ! -e $D/applications/burl-router.desktop ] || fail "--uninstall left the router launcher"

          # 2. An upgrade that dies the same way, after the old install is
          #    out and the new PREFIX files are in: the old registration's
          #    databases are rebuilt, and it is re-runnable and uninstallable.
          run 9.9.9; [ $rc = 0 ] || fail "install 9.9.9 exited $rc"
          run 9.9.10 XDG_DATA_HOME=$RO/share
          [ $rc != 0 ] && grep -q 'Permission denied' out || fail "the upgrade did not die at the read-only data directory (exit $rc)"
          grep -q 'burl-ui 9.9.10' $P/libexec/burl/burl-ui || fail "the upgrade died before copying, so this tests nothing"
          [ ! -e $D/mime/packages/burl.xml ] || fail "the upgrade did not take the old registration out"
          ! claims || fail "after a dead upgrade the mime cache still claims .burl for a registration that is gone"
          run 9.9.10
          [ $rc = 0 ] && grep -q 'burl-ui 9.9.10' out || fail "re-running a dead upgrade exited $rc"
          run 9.9.10 XDG_DATA_HOME=$RO/share; [ $rc != 0 ] || fail "third death did not happen"
          uninstall; nothing_left "a dead upgrade, uninstalled"
          ! claims || fail "after a dead upgrade and --uninstall the mime cache still claims .burl"

          # 3. A PREFIX a desktop entry cannot carry is refused before
          #    anything is written; without the desktop entry it installs.
          #    `&` and `|` are burl-3a's: sed read `&` as the match and
          #    installed Exec=p@exec@q/bin/burl, with no warning.
          for SP in "$TMPDIR/my apps" "$TMPDIR/p&q" "$TMPDIR/p|q" "$TMPDIR/p%q"; do
            run 9.9.9 PREFIX="$SP"
            [ $rc = 1 ] && grep -q 'holds a character a desktop entry cannot carry' out || fail "PREFIX '$SP': exit $rc"
            [ ! -e "$SP" ] || fail "PREFIX '$SP' was refused only after writing to it"
          done
          SP="$TMPDIR/my apps"
          run 9.9.9 PREFIX="$SP" BURL_NO_DESKTOP=1; [ $rc = 0 ] || fail "PREFIX with a space and BURL_NO_DESKTOP=1: exit $rc"
          env PREFIX="$SP" dash ${../../install.sh} --uninstall > out 2>&1 || fail "--uninstall of PREFIX with a space"
          [ -z "$(ls -A "$SP")" ] || fail "PREFIX with a space, uninstalled, holds: $(ls -A "$SP")"
          # Every character the list allows reaches the Exec line intact.
          OK="$TMPDIR/A.z_0+9-x"
          run 9.9.9 PREFIX="$OK"; [ $rc = 0 ] || fail "PREFIX '$OK': exit $rc"
          grep -qxF "Exec=$OK/bin/burl %u" $D/applications/burl.desktop || fail "Exec line for '$OK': $(grep Exec $D/applications/burl.desktop)"
          env PREFIX="$OK" XDG_DATA_HOME=$D dash ${../../install.sh} --uninstall > out 2>&1 || fail "--uninstall of '$OK'"

          # 4. The release's own install.sh (plan 282, Paul 2026-10-15): the
          #    install puts it at PREFIX/lib/burl/install.sh and lists it,
          #    and run from there with no PREFIX it uninstalls the prefix it
          #    lives in. That PREFIX is not the default (/.local here),
          #    so a copy that fell back to the default would find no manifest
          #    and leave everything behind.
          OP=$TMPDIR/opt
          run 9.9.9 PREFIX=$OP; [ $rc = 0 ] || fail "install into $OP for the shipped-copy case: exit $rc"
          [ -x $OP/lib/burl/install.sh ] || fail "the install did not put install.sh in PREFIX/lib/burl"
          grep -qxF "f $OP/lib/burl/install.sh" $OP/lib/burl/INSTALLED || fail "the shipped install.sh is not in the manifest"
          cmp -s $OP/lib/burl/install.sh ${../../install.sh} || fail "the shipped install.sh is not this install.sh"
          claims || fail "the install did not claim .burl, so the uninstall below cannot show it unclaiming"
          rc=0; env -u PREFIX XDG_DATA_HOME=$D dash $OP/lib/burl/install.sh --uninstall > out 2>&1 || rc=$?
          [ $rc = 0 ] || fail "the shipped copy's --uninstall exited $rc"
          left=$(find $OP -mindepth 1 | sort | tr '\n' ' ')
          [ -z "$left" ] || fail "the shipped copy's --uninstall left behind: $left"
          ! claims || fail "after the shipped copy's --uninstall the mime cache still claims .burl"

          echo "a dead install and a dead upgrade were each uninstallable and re-runnable, leaving nothing and no .burl claim; a PREFIX a desktop entry cannot carry was refused before any write, and one it can reached Exec intact; the release's own install.sh, installed in PREFIX/lib/burl, uninstalled its prefix with no PREFIX given" > $out
        '';

        # Which files burl claims once its mime type is registered (plan 282
        # slice C; Paul, 2026-10-14: narrow it before strangers install).
        # Read through GIO, which is what a file manager asks: `xdg-mime
        # query filetype` on a generic desktop falls back to `file`, which
        # never reads shared-mime-info and so cannot see a claim either way.
        #
        # The control runs the SAME instrument over the old rule (magic on
        # "SQLite format 3", priority 60) and requires it to claim other.db
        # -- otherwise "not claimed" could mean the instrument never sees
        # our database at all.
        burl-mime-claims = pkgs.runCommand "burl-mime-claims" {
          nativeBuildInputs = [ pkgs.shared-mime-info pkgs.glib pkgs.sqlite ];
        } ''
          set -euo pipefail
          export HOME=$TMPDIR/home XDG_DATA_DIRS=${pkgs.shared-mime-info}/share
          sqlite3 other.db 'CREATE TABLE t (x)'
          cp other.db places.sqlite
          cp other.db note.burl
          cp other.db notebook-renamed

          content_type() { gio info -a standard::content-type "$1" | sed -n 's/^ *standard::content-type: //p'; }
          register() { # register XML: a fresh XDG_DATA_HOME holding only it
            export XDG_DATA_HOME=$TMPDIR/data-$2
            mkdir -p $XDG_DATA_HOME/mime/packages
            cp "$1" $XDG_DATA_HOME/mime/packages/burl.xml
            # It exits 0 on a malformed file (measured: a `--` inside an XML
            # comment), skipping the type silently, so its stderr is read.
            update-mime-database $XDG_DATA_HOME/mime 2> umd.err
            if grep -qi error umd.err; then echo "FAIL: $1 did not parse:"; cat umd.err; exit 1; fi
          }

          register ${../../ui/assets/burl-mime.xml} new
          for f in note.burl other.db places.sqlite notebook-renamed; do echo "new rule: $f -> $(content_type $f)"; done
          [ "$(content_type note.burl)" = application/x-burl ] || { echo "FAIL: a .burl is not application/x-burl"; exit 1; }
          for f in other.db places.sqlite notebook-renamed; do
            [ "$(content_type $f)" != application/x-burl ] || { echo "FAIL: burl claims $f"; exit 1; }
          done

          cat > old.xml <<'XML'
          <?xml version="1.0" encoding="UTF-8"?>
          <mime-info xmlns="http://www.freedesktop.org/standards/shared-mime-info">
            <mime-type type="application/x-burl">
              <comment>burl knowledge base</comment>
              <glob pattern="*.burl"/>
              <magic priority="60"><match type="string" value="SQLite format 3" offset="0"/></magic>
              <sub-class-of type="application/vnd.sqlite3"/>
            </mime-type>
          </mime-info>
          XML
          sed -i 's/^        //' old.xml
          register old.xml old
          echo "control, old rule: other.db -> $(content_type other.db)"
          [ "$(content_type other.db)" = application/x-burl ] \
            || { echo "FAIL: the instrument cannot see the old rule's claim, so the result above means nothing"; exit 1; }

          echo "burl claims .burl and not other.db, places.sqlite or an extensionless notebook; the old rule claimed other.db" > $out
        '';

        # `just mac-dist` (mac-dist.sh), tested with no Mac and no network:
        # a stub nix, the real git on a throwaway repository with a local
        # origin, and zips of 16-byte Mach-O stand-ins. mac-dist-selftest.sh
        # says what each example proves.
        #
        # The control runs the SAME examples over a copy that builds and
        # reads back but refuses nothing (mac-dist-no-refusals.sh). It must
        # pass the happy-path examples, so the fixtures are known to work,
        # and fail the refusal examples, or a selftest that could no longer
        # fail would read as green forever. A control that is red for some
        # other reason does not count: the lines it must and must not
        # contain are named.
        burl-mac-dist-selftest = pkgs.runCommand "burl-mac-dist-selftest" {
          nativeBuildInputs = [ pkgs.git pkgs.zip pkgs.unzip pkgs.util-linux ];
        } ''
          set -euo pipefail
          export HOME=$TMPDIR

          BURL_MAC_DIST_SCRIPT=${./mac-dist.sh} bash ${./mac-dist-selftest.sh} > real.log 2>&1 \
            || { cat real.log; echo "FAIL: the selftest is red against the real mac-dist.sh"; exit 1; }
          cat real.log

          rc=0
          BURL_MAC_DIST_SCRIPT=${./mac-dist-no-refusals.sh} bash ${./mac-dist-selftest.sh} > control.log 2>&1 || rc=$?
          tail -n 1 control.log
          [ "$rc" -ne 0 ] || { echo "FAIL: the selftest passed a mac-dist with no refusals, so it cannot fail"; exit 1; }
          for line in \
            'PASS  arm64 at a pushed release tag: exits 0' \
            'PASS  x86_64 at a pushed release tag: exits 0' \
            'FAIL  builder not trusted: refuses' \
            'FAIL  uncommitted changes, then the same run clean: refuses a dirty HEAD' \
            'FAIL  the read-back zip does not match its checksum: refuses' \
            'FAIL  a binary of the wrong architecture: refuses' \
            'FAIL  a branch is built, and no upload line is offered: prints NO upload line' \
            'FAIL  an earlier read-back that cannot be removed, then the same run with one that can: refuses' \
            'FAIL  the tag moves on origin while the Mac builds: prints NO upload line' \
            'FAIL  all at a pushed release tag: both zips, one upload line: prints exactly one upload line' \
            'FAIL  all, the Intel build fails: no upload line, and it says which: names the architecture that failed'
          do
            grep -qxF "$line" control.log \
              || { echo "FAIL: the control did not produce the line: $line"; exit 1; }
          done

          { tail -n 1 real.log; echo "control, a mac-dist with no refusals: $(tail -n 1 control.log)"; } > $out
        '';

        # `just release`'s models gate (release-models.sh), tested on
        # throwaway repositories by release-models-selftest.sh. Each
        # mutant removes one refusal in a copy, and the selftest must go
        # red on the example that names it; a selftest that stays green
        # over a removed refusal is not testing it.
        burl-release-models-selftest = pkgs.runCommand "burl-release-models-selftest" {
          nativeBuildInputs = [ pkgs.git ];
        } ''
          set -euo pipefail
          export HOME=$TMPDIR

          BURL_RELEASE_MODELS_SCRIPT=${./release-models.sh} bash ${./release-models-selftest.sh} > real.log 2>&1 \
            || { cat real.log; echo "FAIL: the selftest is red against the real release-models.sh"; exit 1; }
          cat real.log

          mutant() { # mutant NAME SED EXAMPLE
            sed "$2" ${./release-models.sh} > m-$1.sh
            if cmp -s ${./release-models.sh} m-$1.sh; then
              echo "FAIL: mutant $1 changed nothing; its sed no longer matches the script"; exit 1
            fi
            rc=0
            BURL_RELEASE_MODELS_SCRIPT=$PWD/m-$1.sh bash ${./release-models-selftest.sh} > m-$1.log 2>&1 || rc=$?
            if [ "$rc" -eq 0 ] || ! grep -qxF "FAIL  $3" m-$1.log; then
              cat m-$1.log
              echo "FAIL: mutant $1 survived: the example '$3' did not go red"; exit 1
            fi
            echo "mutant $1: killed by '$3'"
          }
          mutant since   's/then=\$(git -C "\$repo" show/then=$(: git -C "$repo" show/' "the tag's own Sonnet row is left out"
          mutant table   's/grep -qF "| \$m |" "\$repo\/CONTRIBUTING.md" ||/true ||/'    "a model missing from CONTRIBUTING's table: refuses"
          mutant compare 's/if \[ "\$want" != "\$have" \]; then/if false; then/'        "notes with a wrong count: refuses"
          mutant empty   's/if \[ -z "\$rows" \]; then/if false; then/'                 "no ledger rows since the tag: refuses"
          mutant header  's/    || die "\$ledger_path does not start/    || true "$ledger_path does not start/' "a ledger without its header line: refuses"

          echo "release-models: every example passed, and 5 of 5 mutants were killed" > $out
        '';

        # The counts `just release` prints after the tag (release-growth.pl),
        # on a small tree whose answers are known. Each mutant blinds one
        # count in a copy, and the selftest must go red on the example that
        # names it.
        burl-release-growth-selftest = pkgs.runCommand "burl-release-growth-selftest" {
          nativeBuildInputs = [ pkgs.git pkgs.perl ];
        } ''
          set -euo pipefail
          export HOME=$TMPDIR

          BURL_RELEASE_GROWTH_SCRIPT=${./release-growth.pl} bash ${./release-growth-selftest.sh} > real.log 2>&1 \
            || { cat real.log; echo "FAIL: the selftest is red against the real release-growth.pl"; exit 1; }
          cat real.log

          mutant() { # mutant NAME SED EXAMPLE
            sed "$2" ${./release-growth.pl} > m-$1.pl
            if cmp -s ${./release-growth.pl} m-$1.pl; then
              echo "FAIL: mutant $1 changed nothing; its sed no longer matches the script"; exit 1
            fi
            rc=0
            BURL_RELEASE_GROWTH_SCRIPT=$PWD/m-$1.pl bash ${./release-growth-selftest.sh} > m-$1.log 2>&1 || rc=$?
            if [ "$rc" -eq 0 ] || ! grep -qxF "FAIL  $3" m-$1.log; then
              cat m-$1.log
              echo "FAIL: mutant $1 survived: the example '$3' did not go red"; exit 1
            fi
            echo "mutant $1: killed by '$3'"
          }
          mutant strings  '/\$line =~ s\/#\.\*\/\/;/d'          "rescue lines, window goes up"
          mutant modifier '/|| \$code =~ \/\[^\\s;\]\\s+rescue\\b\/;/s/.*/                    ;/' "places that catch any error, window goes up"
          mutant calls    '/\$all |= \$set{\$_}/d'              "reach follows a call"
          mutant twins    's/next unless @at > 1;/next;/'       "functions with an exact twin (4 lines or more) goes up"
          mutant tagged   's/(map {(.--exclude., \$_)} @at), //' "the tag before is found"
          mutant heredoc  's/if (@def && $line =~ \/^\\s\*#/if (0 \&\& $line =~ \/^\\s*#/' "a heredoc's interpolation line tells two functions apart"
          mutant inside   's/defined $literal$/0/'                 "a parameter's name is a word inside a string"

          echo "release-growth: every example passed, and 7 of 7 mutants were killed" > $out
        '';

        # `just release`'s darwin push (cache-darwin.sh), tested with no Mac, no network and no cachix: the
        # script is copied with its nix, cachix and curl renamed, and stubs exist under the new names only
        # (cache-darwin-selftest.sh says why). Four mutants of the script, each of which the selftest must catch
        # on a named example while the unmutated script passes them all: a Mac that does not answer fails the
        # release; the copy loses --no-check-sigs (what an unsigned Mac path needs); cachix reads the real store
        # instead of the private one; the narinfos are not read back.
        burl-cache-darwin-selftest = pkgs.runCommand "burl-cache-darwin-selftest" {
          nativeBuildInputs = [ pkgs.util-linux ];
        } ''
          set -euo pipefail
          export HOME=$TMPDIR

          BURL_CACHE_DARWIN_SCRIPT=${./cache-darwin.sh} bash ${./cache-darwin-selftest.sh} > real.log 2>&1 \
            || { cat real.log; echo "FAIL: the selftest is red against the real cache-darwin.sh"; exit 1; }
          cat real.log

          mutant() { # NAME SED-EXPRESSION EXAMPLE-THAT-MUST-FAIL
            sed -E "$2" ${./cache-darwin.sh} > "m-$1.sh"
            if cmp -s ${./cache-darwin.sh} "m-$1.sh"; then echo "FAIL: mutant $1 did not change the script"; exit 1; fi
            rc=0
            BURL_CACHE_DARWIN_SCRIPT=$PWD/m-$1.sh bash ${./cache-darwin-selftest.sh} > "m-$1.log" 2>&1 || rc=$?
            [ "$rc" -ne 0 ] || { echo "FAIL: mutant $1 passed the selftest"; exit 1; }
            grep -qxF "FAIL  $3" "m-$1.log" \
              || { cat "m-$1.log"; echo "FAIL: mutant $1 was not caught by: $3"; exit 1; }
            echo "mutant $1: killed by '$3'; the rest: $(grep -c '^PASS' m-$1.log) pass"
          }
          mutant mac-down-fails 's/^skip\(\) \{ (.*) exit 0; \}/skip() { \1 exit 1; }/' \
            'the Mac does not answer: says NOT pushed, exits 0, builds and pushes nothing'
          mutant no-check-sigs 's/nix copy --no-check-sigs/nix copy/' \
            'the paths are copied with --no-check-sigs (an unsigned path is not copied without it)'
          mutant real-store 's|--bind "\$scratch/nix" /nix|--bind /nix /nix|' \
            'all three built, copied, pushed once, by cachix run over a private store, each narinfo read back: exits 0'
          mutant no-readback 's/die "\$p is not readable/true "\$p is not readable/' \
            'a narinfo is not readable after the push: exits 1'

          { tail -n 1 real.log; echo "four mutants, each killed by a named example"; } > $out
        '';
      };
    };
}
