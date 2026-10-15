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
#   libexec/burl/     the three binaries
#   lib/burl/         their libraries -- never lib/ itself: /usr/local/lib
#                     is in Ubuntu's ld.so.conf, and after an `ldconfig`
#                     our libssl would become everyone's (note 461)
#   share/burl/fonts, share/burl/hunspell
#                     found by burl-ui relative to itself (`Bundled`)
#   share/burl/desktop/
#                     burl.desktop (Exec still `@exec@`), burl-mime.xml
#                     and the icons, for install.sh to register per user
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
        for b in $ui $mcp $backend; do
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
        for b in $out/libexec/burl/*; do
          patchelf --set-interpreter /lib64/ld-linux-x86-64.so.2 \
            --set-rpath '$ORIGIN/../../lib/burl' "$b"
        done

        # Data burl-ui finds relative to itself (`Burl::UI::Bundled`).
        for f in DejaVuSans DejaVuSans-Bold DejaVuSans-Oblique DejaVuSans-BoldOblique; do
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
        cp ${../../ui/assets/burl-mime.xml} $out/share/burl/desktop/burl-mime.xml
        cp -rL ${config.packages.burl-ui}/share/icons $out/share/burl/desktop/icons

        for n in burl-ui burl-mcp burl-backend; do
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
      };

      checks = lib.optionalAttrs (system == "x86_64-linux") {
        # The shippable artifact itself, gate included. `nix flake check`
        # builds checks, not packages, so until this was here a change
        # that broke the release (resvg's GLIBC_2.39, above) passed the
        # full check while burl-dist-linux could not be built (burl-fb,
        # 2026-10-14).
        burl-dist-linux = config.packages.burl-dist-linux;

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
          cp -L ${lib.getLib pkgs.boehmgc}/lib/libgc.so.1 ${config.packages.burl-mcp}/bin/burl-mcp stock/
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
            echo $1 > $r/lib/burl/libfake.so.1
            printf '[Desktop Entry]\nType=Application\nName=burl\nExec=@exec@ %%u\nMimeType=application/x-burl;\n' > $r/share/burl/desktop/burl.desktop
            cp ${../../ui/assets/burl-mime.xml} $r/share/burl/desktop/burl-mime.xml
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

          run 9.9.9 XDG_DATA_HOME=$RO/share; [ $rc != 0 ] || fail "second death did not happen"
          run 9.9.9
          [ $rc = 0 ] && grep -q 'burl-ui 9.9.9' out || fail "re-running a dead install exited $rc"
          claims || fail "a good install does not claim .burl, so the mime assertions below cannot see one"
          uninstall; nothing_left "a dead install re-run, then uninstalled"
          ! claims || fail "after --uninstall the mime cache still claims .burl"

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

          echo "a dead install and a dead upgrade were each uninstallable and re-runnable, leaving nothing and no .burl claim; a PREFIX a desktop entry cannot carry was refused before any write, and one it can reached Exec intact" > $out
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
      };
    };
}
