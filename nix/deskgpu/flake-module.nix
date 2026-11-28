# The shader-icon bench with no window and no X server (plan 1857, DESKGPU;
# #250 AC 7): raylib's GLFW is replaced by `glfw_egl_headless.c`, which
# opens an EGL pbuffer on a device it enumerates, so the bench can run in
# a nix derivation on a builder's GPU. Paul, 2026-11-27, asked why the
# bench could not run in a derivation, then: "yea lets give the build box
# access to the gpu", choosing the desktop.
#
# Three things, none of them checks, because a timing is not a verdict:
#
# - `legacyPackages.glfwEglHeadless`: the stand-in libglfw.so.3.
# - `legacyPackages.shaderIconBenchHeadless { device; nvidia; run; }`: the
#   bench on Mesa's software device (`device = "software"`, any builder)
#   or on a GPU (`device = "hardware"`, which requires the `gpu` system
#   feature and the NVIDIA userspace matching the builder's kernel module
#   as `nvidia`). `$out/log` is the bench's output, `$out/rc` its exit
#   status, `$out/machine` the CPU and load it ran under.
# - `legacyPackages.shaderIconBenchFramesCompare { run; }`: the bench twice
#   on llvmpipe, once windowed on Xvfb as `shaderIconBenchSoftware` runs
#   it and once headless through the stand-in, each writing its
#   correctness frames; `$out/report` says how many frames each wrote and
#   how many are byte-identical. That is the evidence the headless path
#   draws what the windowed one does.
#
# `run` changes the derivation, so each run is a new build (a routed
# `--rebuild` prints no log).
{ inputs, ... }:
{
  perSystem = { config, pkgs, lib, system, ... }:
    let
      bench = lib.getExe config.packages.burl-shader-icon-bench;

      shim = pkgs.stdenv.mkDerivation {
        name = "burl-glfw-egl-headless";
        src = ./glfw_egl_headless.c;
        dontUnpack = true;
        buildInputs = [ pkgs.libglvnd ];
        buildPhase = ''
          $CC -O2 -Wall -Wextra -Werror -shared -fPIC $src -o libglfw.so.3 \
            -Wl,-soname,libglfw.so.3 -Wl,--no-undefined -lEGL
        '';
        installPhase = ''
          mkdir -p $out/lib
          cp libglfw.so.3 $out/lib/
        '';
      };

      machine = ''
        {
          grep -m1 'model name' /proc/cpuinfo
          echo "cpus: $(nproc)"
          echo "load at start: $(cat /proc/loadavg)"
        } > $out/machine
      '';

      # The bench with the stand-in GLFW on `device`. `vendor` is the
      # glvnd EGL vendor file to load, and `libs` goes on the library path
      # ahead of the bench's own.
      headless = { device, vendor, libs ? "" }: ''
        LD_PRELOAD=${shim}/lib/libglfw.so.3 \
        LD_LIBRARY_PATH="${libs}''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
        BURL_EGL_DEVICE=${device} \
        __EGL_VENDOR_LIBRARY_FILENAMES=${vendor} \
        __GL_SYNC_TO_VBLANK=0 \
          ${bench}'';

      mesaVendor = "${pkgs.mesa}/share/glvnd/egl_vendor.d/50_mesa.json";

      # The desktop's NVIDIA userspace, libraries only, at the version
      # nvidia.nix pins; null until that file names one.
      pin = import ./nvidia.nix;
      # NVIDIA's userspace is unfree, so it comes from a nixpkgs that allows
      # only NVIDIA's packages, and only once Paul has accepted the license.
      nvPkgs = import inputs.nixpkgs {
        inherit system;
        config = {
          allowUnfreePredicate = p: lib.hasPrefix "nvidia" (lib.getName p);
          nvidia.acceptLicense = pin.acceptLicense;
        };
      };
      deskNvidia =
        if pin.version == null || !pin.acceptLicense then null
        else (nvPkgs.linuxPackages.nvidiaPackages.mkDriver {
          inherit (pin) version sha256_64bit;
          useSettings = false;
          usePersistenced = false;
        }).override { libsOnly = true; };
    in
    {
      legacyPackages.glfwEglHeadless = shim;
      legacyPackages.deskNvidia = deskNvidia;

      legacyPackages.shaderIconBenchHeadless = { device ? "software", nvidia ? deskNvidia, run ? "1" }:
        assert lib.assertMsg (device == "software" || nvidia != null)
          "shaderIconBenchHeadless: device = \"hardware\" needs `nvidia`, the userspace matching the builder's kernel module; nix/deskgpu/nvidia.nix names no version, or the license is not accepted yet";
        pkgs.runCommand "burl-shader-icon-bench-headless-${device}-${run}"
          { requiredSystemFeatures = lib.optional (device == "hardware") "gpu"; } ''
          export HOME=$TMPDIR
          mkdir -p $out
          ${machine}
          ${lib.optionalString (device == "hardware") ''
            # The NVIDIA userspace works only with the kernel module of
            # exactly its version. procfs is the host's, so the module's
            # version is readable here; a builder whose driver was updated
            # under the pin fails this build rather than benching wrongly.
            loaded=$(head -1 /proc/driver/nvidia/version 2>/dev/null | grep -oE '\b[0-9]{3}\.[0-9]+(\.[0-9]+)?\b' | head -1 || true)
            if [ "$loaded" != "${nvidia.version}" ]; then
              echo "the builder's NVIDIA kernel module is '$loaded' and the pinned userspace is ${nvidia.version}; update nix/deskgpu/nvidia.nix to the module's version" >&2
              exit 1
            fi
          ''}
          rc=0
          ${if device == "hardware"
            then headless { inherit device; vendor = "${nvidia}/share/glvnd/egl_vendor.d/10_nvidia.json"; libs = "${nvidia}/lib"; }
            else headless { inherit device; vendor = mesaVendor; }} > $out/log 2>&1 || rc=$?
          echo "$rc" > $out/rc
          echo "load at end: $(cat /proc/loadavg)" >> $out/machine
        '';

      legacyPackages.shaderIconBenchFramesCompare = { run ? "1" }:
        pkgs.runCommand "burl-shader-icon-bench-frames-compare-${run}"
          { nativeBuildInputs = [ pkgs.xorg-server pkgs.xdpyinfo pkgs.diffutils ]; } ''
          export HOME=$TMPDIR
          mkdir -p $out $TMPDIR/windowed $TMPDIR/headless
          ${machine}

          # Windowed: llvmpipe through GLX on a throwaway Xvfb, the way
          # shaderIconBenchSoftware runs it. Xvfb loads mesa for GLX too, so
          # the paths are set before it starts.
          export LD_LIBRARY_PATH="${pkgs.mesa}/lib" LIBGL_DRIVERS_PATH="${pkgs.mesa}/lib/dri" LIBGL_ALWAYS_SOFTWARE=1
          Xvfb -displayfd 3 -screen 0 1280x1024x24 +extension GLX +iglx \
            3>$TMPDIR/display >$TMPDIR/xvfb.log 2>&1 &
          xvfb=$!
          for _ in $(seq 1 50); do [ -s $TMPDIR/display ] && break; sleep 0.2; done
          for _ in $(seq 1 50); do DISPLAY=":$(cat $TMPDIR/display)" xdpyinfo >/dev/null 2>&1 && break; sleep 0.2; done
          rc=0
          DISPLAY=":$(cat $TMPDIR/display)" \
          BURL_BENCH_FRAMES_DIR=$TMPDIR/windowed \
            ${bench} > $out/windowed.log 2>&1 || rc=$?
          echo "windowed rc=$rc" > $out/rc
          kill $xvfb 2>/dev/null || true
          unset LD_LIBRARY_PATH LIBGL_DRIVERS_PATH LIBGL_ALWAYS_SOFTWARE

          # Headless: llvmpipe through EGL on Mesa's software device.
          rc=0
          BURL_BENCH_FRAMES_DIR=$TMPDIR/headless \
            ${headless { device = "software"; vendor = mesaVendor; }} > $out/headless.log 2>&1 || rc=$?
          echo "headless rc=$rc" >> $out/rc

          {
            w=$(ls $TMPDIR/windowed | wc -l)
            h=$(ls $TMPDIR/headless | wc -l)
            same=0
            for f in $(ls $TMPDIR/windowed); do
              if cmp -s $TMPDIR/windowed/$f $TMPDIR/headless/$f; then
                same=$((same + 1))
              else
                echo "differs: $f"
              fi
            done
            echo "frames: $w windowed, $h headless, $same byte-identical"
            echo "windowed renderer: $(grep -m1 -o 'Renderer: .*' $out/windowed.log)"
            echo "headless renderer: $(grep -m1 -o 'Renderer: .*' $out/headless.log)"
            echo "headless device: $(grep -m1 'using device' $out/headless.log)"
          } > $out/report
          echo "load at end: $(cat /proc/loadavg)" >> $out/machine
        '';
    };
}
