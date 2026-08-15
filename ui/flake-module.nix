# UI: Crystal + raylib-cr desktop shell (ADR-0003). Per ADR-0012, this
# links `backend/` in-process as a Crystal library (a `path:` shard
# dependency) rather than talking to it as a service — so this shell and
# `packages.burl-ui` need `sqlite` too, for the same reason
# `backend/flake-module.nix` does: `crystal-sqlite3` links against it.
{ ... }:
{
  perSystem = { config, pkgs, lib, burlVersion, ... }:
    let
      # Runtime GL vendor path (ADR-0013). Empty on darwin, where Cocoa
      # provides the context and none of this applies. See ui/gl.nix for
      # why a nix-built raylib binary otherwise fails to get a framebuffer
      # config on every Linux distro that isn't NixOS.
      glLibPath = import ./gl.nix { inherit lib pkgs; };
      isLinux = pkgs.stdenv.hostPlatform.isLinux;

      # The UI's text font (ui/src/burl_ui/fonts.cr). A nixpkgs store
      # path rather than a .ttf committed into this repo, for the same
      # reason raylib, raygui, sqlite, cmark-gfm and the nuklear headers
      # are: this repo has never carried a vendored binary artifact, and
      # a font is no more special than a library. Exact subpath confirmed
      # by building the package and listing it (`nix build
      # nixpkgs#dejavu_fonts --print-out-paths`, then `find -iname
      # '*.ttf'`), not guessed -- dejavu_fonts installs under
      # share/fonts/truetype/, and ships ~22 faces of which this is the
      # regular sans.
      #
      # Baked into the binary as a *compile-time* env var (see
      # BURL_UI_FONT_PATH in buildPhase below): the store path then
      # appears as a literal string inside the executable, which is
      # exactly what nix's reference scanner looks for, so dejavu_fonts
      # lands in burl-ui's runtime closure automatically and cannot be
      # garbage-collected away from an installed copy.
      uiFontPath = "${pkgs.dejavu_fonts}/share/fonts/truetype/DejaVuSans.ttf";

      # --- headless render harness (ADR-0013) ---------------------------
      #
      # One harness, three entry points: the hermetic `burl-ui-render`
      # check, `nix run .#verify-render`, and `nix run
      # .#update-render-golden`. They differ only in where the images go
      # and which display they find, so the logic lives in
      # spec/render/harness.sh and these just supply the environment.
      renderDeps = [ pkgs.imagemagick ]
        ++ lib.optionals isLinux [
        pkgs.xorg-server # Xvfb, built with glx
        pkgs.xdpyinfo # to wait for the server and confirm GLX
      ];

      # Bring up software GL on a throwaway X server when there is no
      # display to use. Two *different* driver lookups have to be
      # satisfied, which is what made this look impossible at first:
      #
      #   - LD_LIBRARY_PATH, for the *client* — libglvnd inside burl-ui
      #     dlopening libGLX_mesa.so.0. Normally ui/gl.nix's job via the
      #     wrapper; repeated here because Xvfb needs it too.
      #   - LIBGL_DRIVERS_PATH, for the *server* — Xvfb's own GLX module
      #     dlopening swrast_dri.so. Without it Xvfb starts perfectly
      #     happily and simply does not advertise GLX, logging nothing
      #     about it; the client then fails with "GLX extension not
      #     found", which reads like a client bug and is not one.
      #
      # `+iglx` because Xvfb has no DRI, so indirect GLX is the only
      # thing it can offer, and Xorg has defaulted it off since 1.17.
      #
      # Empty on darwin: no Xvfb, no software GL to select, and a Mac
      # running this has a real window server anyway.
      softwareGlPreamble = lib.optionalString isLinux ''
        if [ -z "''${DISPLAY:-}" ]; then
          echo "no DISPLAY; starting Xvfb with software GL"
          export LD_LIBRARY_PATH="${pkgs.mesa}/lib''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
          export LIBGL_DRIVERS_PATH="${pkgs.mesa}/lib/dri"
          export LIBGL_ALWAYS_SOFTWARE=1
          xvfb_log="$(mktemp)"
          Xvfb :99 -screen 0 1280x1024x24 +extension GLX +iglx >"$xvfb_log" 2>&1 &
          xvfb_pid=$!
          trap 'kill $xvfb_pid 2>/dev/null || true' EXIT
          export DISPLAY=:99
          # Poll rather than sleep a fixed amount: a fixed sleep is either
          # flaky on a loaded builder or wasteful on an idle one.
          for _ in $(seq 1 50); do
            xdpyinfo >/dev/null 2>&1 && break
            sleep 0.2
          done
          if ! xdpyinfo -queryExtensions | grep -q '^    GLX'; then
            echo "Xvfb came up without the GLX extension; server log:" >&2
            cat "$xvfb_log" >&2
            exit 1
          fi
        fi
      '';

      # `goldenFromArg` leaves GOLDEN_DIR to the caller (the update app
      # writes into the source tree); otherwise the committed goldens
      # come from the store copy.
      harnessInvocation = { outDir, goldenFromArg ? false }: ''
        BURL_UI=${config.packages.burl-ui}/bin/burl-ui \
        RENDER_RULES=${config.packages.burl-render-rules}/bin/render-rules \
        SCENARIOS=${./spec/render/scenarios.tsv} \
        EXPECT_DIR=${./spec/render/expect} \
        ${lib.optionalString (!goldenFromArg) "GOLDEN_DIR=${./spec/render/golden}"} \
        OUT_DIR=${outDir} \
        bash ${./spec/render/harness.sh}
      '';
      # Same vendoring reason as backend/flake-module.nix: `shards install`
      # needs network access, which a nix build sandbox denies. Pinned to
      # the exact commit `shards install` itself resolved (ui/shard.lock
      # records the same version) — its declared raylib_version (6.0)
      # matches nixpkgs' raylib (also 6.0), verified by actually linking
      # and running a build against it (not assumed — this devShell used
      # to carry a note that this was unverified; it no longer is).
      raylib-cr-src = pkgs.fetchFromGitHub {
        owner = "sol-vin";
        repo = "raylib-cr";
        rev = "efaf862aa45a3b0f76b2a27f7b7968feb2c469e5"; # 6.0
        hash = "sha256-mHw29mVp7xdI7bT6D23sDTp7yoB2i+OpiTVDUN3iiOo=";
      };
      # backend/'s own transitive deps (ADR-0011) — same pins as
      # backend/flake-module.nix; kept in sync there, not re-derived here.
      crystal-db-src = pkgs.fetchFromGitHub {
        owner = "crystal-lang";
        repo = "crystal-db";
        rev = "9fff44dd1f61446f9aaffafbb50c4118fe92a3dc"; # v0.14.0
        hash = "sha256-qGSeIE7LiQOosk0iGFIMCM16TFJUVC29F+/9pYp2x+g=";
      };
      crystal-sqlite3-src = pkgs.fetchFromGitHub {
        owner = "crystal-lang";
        repo = "crystal-sqlite3";
        rev = "271a1314a6c64e6c3d98942a39bf1b3e8326b190"; # v0.23.0
        hash = "sha256-Tg3E99bFKI3dgBfWdz2x6rGgyweB9KE/bGGVnAJvrqk=";
      };
      # Crystal bindings to GitHub's cmark-gfm (markdown parsing, see
      # ui/src/burl_ui/markdown.cr). Pinned to v0.1.3's commit — the tag
      # ui/shard.lock resolved to.
      #
      # This one needs a step the other four don't. Its shard.yml declares
      # a `postinstall: cd ext && make`, and that Makefile *git-clones*
      # cmark-gfm and cmake-builds it, which a nix build sandbox can no
      # more do than it can run `shards install`. The binding's
      # `@[Link(ldflags: "…/ext/libcmark-gfm-extensions.a …/ext/libcmark-gfm.a")]`
      # then wants exactly those two archives to exist. So rather than
      # rebuild the C library, `vendorShards` drops nixpkgs' already-built
      # ones into the path the binding names — see below.
      cmark-gfm-src = pkgs.fetchFromGitHub {
        owner = "amauryt";
        repo = "cr-cmark-gfm";
        rev = "a1dddcf35252c82b2fe55239ab198ad8239e8a33"; # v0.1.3
        hash = "sha256-wu1xc3awPT7rZy5SxCNBMoqFBDnu/178QJ4khwPgHac=";
      };
      # The two static archives the binding links, taken from nixpkgs'
      # prebuilt `cmark-gfm` — the simple `crystal-sqlite3` precedent
      # (link a real library nixpkgs already ships), not the `raygui-lib`
      # one below (compile a header-only library ourselves because nixpkgs
      # ships no artifact at all). nixpkgs' cmark-gfm is 0.29.0.gfm.13
      # against the shard's declared 0.29.0.gfm.8: same 0.29.0 CommonMark
      # base, same C API, later GFM patch level. Verified by building and
      # running against it, not assumed.
      vendorCmarkArchives = ''
        chmod -R u+w lib/cmark
        mkdir -p lib/cmark/ext
        cp ${pkgs.cmark-gfm}/lib/libcmark-gfm.a lib/cmark/ext/
        cp ${pkgs.cmark-gfm}/lib/libcmark-gfm-extensions.a lib/cmark/ext/
      '';
      # backend/ and raylib-widgets/, as the shard.yml `path:` dependencies
      # expect — a plain directory copy, nothing to fetch. ADR-0012
      # flagged backend/'s as the one thing its packaging note didn't
      # resolve ahead of time; this is that resolution, now covering both
      # path deps the same way.
      #
      # All six land in ui/'s own top-level lib/, flat, not nested under
      # lib/burl-backend/lib/ — verified by running `shards install` for
      # real and inspecting the result: shards always flattens transitive
      # dependencies into the root project's lib/, regardless of which
      # shard actually declared them.
      #
      # `lib/cmark`, not `lib/cmark-gfm`: shards installs a dependency
      # under the *shard's own* name, and cr-cmark-gfm names itself
      # `cmark`. `require "cmark"` resolves against that directory name.
      vendorShards = ''
        mkdir -p lib/raylib-cr lib/burl-backend lib/raylib-widgets lib/db lib/sqlite3 lib/cmark
        cp -r ${raylib-cr-src}/. lib/raylib-cr/
        cp -r ${../backend}/. lib/burl-backend/
        cp -r ${../raylib-widgets}/. lib/raylib-widgets/
        cp -r ${crystal-db-src}/. lib/db/
        cp -r ${crystal-sqlite3-src}/. lib/sqlite3/
        cp -r ${cmark-gfm-src}/. lib/cmark/
      '' + vendorCmarkArchives;
      # --- Nuklear (immediate-mode GUI) -------------------------------
      #
      # nixpkgs has no `nuklear` attribute at all (`nix build
      # nixpkgs#nuklear` fails with "does not provide attribute"), and no
      # Crystal binding shard for it exists, so both the C side and the
      # FFI side are vendored/hand-written here. See
      # `ui/src/burl_ui/nuklear.cr` for the Crystal half.
      #
      # Two fetches rather than one even though `raylib-nuklear` ships its
      # own copy of `nuklear.h` under `include/`: that copy is a *git
      # submodule checkout* (`vendor/nuklear`, mirrored into `include/`),
      # so tracking it implicitly would leave the Nuklear version invisible
      # in this file. The pin below is exactly the commit raylib-nuklear's
      # own submodule points at -- verified with `git submodule status`,
      # and the two `nuklear.h` files are byte-identical (same sha256) --
      # so this changes nothing about what gets compiled, it only makes the
      # Nuklear version an explicit, separately bumpable pin.
      nuklear-src = pkgs.fetchFromGitHub {
        owner = "Immediate-Mode-UI";
        repo = "Nuklear";
        # master HEAD as of 2026-08-10, and raylib-nuklear's vendor/nuklear
        # submodule commit. Nuklear has no tags/releases to pin to.
        rev = "0dbc52f86404f9e1f26ce0df3015ed23ff54a726";
        hash = "sha256-ksNPhc02s/hgnZOPUli2I2meRKWe5TLC25hZ2TRlNos=";
      };
      # raylib-nuklear v6.0.1 -- its stated dependency is "raylib 6.0+",
      # which matches nixpkgs' raylib (6.0, the same one raylib-cr is
      # pinned against above). master HEAD as of 2026-08-10.
      raylib-nuklear-src = pkgs.fetchFromGitHub {
        owner = "RobLoach";
        repo = "raylib-nuklear";
        rev = "cf63c69bde3db51851832b01b63d600803e14168";
        hash = "sha256-Rp1FrAxtCtmRx6IpyTgGiMYfNOdOQjFHzZiL7G/TBWw=";
      };
      # Same shape and same reason as `raygui-lib` below: a single-header C
      # library needs exactly one translation unit that defines its
      # implementation macro, compiled into something linkable.
      #
      # Only ONE macro is needed, not two: `RAYLIB_NUKLEAR_IMPLEMENTATION`
      # internally does `#define NK_IMPLEMENTATION` + `#include
      # "nuklear.h"` itself (read out of raylib-nuklear.h, not assumed).
      # Defining `NK_IMPLEMENTATION` here as well would compile nuklear's
      # implementation twice in one TU.
      #
      # Both headers are staged into one directory before compiling
      # because raylib-nuklear.h's `#include "nuklear.h"` is a *quoted*
      # include: the compiler resolves it against raylib-nuklear.h's own
      # directory first, ahead of every `-I`, so the vendored copy would
      # win over `nuklear-src` no matter how the include path is ordered.
      # Staging is what actually makes the `nuklear-src` pin above load-
      # bearing.
      nuklear-lib = pkgs.stdenv.mkDerivation {
        pname = "nuklear-lib";
        version = "6.0.1-static"; # raylib-nuklear's own version
        dontUnpack = true;
        buildInputs = [ pkgs.raylib ];
        buildPhase = ''
          mkdir -p include
          cp ${nuklear-src}/nuklear.h include/
          cp ${raylib-nuklear-src}/include/raylib-nuklear.h include/
          echo '#define RAYLIB_NUKLEAR_IMPLEMENTATION' > raylib_nuklear_impl.c
          echo '#include "raylib-nuklear.h"' >> raylib_nuklear_impl.c
          $CC -c raylib_nuklear_impl.c -Iinclude -I${pkgs.raylib}/include -o raylib_nuklear_impl.o
          $AR rcs libraylibnuklear.a raylib_nuklear_impl.o
        '';
        installPhase = ''
          mkdir -p $out/lib $out/include
          cp libraylibnuklear.a $out/lib/
          cp include/nuklear.h include/raylib-nuklear.h $out/include/
        '';
      };

      # raygui is a single-header library -- nixpkgs' own `raygui` package
      # (confirmed by inspecting its derivation) ships only `raygui.h` and
      # a pkg-config file, never a compiled `.so`/`.a`, matching upstream
      # raysan5/raygui, which is never built as a shared library either.
      # `raylib-cr`'s binding nonetheless declares an unconditional
      # `@[Link("raygui")]`, and Crystal only actually emits that link
      # requirement once code calls a `Raygui.*` function -- D0-D2 never
      # did, so `packages.burl-ui` linked fine without this; D3's inline-
      # rename `GuiTextBox` call is the first caller, and it turned a
      # link failure that would have hit eventually into one that had to
      # be fixed now. This compiles the one translation unit any
      # consumer of a single-header C library needs (`raygui.h` with
      # `RAYGUI_IMPLEMENTATION` defined) into a real `libraygui.a`.
      raygui-lib = pkgs.stdenv.mkDerivation {
        pname = "raygui-lib";
        version = "${pkgs.raygui.version}-static";
        dontUnpack = true;
        nativeBuildInputs = [ pkgs.pkg-config ];
        buildInputs = [ pkgs.raylib ];
        buildPhase = ''
          echo '#define RAYGUI_IMPLEMENTATION' > raygui_impl.c
          echo '#include "raygui.h"' >> raygui_impl.c
          $CC -c raygui_impl.c -I${pkgs.raygui}/include -I${pkgs.raylib}/include -o raygui_impl.o
          $AR rcs libraygui.a raygui_impl.o
        '';
        installPhase = ''
          mkdir -p $out/lib
          cp libraygui.a $out/lib/
        '';
      };
    in
    {
      devShells.ui = pkgs.mkShell ({
        packages = with pkgs; [ crystal shards raylib raygui sqlite cmark-gfm pkg-config ]
          # Headless verification tooling (ADR-0013), so the render
          # harness can also be driven by hand here rather than only
          # through `nix run`. Same set the harness itself gets.
          ++ renderDeps;
        # cmark-gfm is on these two for a developer running `shards
        # install` in this shell — its postinstall builds its own copy of
        # the C library from source, and anything reaching for the system
        # one instead (or for the headers, to check a binding against
        # them) finds it here. The *build* below does not depend on these:
        # cr-cmark-gfm's `@[Link]` names its two archives by absolute
        # path, so nothing is resolved through -L or an include search.
        LIBRARY_PATH = "${pkgs.raylib}/lib:${raygui-lib}/lib:${nuklear-lib}/lib:${pkgs.sqlite.out}/lib:${pkgs.cmark-gfm}/lib";
        C_INCLUDE_PATH = "${pkgs.raylib}/include:${pkgs.raygui}/include:${nuklear-lib}/include:${pkgs.sqlite.dev}/include:${pkgs.cmark-gfm}/include";
        # Same font the packaged binary bakes in, so `crystal run
        # src/ui.cr` in this shell renders identically instead of
        # silently dropping to raylib's built-in bitmap font. Read here
        # at *compile* time by the `{{ env(...) }}` macro in
        # burl_ui/fonts.cr for `crystal build`, and at *runtime* by the
        # ENV lookup for `crystal run` -- one variable covers both,
        # which is why it is set on the shell rather than only on the
        # build.
        BURL_UI_FONT_PATH = uiFontPath;
      } // lib.optionalAttrs isLinux {
        # A `crystal run src/ui.cr` in this shell needs the same vendor
        # library the wrapped package gets, or it dies at InitWindow.
        LD_LIBRARY_PATH = glLibPath;
        # Same ibus/XIM fix `packages.burl-ui`'s wrapper applies -- see
        # the long comment there. A `crystal run` from this devShell is
        # exactly as real-input-facing as the packaged binary, so it
        # needs the same fix, not just the packaged path.
        LC_ALL = "C";
      });

      packages.burl-ui = pkgs.stdenv.mkDerivation {
        pname = "burl-ui";
        version = burlVersion;
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal pkgs.makeWrapper ];
        buildInputs = [ pkgs.raylib pkgs.sqlite pkgs.cmark-gfm ];
        LIBRARY_PATH = "${raygui-lib}/lib:${nuklear-lib}/lib:${pkgs.cmark-gfm}/lib";
        C_INCLUDE_PATH = "${nuklear-lib}/include:${pkgs.cmark-gfm}/include";
        buildPhase = ''
          ${vendorShards}
          # Read by the `{{ env("BURL_UI_FONT_PATH") }}` macro in
          # burl_ui/fonts.cr *during* this compile, not at run time --
          # the value ends up as a string literal in the binary. Nothing
          # consults this variable when burl-ui runs (though the same
          # name in the runtime environment does act as an override; see
          # `Fonts.default_path`).
          export BURL_UI_FONT_PATH=${uiFontPath}
          # Same compile-time-macro arrangement as the font path above,
          # read by `{{ env("BURL_VERSION") }}` in burl_ui/version.cr.
          # Unset outside nix on purpose -- an unpackaged `crystal build`
          # reports `dev`, which is true.
          export BURL_VERSION=${burlVersion}
          crystal build src/ui.cr -o burl-ui --release
        '';
        # `--prefix`, not `--set`, for LD_LIBRARY_PATH: on NixOS the
        # wrapper must not shadow a system driver the user actually has,
        # so /run/opengl-driver/lib stays ahead of our mesa fallback, and
        # anything the caller already had on LD_LIBRARY_PATH stays ahead
        # of both.
        #
        # LC_ALL=C is `--set`, deliberately unconditional: found by
        # actually driving the running app with real X11 input (xdotool),
        # not by reading anything -- every keystroke was silently
        # swallowed, with the window correctly focused and the X server
        # correctly delivering the KeyPress event (confirmed with
        # `xtrace`), whenever the desktop's XMODIFIERS points at a
        # running `ibus` and the process locale is UTF-8-capable. GLFW's
        # X11 backend (src/external/glfw/src/x11_init.c) promotes the
        # process from the default "C" locale to whatever the
        # environment specifies specifically so XIM can compose Unicode
        # text -- and once that succeeds, every key event routes through
        # `ibus`'s XIM server (confirmed in the xtrace log: a
        # `_XIM_PROTOCOL` ClientMessage sent right after each KeyPress),
        # which in this environment never forwards it back. `LC_ALL=C`
        # keeps `XSupportsLocale()` false, so GLFW never opens an XIM
        # connection at all and every key reaches `_glfwInputKey`
        # directly instead. The narrower `LC_CTYPE=C` was tried first and
        # does not work here -- Crystal's own runtime startup resolves
        # the process locale before GLFW's check runs, undoing a
        # category-scoped override; only forcing the full `LC_ALL` holds.
        # burl doesn't currently have any feature that benefits from a
        # non-C locale (Crystal's own string/Unicode handling doesn't
        # consult the C locale at all), so this is a pure fix with no
        # known downside, not a tradeoff -- if that changes, revisit
        # rather than assume.
        installPhase = ''
          mkdir -p $out/bin
          cp burl-ui $out/bin/
        '' + lib.optionalString isLinux ''
          wrapProgram $out/bin/burl-ui \
            --prefix LD_LIBRARY_PATH : "${glLibPath}" \
            --set LC_ALL C
        '';

        # `meta` exists for the consumer, not for this repo: without
        # `mainProgram`, `lib.getExe` on this package throws, which is
        # what a home-manager config reaches for. `description` and
        # `homepage` are what `nix search`/`nix profile list` show.
        #
        # MIT is not a new decision here -- all four `shard.yml` files
        # already declare it. Note that the repo root still has no
        # LICENSE text, which is a real gap this does not close: naming
        # the copyright holder is not a mechanical call. See ticket #13.
        meta = {
          description = "Tree/outline personal knowledge base, a FOSS successor to myBase";
          homepage = "https://git.sr.ht/~ninjapanzer/burl";
          license = lib.licenses.mit;
          mainProgram = "burl-ui";
          # Not `lib.platforms.all`: the GL wrapper above is Linux-only
          # (`isLinux`), and while the build itself is expected to work
          # on aarch64-darwin, nobody has run it there. Claiming a
          # platform this has never been built on is the kind of thing
          # `meta` should not do.
          platforms = lib.platforms.linux;
        };
      };

      # `nix run`/`nix profile install`/`home.packages` with no attribute
      # named. The UI is the thing a person installs; `burl-backend` is a
      # library with a stub binary and `burl-render-rules` is test
      # tooling, so neither is a plausible default.
      packages.default = config.packages.burl-ui;
      apps.default = {
        type = "app";
        program = lib.getExe config.packages.burl-ui;
      };

      # The region-rule checker (ADR-0013). Its own package rather than a
      # second binary in burl-ui, because it deliberately shares nothing
      # with the UI: no raylib, no raylib-cr vendoring, no GPU, no
      # display. It inspects a rendered frame from the outside, and
      # building it that way is what keeps it honest — it cannot acquire
      # a dependency on the code it is judging.
      packages.burl-render-rules = pkgs.stdenv.mkDerivation {
        pname = "burl-render-rules";
        version = burlVersion;
        src = ./spec/render;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = ''
          export HOME=$TMPDIR
          crystal build rules.cr -o render-rules --release --no-debug
        '';
        installPhase = ''
          mkdir -p $out/bin
          cp render-rules $out/bin/
        '';
      };

      # `nix run .#body-frame-bench` — tickets #33/#34's committed
      # measurement of the body pane's per-frame work (see
      # bench/body_frame_bench.cr for what it does and does not cover).
      #
      # An app rather than a check: it is a measurement, not an
      # assertion, and timing numbers do not belong in a gate that has
      # to be green on a loaded builder. Vendored exactly like
      # `checks.burl-ui-spec` below and for the same reason — the
      # benchmark links no raylib, because everything it times is
      # raylib-free.
      packages.burl-body-frame-bench = pkgs.stdenv.mkDerivation {
        pname = "burl-body-frame-bench";
        version = burlVersion;
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal pkgs.sqlite pkgs.cmark-gfm ];
        buildPhase = ''
          export HOME=$TMPDIR
          mkdir -p lib/burl-backend lib/raylib-widgets lib/db lib/sqlite3 lib/cmark
          cp -r ${../backend}/. lib/burl-backend/
          cp -r ${../raylib-widgets}/. lib/raylib-widgets/
          cp -r ${crystal-db-src}/. lib/db/
          cp -r ${crystal-sqlite3-src}/. lib/sqlite3/
          cp -r ${cmark-gfm-src}/. lib/cmark/
          ${vendorCmarkArchives}
          crystal build bench/body_frame_bench.cr -o body-frame-bench --release
        '';
        installPhase = ''
          mkdir -p $out/bin
          cp body-frame-bench $out/bin/
        '';
        meta.mainProgram = "body-frame-bench";
      };
      apps.body-frame-bench.program =
        lib.getExe config.packages.burl-body-frame-bench;

      # `nix run .#verify-render` — the whole scenario harness, run
      # against whatever display this machine has. The burl-ui-render
      # check below runs the identical harness hermetically, but only on
      # Linux (it needs Xvfb, which has no macOS equivalent), so this is
      # the only way to cover the darwin render path at all.
      apps.verify-render.program = pkgs.lib.getExe (pkgs.writeShellApplication {
        name = "burl-verify-render";
        runtimeInputs = renderDeps;
        text = softwareGlPreamble + ''
          out_dir="''${1:-$(mktemp -d)}"
          echo "render output: $out_dir"
          ${harnessInvocation { outDir = "\"$out_dir\""; }}
        '';
      });

      # `nix run .#update-render-golden` — re-record the goldens. Writes
      # into the source tree, not the store, so it must run from the repo
      # root; the goldens are reviewed and committed by a human, which is
      # the step that makes them an assertion rather than a tautology.
      apps.update-render-golden.program = pkgs.lib.getExe (pkgs.writeShellApplication {
        name = "burl-update-render-golden";
        runtimeInputs = renderDeps;
        text = softwareGlPreamble + ''
          golden_dir="''${1:-ui/spec/render/golden}"
          if [ ! -d "$(dirname "$golden_dir")" ]; then
            echo "no $(dirname "$golden_dir")/ here — run this from the repo root" >&2
            exit 1
          fi
          mkdir -p "$golden_dir"
          echo "writing goldens to $golden_dir"
          UPDATE_GOLDEN=1 GOLDEN_DIR="$golden_dir" \
            ${harnessInvocation { outDir = "\"$(mktemp -d)\""; goldenFromArg = true; }}
          echo
          echo "Review the images before committing — an unreviewed golden"
          echo "asserts only that the renderer agrees with itself."
        '';
      });

      checks = {
        # burl's own editing/undo/autosave logic (EditController, Autosaver)
        # — the actual widget algorithms (tree flattening, text cursor/
        # selection/wrap) moved to raylib-widgets/ and are checked by
        # checks.raylib-widgets-spec instead. Kept independent of raylib so
        # this runs in `nix flake check` with no display and no GPU, the
        # same way pglite-embed-spec does. No raylib-cr vendoring needed:
        # nothing under spec/ requires it. burl-ui-render below covers the
        # half this cannot: the pixels.
        #
        # cmark *is* vendored here, unlike raylib-cr: markdown_spec.cr
        # exercises the markdown wrapper, and that wrapper's whole point
        # is being independently testable with no GPU and no display, so
        # the C library it links has to be present for this check too.
        burl-ui-spec = pkgs.stdenv.mkDerivation {
          name = "burl-ui-spec";
          src = ./.;
          nativeBuildInputs = [ pkgs.crystal pkgs.sqlite pkgs.cmark-gfm ];
          buildPhase = ''
            export HOME=$TMPDIR
            mkdir -p lib/burl-backend lib/raylib-widgets lib/db lib/sqlite3 lib/cmark
            cp -r ${../backend}/. lib/burl-backend/
            cp -r ${../raylib-widgets}/. lib/raylib-widgets/
            cp -r ${crystal-db-src}/. lib/db/
            cp -r ${crystal-sqlite3-src}/. lib/sqlite3/
            cp -r ${cmark-gfm-src}/. lib/cmark/
            ${vendorCmarkArchives}
            crystal spec --no-color
          '';
          installPhase = "touch $out";
        };
      } // lib.optionalAttrs isLinux {
        # The check HANDOFF.md said could not exist: proof that the draw
        # loop actually puts pixels on a surface, not just that it links.
        # burl-ui-spec above covers the tree *logic* without a GPU; this
        # covers the raylib half, also without a GPU, by giving mesa no
        # hardware to find and letting it fall back to llvmpipe.
        #
        # Hermetic, and therefore Linux-only by nature rather than by
        # policy: macOS has no X server to emulate and no software GL to
        # select. `nix run .#verify-render` is the darwin equivalent, and
        # runs this same harness (see ADR-0013).
        burl-ui-render = pkgs.runCommand "burl-ui-render"
          { nativeBuildInputs = renderDeps; } ''
          export HOME=$TMPDIR
          ${softwareGlPreamble}
          mkdir -p $out
          ${harnessInvocation { outDir = "$out"; }}
        '';
      };
    };
}
