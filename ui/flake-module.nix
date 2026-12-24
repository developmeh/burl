# UI: Crystal + raylib-cr desktop shell (ADR-0003). Per ADR-0012, this
# links `backend/` in-process as a Crystal library (a `path:` shard
# dependency) rather than talking to it as a service — so this shell and
# `packages.burl-ui` need `sqlite` too, for the same reason
# `backend/flake-module.nix` does: `crystal-sqlite3` links against it.
{ ... }:
{
  perSystem = { config, pkgs, lib, burlVersion, burlStamp, ... }:
    let
      # Runtime GL vendor path (ADR-0013). Empty on darwin, where Cocoa
      # provides the context and none of this applies. See ui/gl.nix for
      # why a nix-built raylib binary otherwise fails to get a framebuffer
      # config on every Linux distro that isn't NixOS.
      glLibPath = import ./gl.nix { inherit lib pkgs; };
      isLinux = pkgs.stdenv.hostPlatform.isLinux;
      isDarwin = pkgs.stdenv.hostPlatform.isDarwin;

      # The installers `nix run .#install-macos-app` and `.#install-router` run (v1.77.1): the scripts in this
      # directory with their store paths put in. The router app exists only on darwin, so off a Mac its path
      # is a name that is never read: both scripts stop on `uname` before they use it.
      installMacosAppScript = pkgs.writeText "install-macos-app.sh" (builtins.replaceStrings
        [ "@burl_app@" "@router_app@" ]
        [ "${config.packages.burl-ui}/Applications/burl.app"
          (if isDarwin then "${config.packages.burl-router-app}/Applications/burl router.app" else "/no-router-app-off-darwin") ]
        (builtins.readFile ./install-macos-app.sh));
      installRouterLinuxScript = pkgs.writeText "install-router-linux.sh" (builtins.replaceStrings
        [ "@burl_ui@" ] [ "${config.packages.burl-ui}" ]
        (builtins.readFile ./install-router-linux.sh));

      # Ticket #168. Every derivation below used to declare `src = ./.`,
      # which hashed the whole shard -- including, when #168 was fixed,
      # `spec/`'s 129 golden PNGs (6.6 MB), 180 `.rules` files and 24 spec
      # `.cr` files; those were that day's counts, not today's (#237: the
      # render census prints today's). None
      # of those is an input to *compiling* burl-ui, but all of them sat
      # inside the hashed store path, so re-recording one golden changed
      # the derivation and Crystal recompiled and relinked against raylib
      # to emit a byte-identical binary. That is the loop this repo runs
      # constantly -- edit a `.rules`, re-record the golden, check,
      # repeat -- and it paid a full release build every turn for a
      # binary that did not change.
      #
      # `packages.burl-render-rules` below already had the right shape
      # (`src = ./spec/render`), so each `src` here is that local pattern
      # applied where the compile is slow, not a new idea.
      #
      # Narrowing too far is safe to iterate on: a file the build needs
      # and no longer has is a build failure, never a subtly wrong
      # binary.
      #
      # `lib/` appears in none of these lists on purpose, and its absence
      # is not an oversight: `ui/.gitignore` excludes it, so a local
      # `shards install`'s tree is not part of the flake source at all,
      # and `vendorShards` below reconstructs it inside the sandbox from
      # pinned store paths. There is nothing checked in for a `src` to
      # carry.
      uiSrc = paths: lib.fileset.toSource {
        root = ./.;
        fileset = lib.fileset.unions paths;
      };
      # What `crystal build` and `crystal docs` actually open: the code,
      # and the two shard manifests that describe it.
      uiCode = [ ./src ./shard.yml ./shard.lock ];

      # The two sibling shards `vendorShards` copies in, narrowed for the
      # same reason and with the same effect: without this, editing
      # `backend/spec/` or a `backend/db/*_bench.cr` relinks burl-ui,
      # because `${../backend}` hashes that whole directory too.
      #
      # `db/schema.sql` is the one non-`src/` file the backend needs at
      # *compile* time -- `Burl::Database` bakes it in with
      # `{{ read_file(...) }}` (backend/src/burl/database.cr) precisely so
      # the packaged binary does not depend on the file still being on
      # disk. The rest of `db/` is benchmarks and reference SQL.
      backendSrc = lib.fileset.toSource {
        root = ../backend;
        fileset = lib.fileset.unions [
          ../backend/src
          ../backend/shard.yml
          ../backend/shard.lock
          ../backend/db/schema.sql
        ];
      };
      # todotxt (#280), reached transitively: `ui/shard.yml` does not
      # name it, `backend/shard.yml` does, and shards flattens it into
      # ui/'s own lib/ like every other transitive dependency here.
      todotxtSrc = lib.fileset.toSource {
        root = ../todotxt;
        fileset = lib.fileset.unions [
          ../todotxt/src
          ../todotxt/shard.yml
        ];
      };
      # burl-otel (#563), reached TRANSITIVELY: `ui/` does not require
      # it, `backend/` does, and a vendored shard has to bring its own
      # dependencies because a nix build has no working tree to walk
      # up out of. Found by `burl-ui` failing with
      # `can't find file 'burl-otel'` the moment backend/shard.yml
      # grew the dependency -- the backend derivations were already
      # green, because they vendor it themselves.
      burlOtelSrc = lib.fileset.toSource {
        root = ../burl-otel;
        fileset = lib.fileset.unions [
          ../burl-otel/src
          ../burl-otel/shard.yml
        ];
      };
      # burl-md (plan 308), reached TRANSITIVELY on burl-otel's terms:
      # backend/ requires it, ui/ does not, and the vendored backend has
      # to find it in ui/'s own lib/.
      burlMdSrc = lib.fileset.toSource {
        root = ../burl-md;
        fileset = lib.fileset.unions [
          ../burl-md/src
          ../burl-md/shard.yml
        ];
      };
      # burl-recipe (ADR-0064), reached transitively on burl-md's terms.
      burlRecipeSrc = lib.fileset.toSource {
        root = ../burl-recipe;
        fileset = lib.fileset.unions [
          ../burl-recipe/src
          ../burl-recipe/shard.yml
        ];
      };
      widgetsSrc = lib.fileset.toSource {
        root = ../raylib-widgets;
        fileset = lib.fileset.unions [
          ../raylib-widgets/src
          ../raylib-widgets/shard.yml
        ];
      };
      # raylib-compose (#571), the composition kit, required DIRECTLY by
      # `ui/`. Headless like the others: its protocol is raylib-free, and
      # only `raylib_adapter.cr` needs raylib-cr, which `vendorShards`
      # already brings.
      composeSrc = lib.fileset.toSource {
        root = ../raylib-compose;
        fileset = lib.fileset.unions [
          ../raylib-compose/src
          ../raylib-compose/shard.yml
        ];
      };
      # The PlantUML shard (plan 1591), required directly by `ui/` for
      # fences in the reading view. `stdlib/` is read at compile time:
      # `preproc.cr` bakes the C4 library in with `read_file`.
      plantumlSrc = lib.fileset.toSource {
        root = ../plantuml;
        fileset = lib.fileset.unions [
          ../plantuml/src
          ../plantuml/stdlib
          ../plantuml/shard.yml
        ];
      };
      # The Graphviz `dot` a state or C4 fence is laid out by (plan 1591
      # slice 4): the same one `packages.plantuml` pins, baked into
      # burl-ui as `PlantUML::Description::Dot::PINNED` by the
      # `BURL_PLANTUML_DOT` compile-time env below. A release ships its
      # own beside burl-ui, which `PumlDot` takes first.
      uiPlantumlDot = "${pkgs.graphviz}/bin/dot";

      # The UI's text font (ui/src/burl_ui/fonts.cr). A nixpkgs store
      # path rather than a .ttf committed into this repo, for the same
      # reason raylib, raygui, sqlite and cmark-gfm are: this repo has
      # never carried a vendored binary artifact, and a font is no more
      # special than a library. Exact subpath confirmed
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

      # The bold face of the same family (ticket #64). A second atlas
      # rather than a synthetic emboldening: raylib has no faux-bold, and
      # the alternatives burl already rejected are on record -- "bold is
      # a colour" was the v1 answer in `app_markdown.cr`, and the h3+
      # heading bug is what it finally cost.
      #
      # Same package, so this adds nothing to the closure that
      # `uiFontPath` did not already put there; the two store paths are
      # the same store path. Kept as its own binding anyway so that
      # pointing burl at a different family means editing two obviously
      # paired lines rather than discovering the second one later.
      uiBoldFontPath = "${pkgs.dejavu_fonts}/share/fonts/truetype/DejaVuSans-Bold.ttf";

      # The oblique pair (ticket #96), on the reasoning directly above
      # and for the same reason: raylib offers no synthetic slanting, so
      # a slanted glyph is a face or it is nothing.
      #
      # `BoldOblique` is a real fourth atlas rather than bold-italic
      # resolving to one of its halves. `Fonts::Face` is only safe
      # because every member it declares has an atlas behind it -- a
      # member without one draws some other face's glyphs with nothing
      # saying so.
      #
      # Same package again, and checked by listing the store path this
      # flake actually pins rather than the one the `nixpkgs` registry
      # resolves to: on this machine those are two different paths of
      # the same version, and only the first is what gets built.
      uiObliqueFontPath = "${pkgs.dejavu_fonts}/share/fonts/truetype/DejaVuSans-Oblique.ttf";
      uiBoldObliqueFontPath = "${pkgs.dejavu_fonts}/share/fonts/truetype/DejaVuSans-BoldOblique.ttf";
      # The shader editor's fixed-pitch face (plan 186 slice 10).
      uiMonoFontPath = "${pkgs.dejavu_fonts}/share/fonts/truetype/DejaVuSansMono.ttf";

      # The fallback font files for `Fonts::FALLBACKS` (plan note 255,
      # slice 2): the glyphs DejaVu lacks that burl's decorations use,
      # U+30C4 from IPAex Gothic and U+0CA0 from Noto Sans Kannada.
      # COPIED into a small derivation rather than referenced from their
      # packages, so burl-ui's runtime closure grows by these two files
      # (6.1 MB + 0.56 MB, `stat`) and not by `noto-fonts`' 51.5 MB or
      # `ipaexfont`'s 13.9 MB -- the plan's D3, picked. `cp` keeps no
      # reference to the source packages, so they are build-time only.
      # Each file was checked with `fc-query` for its codepoint on this
      # flake's own nixpkgs.
      burlFonts = pkgs.runCommand "burl-fonts" { } ''
        mkdir -p $out/share/fonts
        cp ${pkgs.ipaexfont}/share/fonts/truetype/ipaexg.ttf $out/share/fonts/
        cp ${pkgs.noto-fonts}/share/fonts/noto/NotoSansKannada.ttf $out/share/fonts/
      '';
      burlFontsDir = "${burlFonts}/share/fonts";

      # The spellcheck dictionary (ADR-0022, ticket #113), baked into the
      # binary as a compile-time env var on exactly the pattern the two
      # font paths above use -- the store path becomes a string literal
      # in the executable, nix's reference scanner finds it there, and
      # `hunspellDicts.en_US` therefore lands in `burl-ui`'s runtime
      # closure and cannot be garbage-collected away from an installed
      # copy.
      #
      # The *base* path, without an extension: `Hunspell_create` takes
      # the `.aff` and the `.dic` as two arguments and `Spell::Checker`
      # appends them. Confirmed by listing the package rather than
      # guessed -- it installs the pair under both `share/hunspell/` and
      # `share/myspell/dicts/`, and this is the former.
      #
      # `en_US` alone is a decision, not an oversight: `hunspellDicts`
      # has ~100 languages and the binding takes a path, but each one is
      # another store path in every user's closure. See ticket #117.
      hunspellDictPath = "${pkgs.hunspellDicts.en_US}/share/hunspell/en_US";

      # `.out` has the library and `.dev` has the header and, more to the
      # point, `hunspell.pc`. Both are named explicitly because the
      # default output of `pkgs.hunspell` is **`bin`** -- so a bare
      # `${pkgs.hunspell}/lib` is a path that does not exist, which is
      # the kind of thing that fails as a link error three layers away
      # from its cause.
      hunspellInputs = [ pkgs.hunspell.out pkgs.hunspell.dev ];

      # --- headless render harness (ADR-0013) ---------------------------
      #
      # One harness, three entry points: the hermetic `burl-ui-render`
      # check, `nix run .#verify-render`, and `nix run
      # .#update-render-golden`. They differ only in where the images go
      # — deliberately *not* in which GL rasterises them, which they used
      # to and which is what ticket #74 was; see `softwareGlPreamble`
      # below — so the logic lives in spec/render/harness.sh and these
      # just supply the environment.
      # openssh: a scenario with `external/<name>.agent` signs through a
      # throwaway ssh-agent (plan 411 ID1-ROOT, harness.sh).
      renderDeps = [ pkgs.imagemagick pkgs.openssh pkgs.oxipng ]
        ++ lib.optionals isLinux [
        pkgs.xorg-server # Xvfb, built with glx
        pkgs.xdpyinfo # to wait for the server and confirm GLX
      ];

      # Bring up software GL on a throwaway X server. Two *different*
      # driver lookups have to be satisfied, which is what made this look
      # impossible at first:
      #
      #   - LD_LIBRARY_PATH, for the *client* — libglvnd inside burl-ui
      #     dlopening libGLX_mesa.so.0. `renderClient` sets it for the
      #     client, because the shipped wrapper's would put the host's
      #     driver first; exported here as well because Xvfb needs it.
      #   - LIBGL_DRIVERS_PATH, for the *server* — Xvfb's own GLX module
      #     dlopening swrast_dri.so. Without it Xvfb starts perfectly
      #     happily and simply does not advertise GLX, logging nothing
      #     about it; the client then fails with "GLX extension not
      #     found", which reads like a client bug and is not one.
      #
      # `+iglx` because Xvfb has no DRI, so indirect GLX is the only
      # thing it can offer, and Xorg has defaulted it off since 1.17.
      #
      # **This is unconditional on Linux, and that is the point** (ticket
      # #74). It used to be wrapped in `if [ -z "$DISPLAY" ]`, so the
      # hermetic check always rasterised through llvmpipe while both
      # `nix run` entry points rasterised through whatever GL the host
      # happened to have. That is not a cosmetic difference: on the Intel
      # Xe desktop the ticket came from, 256 pixels of *every* frame come
      # out different from the llvmpipe render CI compares against, and
      # one of them — {381, 429}, the divider line's bottom endpoint,
      # rasterised a pixel further right into the gutter that belongs to
      # no declared region — failed the "nothing is drawn outside the
      # declared regions" rule on all 91 scenarios. The false alarm was
      # the mild half. The other half is that `update-render-golden` on
      # such a host would have happily recorded 91 subtly different
      # PNGs, with nothing anywhere warning that the goldens now encode
      # one machine's driver. ADR-0013's exact-pixel goldens
      # (`MAX_DIFF_PIXELS=0`) are only honest if every entry point
      # rasterises identically, so the rasteriser is pinned rather than
      # discovered.
      #
      # `hostGl` is the deliberate exception, wired to
      # `BURL_RENDER_HOST_GL=1` and offered by `verify-render` only —
      # see the comment there for why that app gets an escape hatch and
      # `update-render-golden` must not.
      #
      # Empty on darwin: no Xvfb, no software GL to select, and a Mac
      # running this has a real window server anyway — which is also why
      # `verify-render` remains the only way to cover the darwin render
      # path at all.
      #
      # `overridable` is the other exception, and the same app's: whether
      # a caller's `burl_ui=<path>` is the binary rendered. Under software
      # GL this used to assign `burl_ui` unconditionally, so `burl_ui=<p>
      # nix run .#verify-render` photographed the tree's own build and
      # said nothing -- two different binaries gave byte-identical frames
      # (626 of 626, measured 2026-10-06), and a finding was drawn from
      # that comparison before anyone noticed it compared one binary with
      # itself. Now the override is honoured where it is a question and
      # refused by name where it is not: `update-render-golden` records
      # only the tree's own build, and nothing ignores it in silence.
      #
      # **The signal handlers come first, before any temp file exists**
      # (plan 283, lane-harnessclean). With only an EXIT trap, a TERM is
      # fatal: bash runs the EXIT trap from inside its own termination, and
      # GNU `timeout` sends TERM twice about 100 us apart (to its child, then
      # to its process group), so the second could end the shell before the
      # trap had removed anything -- the shim, the Xvfb log, the display file
      # and xdpyinfo's output all leaked together, in 10 of 18 runs cut at
      # 0.6 and 3 s (the mechanism is read off bash, not traced). Caught, a
      # signal is no longer fatal: the second one waits its turn, and the
      # EXIT trap runs from an ordinary `exit`. The handler also hands the
      # signal on to harness.sh, which `harnessInvocation` runs in the
      # background for exactly this: a foreground child keeps bash from
      # acting on any signal until the child is done, so a TERM to this
      # script alone (`timeout --foreground`) left the harness rendering on,
      # orphaned, with Xvfb and the shim already gone.
      softwareGlPreamble = { hostGl ? false, overridable ? false }: lib.optionalString isLinux (''
        use_host_gl=0
        burl_ui_shim=
        harness_pid=
        # The EXIT trap is installed here too, before the first `mktemp`,
        # and reads every name as possibly unset: it used to go in after
        # the Xvfb log and display file were made, so a signal in between
        # would leave them with nothing to remove them. A window by
        # reading; no cut in the sweep happened to land in it.
        xvfb_pid=
        xvfb_log=
        xvfb_display_file=
        xdpyinfo_out=
        # Every server `start_xvfb` started, and every file it made: the
        # render check starts one per worker (plan 281, UICHECK).
        xvfb_pids=()
        xvfb_files=()
        preamble_cleanup() {
          for p in "''${xvfb_pids[@]}"; do kill "$p" 2>/dev/null || true; done
          for f in "''${xvfb_files[@]}"; do
            if [ -n "$f" ]; then rm -f "$f"; fi
          done
          if [ -n "$burl_ui_shim" ]; then rm -rf "$burl_ui_shim"; fi
        }
        trap preamble_cleanup EXIT
        on_signal() {
          trap "" TERM INT HUP
          if [ -n "$harness_pid" ]; then
            kill -TERM "$harness_pid" 2>/dev/null || true
            wait "$harness_pid" 2>/dev/null || true
          fi
          exit "$1"
        }
        trap 'on_signal 143' TERM
        trap 'on_signal 130' INT
        trap 'on_signal 129' HUP
      '' + lib.optionalString hostGl ''
        if [ -n "''${BURL_RENDER_HOST_GL:-}" ]; then
          use_host_gl=1
          if [ -z "''${DISPLAY:-}" ]; then
            echo "BURL_RENDER_HOST_GL is set but there is no DISPLAY to use" >&2
            exit 1
          fi
        fi
      '' + ''
        if [ "$use_host_gl" = 1 ]; then
          echo "BURL_RENDER_HOST_GL: rendering through DISPLAY=$DISPLAY and this host's GL."
          echo "The committed goldens were recorded under software GL, so a difference"
          echo "here is a fact about this driver, not necessarily about burl."
          render_gl=host
        else
          echo "starting Xvfb with software GL"
          # The client too, not only the server: see `renderClient`.
      '' + (if overridable then ''
          if [ -n "''${burl_ui:-}" ]; then
            # The override gets renderClient's treatment rather than its
            # own wrapper's: the unwrapped binary beside it, with exactly
            # the pinned mesa and LC_ALL=C. Its shipped wrapper would put
            # the host's driver first, which is the #74 comparison again.
            #
            # Resolved first (plan 283, lane-vrender2): a nix-profile
            # `bin/burl-ui` is a symlink INTO the package, so its own
            # directory has no `.burl-ui-wrapped` and was refused; and a
            # relative path was printed relative on the `render output:`
            # line and written relative into the shim's `exec`, which
            # rendered only because nothing between here and burl-ui
            # changes directory. `readlink -f` gives the package's own
            # absolute path for both.
            burl_ui="$(readlink -f "$burl_ui")"
            burl_ui_exec="$(dirname "$burl_ui")/.burl-ui-wrapped"
            if [ ! -x "$burl_ui_exec" ]; then
              echo "burl_ui=$burl_ui: no .burl-ui-wrapped beside it, so there is" >&2
              echo "no unwrapped binary to run under the pinned software GL." >&2
              echo "Point burl_ui at a burl-ui package's bin/burl-ui." >&2
              exit 1
            fi
            burl_ui_shim="$(mktemp -d)"
            printf '#!%s\nexport LD_LIBRARY_PATH=%q\nexport LC_ALL=C\nexec %q "$@"\n' \
              ${pkgs.runtimeShell} "${pkgs.mesa}/lib" "$burl_ui_exec" \
              >"$burl_ui_shim/burl-ui"
            chmod +x "$burl_ui_shim/burl-ui"
            burl_ui="$burl_ui_shim/burl-ui"
          else
            burl_ui=${renderClient}/bin/burl-ui
            burl_ui_exec=${config.legacyPackages.plain-burl-ui}/bin/.burl-ui-wrapped
          fi
      '' else ''
          if [ -n "''${burl_ui:-}" ]; then
            echo "burl_ui=$burl_ui is set, and this entry point renders only the" >&2
            echo "tree's own burl-ui; refusing rather than ignoring it. Unset it," >&2
            echo "or use \`nix run .#verify-render\` to render another binary." >&2
            exit 1
          fi
          burl_ui=${renderClient}/bin/burl-ui
      '') + ''
          render_gl=${pkgs.mesa}/lib
          export LD_LIBRARY_PATH="${pkgs.mesa}/lib''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
          export LIBGL_DRIVERS_PATH="${pkgs.mesa}/lib/dri"
          export LIBGL_ALWAYS_SOFTWARE=1
          # Starts one Xvfb with software GLX, checks it, and leaves its
          # display in `started_display` (`:N`). A function so the render
          # check can start one per worker; `DISPLAY` is set only inside
          # it, and the caller decides which server is its own.
          start_xvfb() {
          local -x DISPLAY
          xvfb_log="$(mktemp)"
          xvfb_files+=("$xvfb_log")
          # `-displayfd` rather than a hardcoded `:99`: with the DISPLAY
          # gate gone this now also runs on machines that have a desktop
          # session, where a stale `/tmp/.X99-lock` or a second harness
          # running concurrently would collide on a fixed number. Xvfb
          # picks a free display itself and writes it to the fd, which is
          # race-free in a way scanning for a lock file is not.
          xvfb_display_file="$(mktemp)"
          xvfb_files+=("$xvfb_display_file")
          Xvfb -displayfd 3 -screen 0 1280x1024x24 +extension GLX +iglx \
            3>"$xvfb_display_file" >"$xvfb_log" 2>&1 &
          xvfb_pid=$!
          xvfb_pids+=("$xvfb_pid")
          # Poll rather than sleep a fixed amount: a fixed sleep is either
          # flaky on a loaded builder or wasteful on an idle one.
          for _ in $(seq 1 50); do
            [ -s "$xvfb_display_file" ] && break
            sleep 0.2
          done
          if [ ! -s "$xvfb_display_file" ]; then
            echo "Xvfb never reported a display number; server log:" >&2
            cat "$xvfb_log" >&2
            exit 1
          fi
          xvfb_display="$(cat "$xvfb_display_file")"
          DISPLAY=":$xvfb_display"
          for _ in $(seq 1 50); do
            xdpyinfo >/dev/null 2>&1 && break
            sleep 0.2
          done
          # To a file, then grep the file -- not `xdpyinfo | grep -q`, which
          # is this repo's own "read the status off a file, never off a
          # pipe" rule being broken by the one script nobody thought of as
          # a pipeline (#233).
          #
          # The mechanism, and it runs exactly backwards from what the
          # message below says. `grep -q` exits the instant it matches, and
          # `GLX` sits about 900 bytes into 27KB of `xdpyinfo` output, so a
          # *successful* match closes the pipe with 26KB still unwritten and
          # `xdpyinfo` dies of SIGPIPE. Both halves of this stack set
          # `pipefail` -- `writeShellApplication` writes it into the two
          # apps, and nixpkgs' `setup.sh` has it on inside `runCommand`, so
          # `checks.burl-ui-render` inherits it too -- and pipefail hands the
          # `if !` a 141 instead of grep's 0. The branch that fires is the
          # one that announces there is no GLX, **and it can only fire when
          # GLX is there**: a genuinely missing extension makes grep read to
          # EOF and exit 1, no signal, correct verdict. One message, two
          # opposite causes.
          #
          # Whether the 26KB tail is still in flight when grep leaves is a
          # scheduling coin-flip, which is why this reads as a haunting
          # rather than as a bug. Measured twice, independently, against a
          # live Xvfb with GLX present in every single trial:
          #
          #   idle      57/1000  and  20/800   (~3-6%)
          #   14 cores  579/1000 and 237/400   (~58-59%)
          #   redirect       --  and    0/400
          #
          # Every failure exits **141** -- SIGPIPE, not grep's 1. The two
          # runs were by different people on different days and agree on
          # the load figure to within a point, which is what makes this a
          # measurement rather than a sighting.
          #
          # So a parallel worktree running its own `nix flake check` is not
          # background noise this check tolerates. It is the condition that
          # turns the check into a coin toss -- and this repo runs several
          # worktrees at once by design.
          #
          # Nothing here needs the stream: the whole output is 27KB and the
          # answer is one line in it. Redirecting also keeps the text around
          # to print, which the pipe never allowed -- so a real GLX-less
          # server can now say what it *did* have, rather than only what it
          # did not. The extension list, not all 27KB: the rest is visuals
          # and depths, and this failure has never once been about those.
          xdpyinfo_out="$(mktemp)"
          xvfb_files+=("$xdpyinfo_out")
          xdpyinfo -queryExtensions >"$xdpyinfo_out" 2>&1
          if ! grep -q '^    GLX' "$xdpyinfo_out"; then
            echo "Xvfb came up without the GLX extension; server log:" >&2
            cat "$xvfb_log" >&2
            echo "xdpyinfo -queryExtensions listed:" >&2
            sed -n '/number of extensions/,/^default screen/p' "$xdpyinfo_out" >&2
            exit 1
          fi
          started_display="$DISPLAY"
          }
          start_xvfb
          export DISPLAY="$started_display"
        fi
      '');

      # The burl-ui the render harness runs under software GL: the shipped
      # binary, with the shipped wrapper's environment *except* its GL
      # search path.
      #
      # The preamble above pins the rasteriser by putting nixpkgs' mesa on
      # LD_LIBRARY_PATH, and the shipped wrapper then undid it: its
      # `--prefix` (see `packages.burl-ui`, and ui/gl.nix for why the
      # installed app wants it) puts `/run/opengl-driver/lib` *ahead* of
      # whatever the caller exported, so on a NixOS host every local run
      # -- `just render`, `just goldens`, `verify-render` -- loaded the
      # host's mesa while `checks.burl-ui-render`, whose sandbox has no
      # such path, loaded the flake's. Measured 2026-09-25 with the host at
      # mesa 25.2.6 and the flake at 26.1.6: goldens recorded locally,
      # sandbox frames 506 of 506 different at fuzz 0 (253-2342 px), and
      # the check green only because FUZZ=1% absorbed all of it. No
      # environment the caller sets can win against a `--prefix`, so the
      # fix is a different wrapper rather than a different export.
      #
      # `--set`, not `--prefix`: this one must not inherit a library path
      # from anyone, a nix-shell's included. The shipped wrapper stays as
      # it is -- the installed app still wants the host's real driver.
      #
      # It re-wraps `.burl-ui-wrapped` so the binary under test is the one
      # that ships, byte for byte. The cost is that anything the shipped
      # wrapper sets has to be repeated here, so the build refuses a
      # shipped wrapper that sets more than the two variables below
      # rather than letting the render client quietly diverge from it.
      renderClient = pkgs.runCommand "burl-ui-render-client"
        { nativeBuildInputs = [ pkgs.makeWrapper ]; } ''
        shipped=${config.legacyPackages.plain-burl-ui}/bin/burl-ui
        # Two counts and a match, not one count: a total alone would pass a wrapper that
        # swapped the GL `--prefix` for a different variable. The GL path is
        # ONE `--prefix` whose value has two elements (ui/gl.nix), and
        # makeWrapper emits a block per element, each ending in a bare
        # `export LD_LIBRARY_PATH` -- no `=`, which is why the pattern
        # anchors the end of the line rather than an `=`.
        exports="$(grep -c '^export ' "$shipped")"
        ld_exports="$(grep -c '^export LD_LIBRARY_PATH$' "$shipped")"
        if [ "$exports" != 3 ] || [ "$ld_exports" != 2 ] \
           || ! grep -q "^export LC_ALL='C'$" "$shipped"; then
          echo "renderClient: $shipped has $exports export lines, $ld_exports of" >&2
          echo "them LD_LIBRARY_PATH; expected 3: LD_LIBRARY_PATH twice (one" >&2
          echo "--prefix, two path elements) and LC_ALL=C." >&2
          echo "Mirror the new one here, or the render harness runs a" >&2
          echo "different environment from the app it is photographing." >&2
          exit 1
        fi
        makeWrapper ${config.legacyPackages.plain-burl-ui}/bin/.burl-ui-wrapped $out/bin/burl-ui \
          --set LD_LIBRARY_PATH "${pkgs.mesa}/lib" \
          --set LC_ALL C
      '';

      # The same treatment for the router window: the unwrapped binary under
      # the pinned mesa and LC_ALL=C, which is all its shipped wrapper sets.
      routerClient = pkgs.runCommand "burl-router-render-client"
        { nativeBuildInputs = [ pkgs.makeWrapper ]; } ''
        shipped=${config.legacyPackages.plain-burl-ui}/bin/burl-router
        exports="$(grep -c '^export ' "$shipped")"
        if [ "$exports" != 3 ] || ! grep -q "^export LC_ALL='C'$" "$shipped"; then
          echo "routerClient: $shipped has $exports export lines; expected 3 (LD_LIBRARY_PATH twice and LC_ALL=C)." >&2
          echo "Mirror the wrapper here, or the render check runs a different environment from the program." >&2
          exit 1
        fi
        makeWrapper ${config.legacyPackages.plain-burl-ui}/bin/.burl-router-wrapped $out/bin/burl-router \
          --set LD_LIBRARY_PATH "${pkgs.mesa}/lib" \
          --set LC_ALL C
      '';

      # The router window's presses (ui/spec/router-presses/drive.sh): the
      # script run against `window`, a burl-ui package. `strict` makes a
      # failed assertion fail the build; the evidence run (`strict = false`)
      # exits 0 whatever happened, so its log and its shots outlive a failure.
      routerPresses = { window, strict, name, runs ? 1, await ? "30", burners ? 0, testKill ? "", testLateMap ? "" }: pkgs.runCommand name
        { nativeBuildInputs = renderDeps ++ [ pkgs.xdotool pkgs.iproute2 pkgs.coreutils pkgs.gnugrep pkgs.gnused pkgs.gawk ];
          UI = window;
          BE = config.legacyPackages.plain-burl-backend;
          PHONE = config.packages.burl-router-phone;
          MESA = pkgs.mesa;
          ALWAYS_OK = if strict then "" else "1";
          RUNS = toString runs;
          AWAIT_S = await;
          BURNERS = toString burners;
          PRESSES_TEST_KILL = testKill;
          PRESSES_TEST_LATEMAP = testLateMap;
        } ''
        export HOME=$TMPDIR OUT=$out
        mkdir -p $out
        # RUNS above 1 is the flake stress (`packages.burl-router-presses-stress`): the pass again and again, each run
        # keeping its shots, and the first red run ends it.
        # BURNERS busy loops at nice 5 beside the pass, for the load proof (`packages.burl-router-presses-loaded`): a box busy
        # with other lanes' checks is what this stands in for. They are killed when the run ends.
        burner_pids=()
        for _ in $(seq 1 $BURNERS); do nice -n 5 sh -c 'while :; do :; done' & burner_pids+=($!); done
        trap 'for p in "''${burner_pids[@]}"; do kill $p 2>/dev/null; done' EXIT
        for run in $(seq 1 $RUNS); do
          [ "$RUNS" = 1 ] || { echo "=== run $run of $RUNS"; mkdir -p $out/run$run; export OUT=$out/run$run; }
          bash ${./spec/router-presses/drive.sh} 2>&1 | tee -a $out/log
          status=''${PIPESTATUS[0]}
          [ "$status" = 0 ] || { echo "the presses pass exited $status (run $run of $RUNS)"; exit 1; }
        done
      '';

      # A window whose Allow does nothing: the same source with the call that
      # signs and sends home's half taken out, and the line that reads its
      # result (the Sign band's, plan 2622 HK6e) with it, so the mutant still
      # compiles. `--replace-fail` makes the mutant fail to build, not quietly
      # be the real window, if either line moves.
      routerWindowAllowNoop = config.legacyPackages.plain-burl-ui.overrideAttrs (old: {
        pname = "burl-ui-allow-noop";
        postPatch = (old.postPatch or "") + ''
          substituteInPlace src/burl_ui/router_pairs.cr \
            --replace-fail 'Burl::Router::Accept.run(request, identity, client)' 'nil' \
            --replace-fail '@sign_key.allowed!(accepted.key_line, accepted.notebook)' 'nil'
        '';
      });

      # `goldenFromArg` leaves GOLDEN_DIR to the caller (the update app
      # writes into the source tree); otherwise the committed goldens
      # come from the store copy. The renderer fingerprint follows the
      # same split: written beside the caller's golden directory when
      # recording, read from the store otherwise, and simply absent --
      # which the harness reports as the fallback gate, by name -- until
      # a recording has written one and it is tracked.
      #
      # Every path here is a single-file interpolation (`${./spec/render/
      # harness.sh}`, not `${./spec/render}`), which is ticket #236's
      # second question already answered rather than left open: a Nix
      # path literal to one file copies only that file into the store, so
      # `checks.burl-ui-render` and `burl-render-census` below already
      # depend on `harness.sh`/`census.sh`/`scenarios.tsv`/`expect`/
      # `golden` one at a time, never on the whole `spec/render/` tree.
      # Editing `census.sh` does not touch this derivation's hash, and
      # editing `harness.sh` does not touch `burl-render-census`'s --
      # confirmed with `nix path-info --derivation`, not assumed. The
      # dependency already runs one way: these two checks read the
      # scripts, and nothing about the scripts depends on being read by
      # a check.
      #
      # `workers` above 1 runs the scenarios on that many workers, each on
      # its own Xvfb, then one region sweep over all of them
      # (`spec/render/parallel.sh` says how the verdict is put together).
      # Only under software GL: on the host's display, or on darwin with
      # no preamble, there is one display and so one worker. Recording
      # stays at 1, because a recording writes the renderer fingerprint
      # and that file has one writer.
      #
      # **With one worker the text must start with the command itself.**
      # `update-render-golden` writes `UPDATE_GOLDEN=1 GOLDEN_DIR=... \`
      # in front of this, and a prefix binds to the first simple command
      # it reaches: when a `render_displays=` line came first, the prefix
      # became part of that assignment, and the recording ran as a verify
      # (shellcheck's SC2034 caught it before anything was recorded). So
      # the display setup exists only for `workers` above 1, which only
      # the render check asks for, with nothing in front.
      # scenarios.tsv narrowed to `names`, in its order, or whole when null.
      # A name that is not there fails the build, naming it.
      scenariosNamed = names:
        if names == null then ./spec/render/scenarios.tsv
        else
          pkgs.runCommand "burl-render-scenarios"
            { names = lib.concatStringsSep "\n" names; passAsFile = [ "names" ]; } ''
            awk -F '\t' 'NR == FNR { if ($0 != "") want[$0] = 1; next }
              /^#/ || NF == 0 { next }
              $1 in want { print; seen[$1] = 1 }
              END { for (n in want) if (!(n in seen)) { print "no scenario " n " in scenarios.tsv" > "/dev/stderr"; bad = 1 }
                    exit bad }' "$namesPath" ${./spec/render/scenarios.tsv} > $out
          '';

      # Runs `body` with its stdout and stderr in `$out/log`, and leaves its
      # exit status in `rc`. The log is also copied to the build log as it
      # grows, a second or less behind. That is what keeps a long recording
      # alive under burl-route's stall watchdog: the watchdog kills a run
      # whose logs go unwritten for 20 minutes, and a full recording used
      # to write nothing to the build log until it ended (plan 281).
      #
      # `$out/log` is written exactly as before, straight from the body.
      # The copying is done by a follower reading the file, not by a pipe
      # through `tee`: a process the body leaves running would hold a pipe
      # open, and waiting for `tee` would then never end. `--pid` makes
      # the follower read the file to its end and exit once `follow_until`
      # is killed, so the build log is complete before the build goes on.
      loggedRun = body: ''
        : >"$out/log"
        sleep infinity &
        follow_until=$!
        tail -n +1 -f --pid="$follow_until" "$out/log" &
        follower=$!
        exec 3>&1 4>&2 >"$out/log" 2>&1
        set +e
        ${body}
        rc=$?
        set -e
        exec 1>&3 2>&4
        kill "$follow_until"
        wait "$follower" || true
      '';

      harnessInvocation = { outDir, goldenFromArg ? false, workers ? 1, scenarios ? ./spec/render/scenarios.tsv, regionSweep ? "full" }: lib.optionalString (workers > 1) ''
        render_displays="''${DISPLAY:-}"
        if [ "''${use_host_gl:-0}" != 1 ] && declare -F start_xvfb >/dev/null; then
          for _ in $(seq 2 ${toString workers}); do
            start_xvfb
            render_displays="$render_displays $started_display"
          done
        fi
      '' + ''
        SPEC_CAP_WATCH=${../nix/spec-cap-watch.sh} SPEC_CAP_MB=2048 SPEC_CAP_QUIET_S=300 \
        HARNESS=${./spec/render/harness.sh} \
        RENDER_DISPLAYS="''${render_displays:-''${DISPLAY:-}}" \
        BURL_UI="''${burl_ui:-${config.legacyPackages.plain-burl-ui}/bin/burl-ui}" \
        RENDER_GL="''${render_gl:-none}" \
        ${if goldenFromArg
          then ''RENDERER_FILE="''${golden_dir%/}.renderer"''
          else lib.optionalString (builtins.pathExists ./spec/render/golden.renderer)
            "RENDERER_FILE=${./spec/render/golden.renderer}"} \
        RENDER_RULES=${config.packages.burl-render-rules}/bin/render-rules \
        SCENARIOS=${scenarios} \
        ${lib.optionalString (regionSweep != "full") "REGION_SWEEP=${regionSweep}"} \
        EXPECT_DIR=${./spec/render/expect} \
        EXTERNAL_DIR=${./spec/render/external} \
        SEED_DIR=${./spec/render/seed} \
        IMAGE_FIXTURE=${./spec/render/fixtures/test-card.png} \
        WIDE_FIXTURE=${./spec/render/fixtures/wide-card.png} \
        FIXTURE_DIR=${./spec/render/fixtures} \
        REGION_DRAWN_CHECK=${./region-drawn-check.sh} \
        TEMPDIR_CHECK=${./spec/render/tempdir-check.sh} \
        REGIONS_CR=${./src/burl_ui/regions.cr} \
        DIFF_PIXELS=${./spec/render/diff-pixels.sh} \
        GOLDEN_COMPRESS=${./spec/render/golden-compress.sh} \
        ${lib.optionalString (!goldenFromArg) "GOLDEN_DIR=${./spec/render/golden}"} \
        OUT_DIR=${outDir} \
        bash ${./spec/render/parallel.sh} &
        # In the background and waited for, not in the foreground: `wait`
        # is interrupted by a caught signal, a foreground child is not, so
        # this is what lets `softwareGlPreamble`'s handler pass a TERM on
        # to the harness rather than leaving it orphaned. Its status is
        # still the script's: a nonzero `wait` exits under errexit.
        harness_pid=$!
        wait "$harness_pid"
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
      # ui/src/burl_ui/markdown.cr). The pin, and why its two archives
      # are copied rather than built, live in nix/cmark-gfm.nix, because
      # backend/ and burl-md/ vendor the same binding.
      cmark = import ../nix/cmark-gfm.nix { inherit pkgs; };
      cmark-gfm-src = cmark.src;
      # Crystal bindings to Clay, the layout engine burl adopts in #206.
      #
      # `fetchgit` rather than `fetchFromGitHub`, and it is the only one
      # here that is: clay-cr lives on git.sr.ht beside burl itself, and
      # `fetchFromGitHub` is a thin wrapper over `fetchzip` on GitHub's
      # tarball endpoint that sr.ht has no equivalent of. Same shape
      # otherwise -- a rev and a hash, pinned, never a branch.
      #
      # The rev is clay-cr's master at the time of vendoring, not a tag:
      # that shard has not cut one yet. Its own pin -- Clay v0.14 -- is
      # the version that actually matters here and is asserted inside
      # clay-cr's spec suite rather than restated in this file.
      clay-cr-src = pkgs.fetchgit {
        url = "https://git.sr.ht/~ninjapanzer/clay-cr";
        rev = "6c49a50c913a1420863d5007f5256aeddaf3d483";
        hash = "sha256-oTQupy0MK/GqidE9/QAIcaLb3hLHtAiXwbfU5E1SYfk=";
      };
      # The two static archives the binding links, nixpkgs' prebuilt ones
      # -- the simple `crystal-sqlite3` precedent, not the `raygui-lib`
      # one below (nix/cmark-gfm.nix).
      vendorCmarkArchives = cmark.archives;
      # Clay's archive, compiled here rather than copied from anywhere.
      #
      # This looks like `vendorCmarkArchives` above and is the opposite
      # case, which is the thing to get right before editing it. cmark-gfm
      # is a real C library nixpkgs already builds, so the shortcut there
      # is to drop nixpkgs' `.a` into the path the binding names and never
      # run the shard's postinstall. **Clay is header-only and there is no
      # `pkgs.clay`** -- nothing anywhere ships an artifact to copy. So the
      # postinstall's work has to actually happen, and `ext/Makefile` is
      # what does it: one translation unit, no dependencies beyond libc, no
      # `-I` and no pkg-config. `gnumake` on `nativeBuildInputs` is the
      # whole cost, and it is not on a bare PATH here (clay-cr's own flake
      # carries the same note, having been bitten by it).
      #
      # `make -C lib/clay-cr/ext`, not a hand-written `cc` line, because
      # `src/clay_cr/lib_clay.cr` names `../../ext/libclay.a` relative to
      # itself in its `@[Link(ldflags:)]` -- so the archive has to land at
      # exactly that path, and the Makefile is where that agreement is
      # written down. It also carries `-fPIC`, without which a Crystal PIE
      # fails to link against the archive with a relocation error that
      # reads like a toolchain fault.
      #
      # The `chmod` is the same one `vendorCmarkArchives` needs and for the
      # same reason: `cp -r` out of the store brings the store's read-only
      # bits with it, and `make` writes `clay.o` and `libclay.a` into that
      # directory.
      buildClayArchive = ''
        chmod -R u+w lib/clay-cr
        make -C lib/clay-cr/ext
      '';
      # backend/ and raylib-widgets/, as the shard.yml `path:` dependencies
      # expect — a plain directory copy, nothing to fetch. ADR-0012
      # flagged backend/'s as the one thing its packaging note didn't
      # resolve ahead of time; this is that resolution, now covering both
      # path deps the same way.
      #
      # All seven land in ui/'s own top-level lib/, flat, not nested under
      # lib/burl-backend/lib/ — verified by running `shards install` for
      # real and inspecting the result: shards always flattens transitive
      # dependencies into the root project's lib/, regardless of which
      # shard actually declared them.
      #
      # `lib/cmark`, not `lib/cmark-gfm`: shards installs a dependency
      # under the *shard's own* name, and cr-cmark-gfm names itself
      # `cmark`. `require "cmark"` resolves against that directory name.
      #
      # `lib/clay-cr` is the same rule and lands somewhere less
      # convenient. That shard names itself `clay-cr` while its entry file
      # is `src/clay_cr.cr`, and Crystal resolves a bare `require "x"` by
      # trying `x.cr`, `x/x.cr` and `x/src/x.cr` only -- so **neither
      # `require "clay-cr"` nor `require "clay_cr"` resolves** against the
      # tree `shards install` produces. `require "clay-cr/clay_cr"` does,
      # and is what ui/ uses. Checked by compiling all four spellings, not
      # reasoned about. The directory stays `clay-cr` regardless: matching
      # what `shards install` really writes is the property that keeps
      # `just spec ui` and `nix flake check` building the same tree.
      # Split in two at #280, and the split is the fix rather than the
      # tidying. Three derivations here vendored siblings: this one, and
      # `burl-ui-spec`/`burl-body-frame-bench`, which hand-copied the
      # same list minus raylib-cr because neither links any raylib. Two
      # of the three were therefore a *copy* of this list rather than a
      # use of it, so adding `lib/todotxt` here reached one of them and
      # the other two failed at `require "todotxt"` -- pointing at
      # `lib/burl-backend/src/burl.cr`, a file that had not changed, for
      # a shard sitting in the checkout.
      #
      # So the shared part is named and the raylib-cr part wraps it. The
      # next sibling shard is then one line in one place, which is what
      # the old shape only looked like.
      # `backend/shards.nix`'s own vendoring, for `checks.burl-unreachable`
      # below: the backend has to type-check too, and it needs db,
      # sqlite3, cmark and todotxt. Imported rather than restated --
      # `backend/flake-module.nix` argues at length against a second copy
      # of that list, and this is exactly the second copy it means.
      backendVendorShards = (import ../backend/shards.nix { inherit pkgs lib; }).vendorShards;
      # openssl_ext, from the same import: the backend's identity code
      # verifies Ed25519 signatures with it (plan 411, ID1-ROOT), and shards
      # flattens a transitive dependency into ui/'s own lib/.
      openssl-ext-src = (import ../backend/shards.nix { inherit pkgs lib; }).openssl-ext-src;
      vendorShardsHeadless = ''
        mkdir -p lib/burl-backend lib/raylib-widgets lib/raylib-compose lib/plantuml lib/todotxt lib/burl-otel lib/burl-md lib/burl-recipe lib/db lib/sqlite3 lib/cmark lib/clay-cr lib/openssl_ext
        cp -r ${backendSrc}/. lib/burl-backend/
        cp -r ${widgetsSrc}/. lib/raylib-widgets/
        cp -r ${composeSrc}/. lib/raylib-compose/
        cp -r ${plantumlSrc}/. lib/plantuml/
        cp -r ${todotxtSrc}/. lib/todotxt/
        cp -r ${burlOtelSrc}/. lib/burl-otel/
        cp -r ${burlMdSrc}/. lib/burl-md/
        cp -r ${burlRecipeSrc}/. lib/burl-recipe/
        cp -r ${crystal-db-src}/. lib/db/
        cp -r ${crystal-sqlite3-src}/. lib/sqlite3/
        cp -r ${cmark-gfm-src}/. lib/cmark/
        cp -r ${clay-cr-src}/. lib/clay-cr/
        cp -r ${openssl-ext-src}/. lib/openssl_ext/
      '' + vendorCmarkArchives + buildClayArchive;
      vendorShards = ''
        mkdir -p lib/raylib-cr
        cp -r ${raylib-cr-src}/. lib/raylib-cr/
      '' + vendorShardsHeadless;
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
      # resvg, the SVG rasteriser (plan 418, #260), linked STATICALLY
      # (Paul, 2026-10-11). nixpkgs' `resvg` ships `libresvg.a` beside
      # `libresvg.so` in one directory, and `svg_raster.cr`'s `@[Link]`
      # names the archive (`-l:libresvg.a`), so this path is searched at
      # link time only and never reaches the binary's closure. Measured
      # 2026-10-14 on 0.48.0: a probe linked this way needs pthread, dl, m,
      # gcc_s, gc and libc at run time, and no resvg.
      #
      # **Patched, so it is built here rather than fetched** (plan 418;
      # Paul, 2026-10-14: an SVG never loads a local file, and a
      # build-time Rust toolchain is accepted for it): one C
      # function, `resvg_options_refuse_external_images`, sets usvg's
      # string href resolver to resolve nothing. Its default reads any
      # non-`data:` href off disk as a file path, and resvg's C API gives
      # no other way to refuse that. No crate is added, so the vendored
      # Cargo.lock and its hash are nixpkgs' own.
      resvgRefusing = pkgs.resvg.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [ ./resvg-refuse-external-images.patch ];
      });
      resvgLib = "${resvgRefusing}/lib";
      # Darwin links this copy instead: Rust's compiler_builtins made weak,
      # so ld64 keeps Crystal's own 128-bit helpers rather than refusing
      # `___umodti3` as a duplicate (plan 282, Mac run of 2026-10-15).
      # resvg-weak-builtins.nix has the measurement. Never evaluated on Linux.
      #
      # x86_64-darwin links resvg's archive as it is (the Intel trial, plan
      # 282). Measured 2026-11-20 on the archive the Mac built from rustc
      # 1.95.0 and resvg 0.47.0: `___umodti3` is weak there, as is every one
      # of the 21 names Crystal's src/crystal/compiler_rt defines. The 24
      # symbols that are not weak are private-extern float builtins and
      # anonymous constants, none of which Crystal defines. So ld64 has no
      # duplicate to refuse, and the premise of resvg-weak-builtins.nix, that
      # `___umodti3` is strong, belongs to aarch64 alone, which is why that
      # script stopped with "re-measure". If burl-ui's link on Intel ever
      # reports a duplicate symbol, re-measure with that script's `strong`.
      resvgDarwinArchive =
        if pkgs.stdenv.hostPlatform.isx86_64
        then "${resvgRefusing}/lib/libresvg.a"
        else "${import ./resvg-weak-builtins.nix { inherit (pkgs) runCommand llvm; } resvgRefusing}/lib/libresvg.a";
    in
    {
      devShells.ui = pkgs.mkShell ({
        # A per-worktree CRYSTAL_CACHE_DIR, as `just` exports (plan 281, 121).
        shellHook = builtins.readFile ../nix/crystal-cache-hook.sh;
        # `gnumake` is not on a bare NixOS PATH, and two separate things
        # here want it: cr-cmark-gfm's postinstall, and clay-cr's, which
        # is the one that has to actually succeed (`make -C ext` is the
        # only thing that produces `ext/libclay.a`, and there is no
        # prebuilt Clay anywhere to fall back on). Without it a
        # `shards install` in this shell fails with `make: command not
        # found`, which reads like a broken Makefile.
        packages = with pkgs; [ crystal shards raylib raygui sqlite cmark-gfm pkg-config gnumake ]
          # hunspell for `crystal spec`/`crystal run` in this shell
          # (ADR-0022): `spell.cr` links it through pkg-config, so the
          # `.dev` output carrying `hunspell.pc` has to be here and not
          # just the library.
          ++ hunspellInputs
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
        LIBRARY_PATH = "${pkgs.raylib}/lib:${raygui-lib}/lib:${resvgLib}:${pkgs.sqlite.out}/lib:${pkgs.cmark-gfm}/lib";
        C_INCLUDE_PATH = "${pkgs.raylib}/include:${pkgs.raygui}/include:${pkgs.sqlite.dev}/include:${pkgs.cmark-gfm}/include";
        # Same font the packaged binary bakes in, so `crystal run
        # src/ui.cr` in this shell renders identically instead of
        # silently dropping to raylib's built-in bitmap font. Read here
        # at *compile* time by the `{{ env(...) }}` macro in
        # burl_ui/fonts.cr for `crystal build`, and at *runtime* by the
        # ENV lookup for `crystal run` -- one variable covers both,
        # which is why it is set on the shell rather than only on the
        # build.
        BURL_UI_FONT_PATH = uiFontPath;
        BURL_PLANTUML_DOT = uiPlantumlDot;
        BURL_UI_FONT_BOLD_PATH = uiBoldFontPath;
        BURL_UI_FONT_OBLIQUE_PATH = uiObliqueFontPath;
        BURL_UI_FONT_BOLD_OBLIQUE_PATH = uiBoldObliqueFontPath;
        BURL_UI_FONT_MONO_PATH = uiMonoFontPath;
        BURL_UI_FALLBACK_FONT_DIR = burlFontsDir;
        # Same one-variable-covers-both arrangement as the fonts: read at
        # compile time by the `{{ env(...) }}` macro in burl_ui/spell.cr,
        # and at runtime by `Spell.default_path`.
        BURL_UI_DICT_PATH = hunspellDictPath;
      } // lib.optionalAttrs isLinux {
        # A `crystal run src/ui.cr` in this shell needs the same vendor
        # library the wrapped package gets, or it dies at InitWindow.
        LD_LIBRARY_PATH = glLibPath;
        # Same ibus/XIM fix `packages.burl-ui`'s wrapper applies -- see
        # the long comment there. A `crystal run` from this devShell is
        # exactly as real-input-facing as the packaged binary, so it
        # needs the same fix, not just the packaged path.
        LC_ALL = "C";
      } // lib.optionalAttrs isDarwin {
        # As on `packages.burl-ui`: svg_raster.cr's darwin link names it.
        BURL_RESVG_ARCHIVE = resvgDarwinArchive;
      });

      # burl-ui(1) as the in-app Help draws it: `docs/man/burl-ui.1.scd`
      # through `scdoc | mandoc -T utf8`, backspace overstrikes removed
      # and tabs expanded. Built once here so `packages.burl-ui`,
      # `checks.burl-ui-spec` and the mutation runner (`mutation/run.sh`,
      # which runs `crystal spec` in the dev shell and so never meets a
      # buildPhase) all copy the one file to `ui/generated/`.
      #
      # The backspace is built with `printf` rather than `\x08`, a GNU sed
      # extension; `expand -t8` stands in for `col -bx`. Byte-identical to
      # `col -bx` on Linux (2767 bytes, `cmp` clean), measured when this
      # line was written inline in `packages.burl-ui`.
      packages.burl-ui-help-text = pkgs.runCommand "burl-ui-help.txt"
        { nativeBuildInputs = [ pkgs.scdoc pkgs.mandoc ]; } ''
        bs=$(printf '\010')
        scdoc < ${../docs/man/burl-ui.1.scd} | mandoc -T utf8 \
          | sed "s/.$bs//g" | expand -t8 > $out
      '';

      # The router window's frames, drawn for a person to review and copy into
      # spec/router-render/golden/ (plan 1629, ROUTER-4a): the same run as
      # `checks.burl-router-render`, in `record` mode, which compares nothing.
      packages.burl-router-render-record = pkgs.runCommand "burl-router-render-record"
        { nativeBuildInputs = renderDeps; } ''
        export HOME=$TMPDIR
        export LIBGL_DRIVERS_PATH="${pkgs.mesa}/lib/dri"
        export LIBGL_ALWAYS_SOFTWARE=1
        export GOLDEN_COMPRESS=${./spec/render/golden-compress.sh}
        export DIFF_PIXELS=${./spec/render/diff-pixels.sh}
        bash ${./spec/router-render/run.sh} ${routerClient}/bin/burl-router ${./spec/router-render} $out record
      '';

      # The presses pass against the real window, exiting 0 whatever it found, so a failed run still leaves its log and its shots to read:
      # `nix build .#burl-router-presses-evidence`. `checks.burl-router-presses` is the same run that fails.
      packages.burl-router-presses-evidence = routerPresses {
        window = config.legacyPackages.plain-burl-ui; strict = false; name = "burl-router-presses-evidence";
      };

      # The pass ten times in a row, for the flake that cost a batch a red (a key's "last synced" minute rolling over
      # between two frames): `nix build .#burl-router-presses-stress`. Not a check; it is how a fix is proved.
      packages.burl-router-presses-stress = routerPresses {
        window = config.legacyPackages.plain-burl-ui; strict = true; name = "burl-router-presses-stress"; runs = 10;
      };

      # The same under load: twice as many busy loops as CPUs beside each pass, five passes in a row.
      packages.burl-router-presses-loaded = routerPresses {
        window = config.legacyPackages.plain-burl-ui; strict = true; name = "burl-router-presses-loaded"; runs = 5; burners = 24;
      };

      # A function of the version it reports and the burl-backend it links,
      # so `packages.burl-ui` is the installable build (`burlStamp`, with the
      # installable backend) and `legacyPackages.plain-burl-ui` the one checks
      # run (`burlVersion`): flake.nix says why.
      packages.burl-ui = config.legacyPackages.burlUiAt {
        burlVersion = burlStamp; burlBackend = config.packages.burl-backend;
      };
      legacyPackages.plain-burl-ui = config.legacyPackages.burlUiAt {
        inherit burlVersion; burlBackend = config.legacyPackages.plain-burl-backend;
      };
      legacyPackages.burlUiAt = { burlVersion, burlBackend }: pkgs.stdenv.mkDerivation ({
        pname = "burl-ui";
        version = burlVersion;
        # `assets/` on top of the code because the installPhase below is
        # the one that reads it -- burl.desktop, burl.svg, burl-mime.xml
        # on Linux and Info.plist on darwin. Nothing under `spec/` or
        # `bench/` is opened by either phase (ticket #168).
        src = uiSrc (uiCode ++ [ ./assets ]);
        # `librsvg` is build-only: the installPhase rasterises the icon
        # into hicolor's fixed sizes, and nothing needs it at run time.
        # `pkg-config` is how `spell.cr`'s `@[Link]` finds hunspell --
        # nixpkgs ships no unversioned `libhunspell.so`, so the bare
        # library name does not link and `hunspell.pc` is what knows the
        # versioned one.
        # `gnumake` builds clay-cr's `ext/libclay.a` in the sandbox --
        # header-only C, so there is nothing prebuilt to copy. See
        # `buildClayArchive`.
        nativeBuildInputs = [ pkgs.crystal pkgs.makeWrapper pkgs.pkg-config pkgs.gnumake pkgs.scdoc pkgs.mandoc ]
          ++ lib.optionals isLinux [ pkgs.librsvg ];
        buildInputs = [ pkgs.raylib pkgs.sqlite pkgs.cmark-gfm ] ++ hunspellInputs;
        LIBRARY_PATH = "${raygui-lib}/lib:${resvgLib}:${pkgs.cmark-gfm}/lib";
        C_INCLUDE_PATH = "${pkgs.cmark-gfm}/include";
        buildPhase = ''
          ${vendorShards}
          # Read by the `{{ env("BURL_UI_FONT_PATH") }}` macro in
          # burl_ui/fonts.cr *during* this compile, not at run time --
          # the value ends up as a string literal in the binary. Nothing
          # consults this variable when burl-ui runs (though the same
          # name in the runtime environment does act as an override; see
          # `Fonts.default_path`).
          export BURL_UI_FONT_PATH=${uiFontPath}
          # The pinned Graphviz `dot`, baked in the same way, for state
          # and C4 fences (plan 1591 slice 4; `uiPlantumlDot` above).
          export BURL_PLANTUML_DOT=${uiPlantumlDot}
          # The bold face, baked in the same way and for the same
          # reasons (ticket #64). Missing or unreadable degrades to the
          # regular face at load, so a build without this still runs --
          # headings just stop having weight again.
          export BURL_UI_FONT_BOLD_PATH=${uiBoldFontPath}
          # The oblique pair (ticket #96), same arrangement. Missing or
          # unreadable degrades to the regular and bold faces at load, so
          # a build without these still runs -- emphasis just goes back
          # to being colour-only.
          export BURL_UI_FONT_OBLIQUE_PATH=${uiObliqueFontPath}
          export BURL_UI_FONT_BOLD_OBLIQUE_PATH=${uiBoldObliqueFontPath}
          export BURL_UI_FONT_MONO_PATH=${uiMonoFontPath}
          # The fallback glyphs' files (plan note 255 slice 2), baked in
          # the same way, so `burl-fonts` is in the runtime closure.
          # Missing degrades to the DejaVu-only atlas, where ツ and ಠ
          # draw as `?` as they did before.
          export BURL_UI_FALLBACK_FONT_DIR=${burlFontsDir}
          # Same compile-time-macro arrangement as the font path above,
          # read by `{{ env("BURL_VERSION") }}` in burl_ui/version.cr.
          # Unset outside nix on purpose -- an unpackaged `crystal build`
          # reports `dev`, which is true.
          export BURL_VERSION=${burlVersion}
          # Read by `{{ env("BURL_UI_DICT_PATH") }}` in burl_ui/spell.cr,
          # on the same compile-time terms as the fonts above (ADR-0022).
          # Unset outside nix on purpose: `Spell::Checker.open` answers
          # nil for an empty path and burl runs with no spellcheck rather
          # than refusing to start.
          export BURL_UI_DICT_PATH=${hunspellDictPath}
          # #352: `App::HELP_TEXT`'s `{{ read_file(...) }}` needs this
          # file to exist before `crystal build` runs -- it is generated
          # here rather than committed, so the in-app viewer and
          # `docs/man/burl-ui.1.scd` (#350) can never drift, and so a
          # sandboxed runtime binary never needs `mandoc`/`col` itself.
          # `mandoc -T utf8` still carries **overstrike**, and the two
          # lines below are what remove it. This comment used to say the
          # opposite -- that `-T utf8` "emits plain bytes with no
          # overstrike or escape sequences either way" and that stripping
          # was "cheap insurance" -- and that was wrong in the direction
          # that matters: it described a load-bearing step as decorative,
          # which is an invitation to delete it. Measured on this file
          # (2026-09-08, mandoc from the pinned nixpkgs):
          #
          #     mandoc -T utf8            3687 bytes, 460 backspaces on 35 lines
          #     overstrike stripped       2767 bytes, 0 backspaces
          #
          # Those 460 bytes would go straight into `App::HELP_TEXT`, and
          # **no check would catch them**: `burl-help-keys` asserts every
          # documented chord has a binding and the render goldens assert
          # what is drawn, and a backspace is a perfectly drawable
          # codepoint that simply makes the help text wrong.
          #
          # `sed` + `expand` rather than `col -bx` (#471). `col` is
          # `util-linux`, whose Darwin build ships a reduced tool set
          # without it -- `nix build .#burl-ui` failed on a Mac with
          # `col: command not found`. `sed` and `expand` are stdenv
          # everywhere, so `pkgs.util-linux` leaves both this derivation
          # and `checks.burl-ui-spec`, which generates the same file the
          # same way.
          #
          # The backspace is built with `printf` rather than written as
          # `\x08`, which is a **GNU sed extension**: nixpkgs' stdenv
          # provides GNU sed on Darwin so `\x08` would probably work, and
          # "probably" is not something this build should depend on when
          # a POSIX form costs one line. `expand -t8` reproduces `col`'s
          # `-x`; there are zero tabs in the output today, so it is here
          # for the reason `-x` was.
          #
          # Verified byte-identical to `col -bx` on Linux: 2767 bytes,
          # `cmp` clean, for this form and for the `\x08` and `perl`
          # variants alike.
          mkdir -p generated
          cp ${config.packages.burl-ui-help-text} generated/burl-ui-help.txt
          crystal build src/ui.cr -o burl-ui --release
          # The router window (ADR-0058): a second target of this shard on
          # the same theme, fonts and widget shards, so it compiles here
          # with the same baked-in paths.
          crystal build src/router.cr -o burl-router --release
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

          # #350: the man page's own source lives in docs/man/, outside
          # this module's uiSrc -- interpolated directly the same way
          # `packages.burl-render-rules` pulls in a single file from
          # outside its own narrowed src, rather than widening uiSrc for
          # one file that is not Crystal source.
          mkdir -p $out/share/man/man1
          scdoc < ${../docs/man/burl-ui.1.scd} > $out/share/man/man1/burl-ui.1

          # The storage CLI comes with burl (Paul, 2026-12-04): a router is
          # `burl-backend router`, and an install with nothing else should be
          # able to run one. These are links to packages.burl-backend, not
          # copies, so a profile that also lists burl-backend gets the same
          # file twice, which buildEnv accepts (checks.burl-package-overlap).
          ln -s ${burlBackend}/bin/burl-backend $out/bin/burl-backend
          # stdenv gzips man pages, so the file is burl-backend.1.gz there; the glob takes whichever name it has.
          ln -s ${burlBackend}/share/man/man1/burl-backend.1* $out/share/man/man1/
        '' + lib.optionalString isLinux ''
          cp burl-ui $out/bin/
          wrapProgram $out/bin/burl-ui \
            --prefix LD_LIBRARY_PATH : "${glLibPath}" \
            --set LC_ALL C
          cp burl-router $out/bin/
          wrapProgram $out/bin/burl-router \
            --prefix LD_LIBRARY_PATH : "${glLibPath}" \
            --set LC_ALL C

          # XDG desktop integration, so `home.packages` is enough to put
          # burl in a menu -- home-manager already collects
          # `share/applications` and `share/icons` out of a package's
          # output, so nothing has to be configured on the consumer's
          # side beyond installing this.
          #
          # `burl`, not `burl-ui`, everywhere a person sees it: the `-ui`
          # suffix distinguishes this package from `burl-backend` and
          # `burl-mcp` inside the flake and means nothing outside it. The
          # binary keeps its name (it is what `meta.mainProgram` and
          # every script here refer to) and gains a `burl` alias beside
          # it, made *after* wrapProgram so the symlink resolves to the
          # wrapper rather than to the unwrapped binary.
          ln -s burl-ui $out/bin/burl

          # `@exec@` becomes the bare command name, never `$out/bin/burl`
          # (plan 282, BUG DESKTOPPIN). A menu reads this entry once and
          # keeps it, and a profile upgrade is a symlink swap it does not
          # see, so an entry naming this build kept launching it after
          # the profile moved on: 1.77.1 opened a notebook 1.80.2 had
          # upgraded (2026-12-04). A bare name is looked up on PATH at
          # launch, so it runs whatever the profile holds then.
          #
          # PATH has the profile wherever a menu can see this entry: the
          # entry reaches a menu through `<profile>/share` on
          # XDG_DATA_DIRS, and nix's own nix.sh and nix-daemon.sh export
          # that and `<profile>/bin` on PATH together (read off nix
          # 2.34.8); NixOS's session does the same for every profile
          # (measured on a Budgie panel, 2026-12-05). TryExec is bare too,
          # so a session without burl on PATH hides the entry rather than
          # showing one that cannot start.
          install -Dm644 assets/burl.desktop $out/share/applications/burl.desktop
          substituteInPlace $out/share/applications/burl.desktop \
            --subst-var-by exec burl

          # The router window's launcher (v1.77.1): "burl router" in the menu, with burl's icon. Autostart is
          # the systemd user unit's job (nix/router-unit), not an XDG autostart entry, so this entry only
          # opens the window. A bare name for the same reason as burl's, above.
          install -Dm644 assets/burl-router.desktop $out/share/applications/burl-router.desktop
          substituteInPlace $out/share/applications/burl-router.desktop \
            --subst-var-by exec burl-router

          # Scalable is what a modern menu actually reads; the raster
          # sizes are the fallback for anything that still asks hicolor
          # for a fixed pixel size. 16 is included deliberately even
          # though it is the worst case -- see the note in burl.svg about
          # why the artwork is two rings rather than three.
          install -Dm644 assets/burl.svg \
            $out/share/icons/hicolor/scalable/apps/burl.svg
          for size in 16 24 32 48 64 128 256; do
            install -d $out/share/icons/hicolor/''${size}x''${size}/apps
            rsvg-convert -w $size -h $size assets/burl.svg \
              -o $out/share/icons/hicolor/''${size}x''${size}/apps/burl.png
          done

          # Makes a file manager offer burl for a .burl, and gives the
          # file its own icon rather than SQLite's generic one.
          install -Dm644 assets/burl-mime.xml \
            $out/share/mime/packages/burl.xml

          # #520: **the two files above are declarations, and on a
          # `nix profile` install nobody compiles them.** home-manager
          # collects `share/applications` and `share/icons` and compiles
          # the mime database; `nix profile` symlinks the output and
          # runs no activation hooks, so `share/mime/packages/burl.xml`
          # stays a source file and `application/x-burl` never exists.
          # Reproduced in an isolated profile -- a `.burl` reads as
          # `application/vnd.sqlite3` there, identically to a machine
          # with burl not installed at all.
          #
          # The database is **not** compiled here, and that is measured
          # rather than a preference: `shared-mime-info` ships
          # `share/mime/mime.cache` itself, so a second provider
          # collides in `buildEnv` -- and with it installed alongside,
          # the profile's cache becomes a symlink to *its* prebuilt one,
          # which knows nothing about burl. The profile's cache is stale
          # with respect to its own `packages/` directory either way.
          #
          # So the compilation is a step the person runs once, into
          # `XDG_DATA_HOME`, which is searched unconditionally. See the
          # script's own header for the full argument and for what was
          # left unmeasured.
          install -Dm755 ${./register-desktop.sh} $out/bin/burl-register-desktop
          substituteInPlace $out/bin/burl-register-desktop \
            --subst-var-by prefix "$out" \
            --subst-var-by store_dir "${builtins.storeDir}" \
            --subst-var-by update_mime_database \
              "${pkgs.shared-mime-info}/bin/update-mime-database" \
            --subst-var-by update_desktop_database \
              "${pkgs.desktop-file-utils}/bin/update-desktop-database"
        '' + lib.optionalString isDarwin ''
          # The macOS counterpart of the XDG block above -- a different
          # shape rather than a translation of the same one. Linux
          # scatters desktop integration across the prefix
          # (share/applications for the launcher, share/icons for the
          # artwork, share/mime for the type) and a session daemon
          # collects it. macOS has no equivalent of any of those
          # directories: the launcher, the icon and the type declaration
          # all live *inside* burl.app, and that bundle directory is the
          # only thing the system is ever told about. So nothing goes into
          # $out/share here, and $out/Applications is the conventional
          # place for it -- a profile symlinks every top-level directory
          # of the output, so this lands at
          # ~/.nix-profile/Applications/burl.app.
          #
          # **That is not the same as being installed**, and an earlier
          # version of this comment claimed it was: Finder, Spotlight and
          # the Dock do not look in ~/.nix-profile, so a plain `nix
          # profile install` on a Mac gives a working `burl-ui` on PATH
          # and nothing a person can double-click. `nix run
          # .#install-macos-app` is the step that closes that gap, and it
          # exists precisely because nix has no story here.
          app=$out/Applications/burl.app
          mkdir -p $app/Contents/MacOS $app/Contents/Resources

          # The binary lives in the bundle and $out/bin points *at* it,
          # not the reverse. macOS decides whether a running process is an
          # application by walking up from its executable's resolved path
          # looking for Contents/Info.plist -- so with the real file here,
          # `burl-ui` typed at a terminal is still the bundled app (its
          # own name and icon in the Dock and the menu bar, and a window
          # that can take keyboard focus on the first click), while a
          # bundle whose MacOS/burl was a symlink back into $out/bin would
          # be none of those things.
          cp burl-ui $app/Contents/MacOS/burl

          # The router window (ROUTER-9): not part of burl.app, which is for the notebook. It is built here beside
          # burl-ui and left in libexec for `burl-dist-macos` to put in its own app, `burl router.app`
          # (nix/dist/flake-module.nix), as Paul ruled ("It's a second app", 2026-11-22).
          install -Dm755 burl-router $out/libexec/burl-router

          install -Dm644 assets/Info.plist $app/Contents/Info.plist
          substituteInPlace $app/Contents/Info.plist \
            --subst-var-by version ${lib.head (lib.splitString "-" burlVersion)}
          install -Dm644 ${config.packages.burl-icns} \
            $app/Contents/Resources/burl.icns

          # Eight bytes of 1990s Mac OS that LaunchServices still reads
          # before it parses the plist. Modern macOS does not need it, a
          # few archive and file-copy paths still notice its absence, and
          # it costs nothing.
          printf 'APPL????' > $app/Contents/PkgInfo

          # Both names, for the same reason the Linux block makes a `burl`
          # symlink beside `burl-ui`: the -ui suffix is a flake-internal
          # distinction from burl-backend and burl-mcp. `burl-ui` stays
          # because it is what meta.mainProgram names and what every
          # script in this repo calls.
          ln -s ../Applications/burl.app/Contents/MacOS/burl $out/bin/burl-ui
          ln -s ../Applications/burl.app/Contents/MacOS/burl $out/bin/burl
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
          # The GL vendor-path wrapper above is `isLinux`-gated and simply
          # does not apply on darwin, where raylib goes through Cocoa
          # (`ui/gl.nix`). aarch64-darwin is claimed here so that
          # `nix profile install` will resolve at all on a Mac — without
          # it nix refuses with "not available on the requested
          # hostPlatform", which is a hard stop rather than a warning.
          #
          # This is a weaker claim than the rest of `meta`: the darwin
          # build has been exercised, but the render goldens are pinned to
          # llvmpipe and cannot run there (ui/spec/render/README.md), so
          # `nix run .#verify-render` on a real Mac is the only coverage
          # that path has. x86_64-darwin is listed so the Intel trial
          # (plan 282) can build at all; nothing has run on an Intel Mac,
          # so that is not a promise, and the root flake says why that
          # system takes a different nixpkgs.
          platforms = lib.platforms.linux ++ [ "aarch64-darwin" "x86_64-darwin" ];
        };
      } // lib.optionalAttrs isDarwin {
        # A mkDerivation ARGUMENT, inside the parens, so it reaches the builder
        # (an attr `//`-ed onto the result never does). Read by
        # `{{ env("BURL_RESVG_ARCHIVE") }}` in burl_ui/svg_raster.cr
        # at compile time: ld64 has no `-l:<file>`, so darwin links the
        # archive by path, the weak-builtins copy (`resvgDarwinArchive`).
        # Linux keeps `-l:libresvg.a` off LIBRARY_PATH.
        BURL_RESVG_ARCHIVE = resvgDarwinArchive;
      });

      # `nix run`/`nix profile install`/`home.packages` with no attribute
      # named. The UI is the thing a person installs, and it carries
      # bin/burl-backend, the storage CLI, with it. `burl-mcp` stays its own
      # package, and `burl-render-rules` is test tooling.
      packages.default = config.packages.burl-ui;
      apps.default = {
        type = "app";
        program = lib.getExe config.packages.burl-ui;
      };

      # `nix run .#burl-router` opens the router window (v1.77.1). Linux has the launcher in bin/; darwin
      # leaves the window's binary in libexec/ for burl router.app, and runs it from there, unbundled.
      apps.burl-router = {
        type = "app";
        program =
          if isDarwin then "${config.packages.burl-ui}/libexec/burl-router"
          else "${config.packages.burl-ui}/bin/burl-router";
      };

      # burl.app's icon, built on every system rather than only on darwin
      # -- it is rsvg and shell, it depends on nothing Apple, and building
      # it from Linux is the only way the format can be checked at all on
      # the machine this flake is mostly developed on. See ui/icns.nix for
      # why the container is assembled by hand instead of with png2icns.
      packages.burl-icns = import ./icns.nix {
        inherit lib pkgs;
        svg = ./assets/burl.svg;
        version = burlVersion;
      };

      # `nix build` leaves burl.app in the store, which is read-only and
      # is not a directory Finder, Spotlight or the Dock look in. Getting
      # it into /Applications is a copy, and this is that copy:
      #
      #   nix run .#install-macos-app                 # /Applications
      #   nix run .#install-macos-app -- ~/Applications
      #
      # A copy rather than a symlink on purpose. macOS reads a bundle as a
      # unit -- Finder's icon, Spotlight's index, LaunchServices' registry
      # -- and a symlink into /nix/store makes the app's identity the
      # store path, so every rebuild registers a *different* application
      # and the old one lingers in "Open With". The cost is that upgrading
      # means running this again, which `nix profile install` (which links
      # $out/Applications into ~/Applications for you) avoids.
      #
      # Not gated on isDarwin: an app that only exists on darwin cannot be
      # listed, evaluated or read from Linux, and one `uname` line buys
      # back a clear message instead of a missing attribute.
      #
      # The script is ui/install-macos-app.sh, with the two store paths put in. Since v1.77.1 it copies
      # `burl router.app` beside burl.app; until then it copied burl.app alone.
      apps.install-macos-app.program = lib.getExe (pkgs.writeShellApplication {
        name = "burl-install-macos-app";
        runtimeInputs = [ pkgs.coreutils pkgs.bash ];
        text = ''
          BURL_INSTALL_APPS="burl router" exec bash ${installMacosAppScript} "$@"
        '';
      });

      # `nix run .#install-router` (v1.77.1): the router, and only the router, where the start menu or
      # Finder can find it. On a Mac that copies `burl router.app` into /Applications (or the directory
      # named), a real copy as install-macos-app makes. On Linux it registers the router window's desktop
      # entry and burl's icon under ~/.local/share, pointing at a link kept as a garbage-collection root
      # rather than at a store path (ui/install-router-linux.sh).
      apps.install-router.program = lib.getExe (pkgs.writeShellApplication {
        name = "burl-install-router";
        runtimeInputs = [ pkgs.coreutils pkgs.bash pkgs.gnused pkgs.findutils pkgs.desktop-file-utils pkgs.nix ];
        text = ''
          if [ "$(uname -s)" = Darwin ]; then
            BURL_INSTALL_APPS=router exec bash ${installMacosAppScript} "$@"
          fi
          exec bash ${installRouterLinuxScript} "$@"
        '';
      });

      # The region-rule checker (ADR-0013). Its own package rather than a
      # second binary in burl-ui, because it deliberately shares nothing
      # with the UI: no raylib, no raylib-cr vendoring, no GPU, no
      # display. It inspects a rendered frame from the outside, and
      # building it that way is what keeps it honest — it cannot acquire
      # a dependency on the code it is judging.
      # `crystal docs` over the app shell.
      #
      # Expect a lopsided result, and that is correct rather than a
      # shortfall: `crystal docs` documents public API only, and the
      # `app_*.cr` files are roughly three-fifths `private def` -- 330
      # against 228 when this merge landed, recounted rather than carried
      # across, since both sides of it held a different stale pair (189
      # against 105 on master, from #168; 216 against 136 on the shader
      # branch). `App` has no external
      # consumers -- everything reaches it through the frame loop in
      # `ui.cr` -- so what surfaces here is the genuinely public
      # surface: `Autosaver`, `EditController`, `Regions`, `RichText`,
      # `Settings`, `FileBrowser` and the rest of the raylib-free
      # models, which is exactly the set `docs/design/0004-bounded-
      # contexts.md` is about.
      #
      # Full `vendorShards`, because analysis follows every `require`
      # including raylib-cr's.
      packages.burl-ui-docs = pkgs.stdenv.mkDerivation {
        pname = "burl-ui-docs";
        version = burlVersion;
        # `crystal docs` documents the public API under `src/` and reads
        # nothing else in the tree (ticket #168).
        src = uiSrc uiCode;
        nativeBuildInputs = [ pkgs.crystal pkgs.gnumake ];
        buildPhase = ''
          export HOME=$TMPDIR
          ${vendorShards}
          crystal docs --no-color \
            --project-name=burl-ui \
            --project-version=${burlVersion} \
            --output=generated-docs
        '';
        installPhase = ''
          mkdir -p $out
          cp -r generated-docs/. $out/
        '';
      };

      # #239's first open question, decided: this used to take
      # `src = ./spec/render`, the whole directory, to compile one file
      # out of it. `rules.cr` requires only `"json"` (stdlib, checked by
      # grep -- no local `require`), so nothing else in the directory is
      # ever read here either. `dontUnpack` plus a single `${./spec/render/
      # rules.cr}` interpolation is the same shape `harnessInvocation` and
      # `burl-render-census` already use for `harness.sh`/`census.sh`/
      # `scenarios.tsv`: the dependency runs one way, on one file, and
      # that is now visible in the expression instead of implied by what
      # `buildPhase` happens to open.
      packages.burl-render-rules = pkgs.stdenv.mkDerivation {
        pname = "burl-render-rules";
        version = burlVersion;
        dontUnpack = true;
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = ''
          export HOME=$TMPDIR
          cp ${./spec/render/rules.cr} rules.cr
          crystal build rules.cr -o render-rules --release --no-debug
        '';
        installPhase = ''
          mkdir -p $out/bin
          cp render-rules $out/bin/
        '';
      };

      # #569 S0: the slow-resolver positive control, LD_PRELOADed into
      # burl-ui by `ui/spec/realdisplay/frame-stall.sh`. It is built here
      # rather than with a `cc` off PATH because a preloaded object has to
      # link against the glibc of the binary it is loaded into, and this
      # `pkgs` is that one. Linux only, like the Xvfb it runs under.
      packages.burl-slow-resolver = pkgs.runCommandCC "burl-slow-resolver" { } ''
        mkdir -p $out/lib
        $CC -shared -fPIC -O2 -Wall -Werror -o $out/lib/slow_resolver.so \
          ${./spec/realdisplay/slow_resolver.c} -ldl
      '';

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
        # The benchmark and the code it times; `bench/*.cr` reach into
        # `../src/burl_ui/` directly (ticket #168).
        src = uiSrc (uiCode ++ [ ./bench ]);
        nativeBuildInputs = [ pkgs.crystal pkgs.sqlite pkgs.cmark-gfm pkgs.gnumake ];
        buildPhase = ''
          export HOME=$TMPDIR
          ${vendorShardsHeadless}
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

      # `nix run .#shader-icon-bench` — ticket #125 and ADR-0023's
      # Consequences: what a per-row `BeginShaderMode` costs, measured
      # before shader icons become anything's default.
      #
      # An app rather than a check, for the same reason as the bench
      # above: a timing number is a measurement, not an assertion, and
      # it does not belong in a gate that has to be green on a loaded
      # builder. Unlike that one it **links raylib and needs a display**
      # at run time — its whole subject is what the GL driver does when
      # the bound program changes, and there is no honest way to measure
      # that with no driver under it. Any X server will do
      # (`DISPLAY=:99` against an `Xvfb` works), but llvmpipe's answer is
      # llvmpipe's answer; the run prints the GL vendor and renderer at
      # the top so the number is never read without knowing which one
      # produced it.
      #
      # Vendored much more thinly than `packages.burl-ui`: this compiles
      # `bench/` plus `burl_ui/fonts.cr` and `burl_ui/settings.cr`. No
      # sqlite, no cmark, no hunspell -- listing them would suggest the
      # benchmark touches storage, and it deliberately does not.
      #
      # **Two path shards, and only for two files.** This said "raylib-cr
      # and nothing else" until it stopped being true and the package
      # stopped building, silently, because nothing in a full check builds
      # packages (plan 186's backlog; measured at d8e773cc: "can't find
      # file 'burl-backend/burl/paths'"). `settings.cr` requires
      # `platform.cr`, which requires `burl-backend/burl/paths` -- a file
      # that requires nothing -- and the bench requires
      # `raylib-compose/raylib_adapter`, whose only shard is raylib-cr.
      # So the backend's source is vendored for one dependency-free file,
      # not for storage. `checks.burl-bench-typecheck` is what now goes
      # red when this list goes stale again.
      packages.burl-shader-icon-bench = pkgs.stdenv.mkDerivation {
        pname = "burl-shader-icon-bench";
        version = burlVersion;
        src = ./.;
        nativeBuildInputs = [ pkgs.crystal ]
          ++ lib.optionals isLinux [ pkgs.makeWrapper ];
        buildInputs = [ pkgs.raylib ];
        # `raygui` is pulled in because `Fonts.load` hands the loaded
        # face to raygui's separate global font, and the bench goes
        # through `Fonts.load` rather than around it — loading the font
        # a second way here would be a second thing that could disagree
        # with what the app draws.
        LIBRARY_PATH = "${raygui-lib}/lib";
        buildPhase = ''
          export HOME=$TMPDIR
          mkdir -p lib/raylib-cr lib/burl-backend lib/raylib-compose
          cp -r ${raylib-cr-src}/. lib/raylib-cr/
          cp -r ${backendSrc}/. lib/burl-backend/
          cp -r ${composeSrc}/. lib/raylib-compose/
          # Read by the `{{ env(...) }}` macros in burl_ui/fonts.cr
          # *during* this compile, exactly as in packages.burl-ui. The
          # bench's control arm is the text marker the tree draws today,
          # so it has to be drawn with the app's real face and not
          # raylib's built-in bitmap one, or the thing the shader is
          # being compared against is not the thing it would replace.
          export BURL_UI_FONT_PATH=${uiFontPath}
          export BURL_UI_FONT_BOLD_PATH=${uiBoldFontPath}
          export BURL_UI_FONT_OBLIQUE_PATH=${uiObliqueFontPath}
          export BURL_UI_FONT_BOLD_OBLIQUE_PATH=${uiBoldObliqueFontPath}
          crystal build bench/shader_icon_bench.cr -o shader-icon-bench --release
        '';
        installPhase = ''
          mkdir -p $out/bin
          cp shader-icon-bench $out/bin/
        '' + lib.optionalString isLinux ''
          wrapProgram $out/bin/shader-icon-bench \
            --prefix LD_LIBRARY_PATH : "${glLibPath}"
        '';
        meta.mainProgram = "shader-icon-bench";
      };
      apps.shader-icon-bench.program =
        lib.getExe config.packages.burl-shader-icon-bench;

      # `nix run .#verify-render` — the whole scenario harness, run on
      # this machine rather than in the build sandbox. The burl-ui-render
      # check below runs the identical harness hermetically, but only on
      # Linux (it needs Xvfb, which has no macOS equivalent), so this is
      # the only way to cover the darwin render path at all.
      #
      # On Linux it renders through its own Xvfb and llvmpipe, exactly as
      # that check does, rather than through the host's display — the
      # goldens it compares against were recorded that way, and an entry
      # point that disagrees with the goldens about the rasteriser cannot
      # tell a regression from a driver (#74). `BURL_RENDER_HOST_GL=1`
      # opts back into the host's DISPLAY and driver, which is a
      # genuinely useful question — "does burl render the same on this
      # machine as it does in CI?" is how #74 was found in the first
      # place — but it is a question about the *driver*, so it is asked
      # explicitly and never by default. `update-render-golden` below
      # offers no such flag: recording is not a question, and a golden
      # nobody can reproduce is not a reference.
      apps.verify-render.program = pkgs.lib.getExe (pkgs.writeShellApplication {
        name = "burl-verify-render";
        runtimeInputs = renderDeps;
        text = softwareGlPreamble { hostGl = true; overridable = true; } + ''
          out_dir="''${1:-$(mktemp -d)}"
          echo "render output: $out_dir (burl-ui: ''${burl_ui_exec:-''${burl_ui:-${config.legacyPackages.plain-burl-ui}/bin/burl-ui}})"
          ${harnessInvocation { outDir = "\"$out_dir\""; }}
        '';
      });

      # `nix run .#update-render-golden` — re-record the goldens. Writes
      # into the source tree, not the store, so it must run from the repo
      # root; the goldens are reviewed and committed by a human, which is
      # the step that makes them an assertion rather than a tautology.
      #
      # Always software GL, with no way to ask for anything else: what
      # this writes is committed and then compared byte-for-byte by every
      # later run on every other machine, so the one property it cannot
      # trade away is that any machine can reproduce it (#74).
      apps.update-render-golden.program = pkgs.lib.getExe (pkgs.writeShellApplication {
        name = "burl-update-render-golden";
        runtimeInputs = renderDeps;
        # #425: refused on darwin before anything is written. The goldens
        # are llvmpipe frames (`softwareGlPreamble`), and on a Mac the
        # preamble is empty, so this would record the host's own GL into
        # the pinned directory and every Linux check would then fail
        # against them. `verify-render` stays available there: reading
        # the goldens is harmless, writing them is not.
        text = lib.optionalString isDarwin ''
          echo "update-render-golden: refused on darwin -- the goldens are llvmpipe" >&2
          echo "frames under Xvfb, which this platform cannot produce, so recording" >&2
          echo "here would write the host's GL into them (#425). Record on Linux." >&2
          exit 1
        '' + softwareGlPreamble { } + ''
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

      # `just box-goldens`' recording (plan 281, BOXOFFLOAD): the same
      # recording as `update-render-golden`, as a derivation, so the
      # daemon can build it on the build box. Its goldens go to
      # $out/golden, beside $out/golden.renderer, which starts as a copy
      # of the committed one so the recording keeps the renderers it lists.
      # nix/boxrun/box-goldens.sh copies the result into the worktree.
      #
      # It depends on the scenarios, rules and fixtures but not on the
      # goldens, so copying a result back does not change what the next
      # recording builds.
      #
      # The build succeeds whatever the harness finds, so a recording that
      # skipped a scenario can still be read and copied back, as a local
      # one would leave it: `$out/rc` is the harness's exit status and
      # `$out/log` its output.
      #
      # `names`, when given, records only those scenarios, in
      # scenarios.tsv's order. Such a run asks the region sweep's presence
      # half alone (`REGION_SWEEP=partial`, harness.sh says why), and the
      # log says so.
      legacyPackages.renderGoldens = { names ? null }:
        let scenarios = scenariosNamed names;
        in
        pkgs.runCommand "burl-render-goldens" { nativeBuildInputs = renderDeps; } (''
          export HOME=$TMPDIR
        '' + softwareGlPreamble { } + ''
          golden_dir=$out/golden
          mkdir -p "$golden_dir"
        '' + lib.optionalString (builtins.pathExists ./spec/render/golden.renderer) ''
          cp ${./spec/render/golden.renderer} $out/golden.renderer
          chmod u+w $out/golden.renderer
        '' + loggedRun ''
          UPDATE_GOLDEN=1 GOLDEN_DIR="$golden_dir" \
            ${harnessInvocation {
              outDir = "\"$TMPDIR/render-out\"";
              goldenFromArg = true;
              inherit scenarios;
              regionSweep = if names == null then "full" else "partial";
            }}
        '' + ''
          echo "$rc" > $out/rc
        '');

      # The shader-icon bench under software GL on a throwaway Xvfb (plan
      # 1857 STAMPS-BENCH, #250 AC 7): the bench's number on a machine with
      # no GL display, which is every builder. It is llvmpipe, and the
      # bench's own "renderer" line says so; a GPU number is a different
      # run on a real display. `$out/log` is the bench's output, `$out/rc`
      # its exit status, and `$out/machine` the CPU, core count and load
      # it ran under, since a llvmpipe number is a number about the CPU.
      #
      # Not a check: a timing is not a verdict. Build it with
      # `BURL_BUILD_KIND=boxbuild`; `run` changes the derivation so a second
      # run is a new build (a routed `--rebuild` prints no log).
      legacyPackages.shaderIconBenchSoftware = { run ? "1" }:
        pkgs.runCommand "burl-shader-icon-bench-software-${run}"
          { nativeBuildInputs = [ pkgs.xorg-server pkgs.xdpyinfo ]; } ''
          export HOME=$TMPDIR
          mkdir -p $out
          {
            grep -m1 'model name' /proc/cpuinfo
            echo "cpus: $(nproc)"
            echo "load at start: $(cat /proc/loadavg)"
          } > $out/machine
          export LD_LIBRARY_PATH="${pkgs.mesa}/lib"
          export LIBGL_DRIVERS_PATH="${pkgs.mesa}/lib/dri"
          export LIBGL_ALWAYS_SOFTWARE=1
          Xvfb -displayfd 3 -screen 0 1280x1024x24 +extension GLX +iglx \
            3>$TMPDIR/display >$TMPDIR/xvfb.log 2>&1 &
          xvfb=$!
          for _ in $(seq 1 50); do [ -s $TMPDIR/display ] && break; sleep 0.2; done
          export DISPLAY=":$(cat $TMPDIR/display)"
          for _ in $(seq 1 50); do xdpyinfo >/dev/null 2>&1 && break; sleep 0.2; done
          rc=0
          ${lib.getExe config.packages.burl-shader-icon-bench} > $out/log 2>&1 || rc=$?
          echo "$rc" > $out/rc
          echo "load at end: $(cat /proc/loadavg)" >> $out/machine
          kill $xvfb 2>/dev/null || true
        '';

      # `just box-render` (plan 281, SLICE BOXJAVA): `just render`'s harness
      # run as a derivation, so its `magick` calls run on the build box and
      # not here. The same invocation as `checks.burl-ui-render` (the
      # goldens are the tree's own, four workers), except that the build
      # succeeds whatever the harness finds: a failing check keeps nothing,
      # and what a red render needs is its actual and diff PNGs. `$out/rc`
      # is the harness's exit status, `$out/log` its output, `$out/out`
      # every scenario's actual image and, for each that failed, its
      # `<name>.diff.png`. nix/boxrun/box-render.sh copies the failures back.
      #
      # `names`, when given, renders only those scenarios, and asks the
      # region sweep's presence half alone, as `renderGoldens` does.
      legacyPackages.renderVerify = { names ? null }:
        pkgs.runCommand "burl-render-verify" { nativeBuildInputs = renderDeps; } (''
          export HOME=$TMPDIR
        '' + softwareGlPreamble { } + ''
          mkdir -p $out/out
        '' + loggedRun ''
          ${harnessInvocation {
            outDir = "$out/out";
            workers = 4;
            scenarios = scenariosNamed names;
            regionSweep = if names == null then "full" else "partial";
          }}
        '' + ''
          echo "$rc" > $out/rc
          # Only a failing scenario's files are kept. A passing one's actual
          # image is a frame nobody opens, and every run would otherwise
          # copy the whole set, about the goldens' size, into the laptop's
          # store, collectable but with no GC root.
          #
          # But not when the harness failed with no scenario on a FAIL line
          # (the region sweep's drift, a worker that died): then the
          # evidence is in the manifests and the scenarios that never
          # printed a verdict, and everything is kept.
          sed -n 's/^FAIL \([A-Za-z0-9._-][A-Za-z0-9._-]*\)[: ].*/\1/p' $out/log | sort -u > $TMPDIR/failed
          if [ "$rc" = 0 ] || [ -s $TMPDIR/failed ]; then
            awk -F '\t' '!/^#/ && NF { print $1 }' ${scenariosNamed names} | while read -r n; do
              grep -qxF "$n" $TMPDIR/failed || rm -f "$out/out/$n".*
            done
          fi
          cat $out/log
        '');

      checks = {
        # `checks.burl-bench-typecheck`: every ui/bench main still compiles
        # (plan 186 slice 11). `nix flake check` builds checks, never
        # packages, so `packages.burl-shader-icon-bench` stopped building
        # and nothing said so -- its vendoring list went stale when
        # `settings.cr` started requiring the backend's `paths.cr`.
        #
        # A type-check, not a build: `--no-codegen` does every require,
        # macro and type, which is everything that broke, in seconds rather
        # than a release compile per full check (burl-unreachable's
        # measurement, below, is the same trade). It cannot catch a link
        # failure, which is the one thing it gives up.
        #
        # Each bench is vendored **exactly as its package is**, by the same
        # lines, so this fails when the package would. The shader bench's
        # list is repeated here rather than shared, and that is the point
        # of the check: a list edited in one place only goes red here.
        burl-bench-typecheck = pkgs.stdenv.mkDerivation {
          name = "burl-bench-typecheck";
          src = ./.;
          nativeBuildInputs = [ pkgs.crystal pkgs.sqlite pkgs.cmark-gfm pkgs.gnumake ];
          buildPhase = ''
            export HOME=$TMPDIR
            export BURL_UI_FONT_PATH=${uiFontPath}
            export BURL_UI_FONT_BOLD_PATH=${uiBoldFontPath}
            export BURL_UI_FONT_OBLIQUE_PATH=${uiObliqueFontPath}
            export BURL_UI_FONT_BOLD_OBLIQUE_PATH=${uiBoldObliqueFontPath}

            # packages.burl-shader-icon-bench's lib/, line for line.
            mkdir -p shader/lib/raylib-cr shader/lib/burl-backend shader/lib/raylib-compose
            cp -r ${raylib-cr-src}/. shader/lib/raylib-cr/
            cp -r ${backendSrc}/. shader/lib/burl-backend/
            cp -r ${composeSrc}/. shader/lib/raylib-compose/
            cp -r bench src shard.yml shader/
            (cd shader && crystal build --no-codegen bench/shader_icon_bench.cr)
            echo "burl-bench-typecheck: shader_icon_bench ok"

            # packages.burl-body-frame-bench's: vendorShardsHeadless.
            ${vendorShardsHeadless}
            crystal build --no-codegen bench/body_frame_bench.cr
            echo "burl-bench-typecheck: body_frame_bench ok"

            # The two raylib benches have no package: their headers run
            # them from `nix develop .#ui`, against ui/lib, which is
            # vendorShards, so the headless set plus raylib-cr. Nothing
            # compiled measure_text_bench until plan 281's item 190, and it
            # had called a `MeasureCache#size` that no longer existed.
            mkdir -p lib/raylib-cr
            cp -r ${raylib-cr-src}/. lib/raylib-cr/
            crystal build --no-codegen bench/measure_text_bench.cr
            echo "burl-bench-typecheck: measure_text_bench ok"
            crystal build --no-codegen bench/draw_text_bench.cr
            echo "burl-bench-typecheck: draw_text_bench ok"
          '';
          installPhase = "touch $out";
        };

        # `checks.burl-unreachable`: defs no binary reaches and no spec
        # reaches either, ratcheted on named decisions (#518 phase 0).
        #
        # **It lives in this file rather than beside the other arch checks
        # because this is where the shards are.** The pass walks three
        # binaries and two spec suites, so it needs both shard roots
        # vendored, and `vendorShardsHeadless` is local to this module.
        # Restating that list in `nix/arch/` is the second copy
        # `backend/flake-module.nix` warns about at length; a cross-file
        # reference is the cheaper of the two evils.
        #
        # Cost, measured cold on 2026-09-12 with a private Crystal cache so
        # the figure is not a warm cache from an earlier run: **19 seconds
        # for all five type-checks.** A reachability pass does no codegen,
        # which is why it is seconds rather than the minutes a build takes.
        #
        # The check refuses before walking anything if the backend the UI
        # analyses is not the backend in this tree. That is not defensive
        # padding: a worktree whose `ui/lib/burl-backend` points at another
        # checkout produced a dead count that *rose* after 38 defs were
        # deleted, because the UI pass was reading a copy where they still
        # existed.
        burl-unreachable = pkgs.stdenv.mkDerivation {
          name = "burl-unreachable";
          src = lib.fileset.toSource {
            root = ../.;
            fileset = lib.fileset.unions [
              ../backend/src
              ../backend/spec
              ../backend/shard.yml
              ../backend/shard.lock
              ../backend/db
              ../ui/src
              ../ui/spec
              ../ui/shard.yml
              ../ui/shard.lock
              ../raylib-widgets/src
              ../todotxt/src
              ../nix/arch
            ];
          };
          nativeBuildInputs = [ pkgs.crystal ];
          buildInputs = [ pkgs.sqlite pkgs.cmark-gfm ];
          buildPhase = ''
            export HOME=$TMPDIR
            ( cd backend && ${backendVendorShards} )
            ( cd ui && ${vendorShards} )
            bash nix/arch/unreachable-check.sh "$PWD"
          '';
          installPhase = "touch $out";
        };
        # The two files that only a Mac reads, checked on whatever system
        # runs `nix flake check` — which is overwhelmingly Linux, and is
        # the point. Both fail *silently* on the platform that consumes
        # them: macOS rejects a malformed Info.plist wholesale, so the
        # symptom is a bundle that will not launch with the parse error
        # nowhere a person would look, and a malformed .icns degrades to
        # the generic document icon with no error at all.
        #
        # This is not hypothetical. Writing the plist with this repo's
        # usual double-hyphen dashes produced a file XML rejects outright
        # (a comment may not contain one), and xmllint here is what caught
        # it before it reached a Mac.
        burl-macos-bundle = pkgs.runCommand "burl-macos-bundle-check"
          { nativeBuildInputs = [ pkgs.libxml2 ]; } ''
          # --nonet because the DOCTYPE names Apple's DTD by URL, and a
          # build sandbox has no network: without this xmllint tries to
          # fetch it and fails on the fetch rather than on the document.
          xmllint --noout --nonet ${./assets/Info.plist}

          # The icns container ui/icns.nix assembles by hand: magic, then
          # a length that has to be the whole file. A wrong length is the
          # failure mode of writing this format yourself, and it is the
          # one macOS does not report.
          icns=${config.packages.burl-icns}
          [ "$(head -c 4 "$icns")" = "icns" ] || {
            echo "icns: bad magic" >&2; exit 1; }
          # `od -tu1` and shell arithmetic rather than `od --endian=big`,
          # which is GNU-only and this check also runs on darwin.
          # shellcheck disable=SC2046
          set -- $(od -An -tu1 -N4 -j4 "$icns")
          declared=$(( $1 * 16777216 + $2 * 65536 + $3 * 256 + $4 ))
          actual=$(wc -c < "$icns")
          [ "$declared" = "$actual" ] || {
            echo "icns: header says $declared bytes, file is $actual" >&2; exit 1; }

          touch $out
        '';

        # `--help`'s advertised keys still name chords the keymap answers
        # (#242): `docs/adr/status-check.sh` (#234) and
        # `docs/diagrams/manifest.sh` (#228) reads for the same shape,
        # one directory over each time -- a hand-kept view of something
        # else, with nothing that failed when `--help` kept saying
        # "<accel>-K find" after #150 moved the binding to <accel>-F.
        # It reads the keymap's rows (`keymap.cr`, plan 1501 slice 2a),
        # which live in the backend since slice 2m.
        #
        # Only the files it reads, not the whole of `uiCode` --
        # coreutils against two source files, so this costs nothing
        # next to the Crystal build below. A sandbox missing `keymap.cr`
        # would report every chord unbound, which is false, so the script
        # tests `-f` first and says *move this check* instead: a probe
        # whose finding is an absence has to tell "not bound" from "not
        # here".
        burl-help-keys = pkgs.runCommand "burl-help-keys" { } ''
          mkdir -p src
          cp ${./src/ui.cr} src/ui.cr
          cp ${../backend/src/burl/keymap.cr} keymap.cr
          cp ${./help-keys-check.sh} help-keys-check.sh
          BURL_KEYMAP_CR=keymap.cr bash help-keys-check.sh
          touch $out
        '';

        # `checks.burl-action-names`: every action name the UI spells as
        # a string literal is a key `App#build_actions` defines (#561).
        #
        # Second of `burl-help-keys`' shape, and it closes the same kind
        # of hole one layer in: a drawn control whose `action:` is a
        # typo draws, lights, hit-tests, typechecks, and passes every
        # render scenario -- because no scenario clicks it and nothing
        # reads the two sides together.
        #
        # `action-names-check.sh` carries the reasoning, including the
        # correction to #561's own premise: the miss is not the "silent
        # no-op" the ticket describes. `@actions[name]` is `Hash#[]` and
        # **raises**, so a lit control naming a missing action takes the
        # app down when somebody clicks it; only a greyed one is silent,
        # because its dispatch is guarded by `unless greyed` and never
        # looks the name up.
        #
        # The whole of `src/` rather than two files, because the names
        # are spread across every surface that draws a control -- which
        # is the widening #561 asks for by name, so that the next
        # surface does not inherit the silence. Still coreutils over
        # source text, so it costs nothing beside the Crystal build.
        burl-action-names = pkgs.runCommand "burl-action-names" { } ''
          cp -r ${./src} src
          chmod -R u+w src
          # The key table's rows name actions too, and it lives in the
          # backend (plan 1501 slice 2m).
          mkdir keymap
          cp ${../backend/src/burl/keymap.cr} keymap/keymap.cr
          cp ${../backend/src/burl/keymap_dialogs.cr} keymap/keymap_dialogs.cr
          cp ${../backend/src/burl/keymap_text.cr} keymap/keymap_text.cr
          cp ${./action-names-check.sh} action-names-check.sh
          BURL_KEYMAP_DIR=keymap bash action-names-check.sh
          touch $out
        '';

        # `checks.burl-merge-input`: the merge editor's Resolution pane
        # is still wired to a keyboard (#455).
        #
        # Third of the same shape as `burl-help-keys` above and
        # `burl-gl-primitives` below, and the one with the least choice
        # about it. `Burl::UI::App` *can* be constructed in a spec --
        # `ui.cr` builds it before `Raylib.init_window` -- but with no
        # window `Raylib.get_char_pressed` returns 0 and every
        # `KeyboardKey#pressed?` returns false, so a spec over the input
        # path would pass identically with the path deleted. And
        # `BURL_UI_SCRIPT` dispatches into `App#build_actions` without
        # touching raylib's keyboard, so no render scenario can tell a
        # pane that takes text from one that does not. That blindness is
        # why #455 survived from #215.
        #
        # `merge_editor_input_spec.cr` covers the one seam that is pure
        # mode dispatch; this covers the four that are not. The script's
        # own header carries the rest, including that it was run against
        # the two files as they stood at d498d8d -- the commit before the
        # fix -- where all five assertions fail.
        burl-merge-input = pkgs.runCommand "burl-merge-input" { } ''
          mkdir -p src/burl_ui
          cp ${./src/burl_ui/app_merge_editor.cr} src/burl_ui/app_merge_editor.cr
          cp ${./src/burl_ui/app_text_field.cr} src/burl_ui/app_text_field.cr
          cp ${./merge-input-check.sh} merge-input-check.sh
          bash merge-input-check.sh
          touch $out
        '';

        # `checks.burl-gl-primitives`: no raylib primitive whose pixel
        # coverage is decided by a device-space tie-break, outside a
        # named allowlist (#349).
        #
        # The failure this closes cost three tickets to learn the same
        # thing. `GL_LINES` resolves endpoints with the diamond-exit
        # rule and a filled triangle resolves edges with the top-left
        # fill rule; both are decided in device space, and both flip
        # when Mesa gives a window framebuffer and an FBO opposite y
        # orientations. Compositing draws into an FBO, so such a
        # primitive renders differently composited than not -- and a
        # golden only ever sees one of the two. #324 found it by hand on
        # the footer rule, #326 generalised the fix into
        # `App#draw_thin_outline`, #329 removed the last one, and
        # nothing failed at any point while the drift was live.
        #
        # Same shape as `burl-help-keys` above, and for the same reason:
        # the property is readable off the text, and the alternative --
        # rendering every scenario twice, composited and not, and
        # diffing -- is the three-minute check this one is a
        # milliseconds-long substitute for. It also catches the primitive
        # *before* it can differ rather than after, which is the half a
        # pixel diff can never do.
        #
        # Both source roots, because both shards can put a pixel on the
        # screen. `raylib-widgets/src` is Raylib-free by design today and
        # is in scope anyway: the day that stops being true is exactly
        # the day nobody remembers this rule. The script argues its own
        # scope decisions -- why `ui/bench` is out, why
        # `draw_rectangle_pro` is a known gap, and why the allowlist
        # carries a count rather than just a name.
        #
        # coreutils and awk over two source trees, so this costs nothing
        # next to the Crystal build below, and it needs no display --
        # a darwin `nix flake check` refuses a new `draw_line` too.
        burl-gl-primitives = pkgs.runCommand "burl-gl-primitives" { } ''
          mkdir -p ui raylib-widgets raylib-compose
          cp -r ${./src} ui/src
          cp -r ${../raylib-widgets/src} raylib-widgets/src
          cp -r ${../raylib-compose/src} raylib-compose/src
          cp ${./gl-primitive-check.sh} gl-primitive-check.sh
          bash gl-primitive-check.sh ui/src raylib-widgets/src raylib-compose/src
          touch $out
        '';

        # `checks.burl-raygui-state`: no `Raygui.disable` or
        # `Raygui.enable` in any shard that draws (plan 285 backlog). The
        # pinned raylib-cr binds `fun disable = GuiEnable`, so the call
        # disables nothing, and nothing at a call site can show it. The
        # script names the binding and the `set_state` replacement. Its
        # selftest runs first, over a fixture that must fail the check
        # and one that must pass it.
        burl-raygui-state = pkgs.runCommand "burl-raygui-state" { } ''
          mkdir -p ui raylib-widgets raylib-compose
          cp -r ${./src} ui/src
          cp -r ${../raylib-widgets/src} raylib-widgets/src
          cp -r ${../raylib-compose/src} raylib-compose/src
          cp ${./raygui-state-check.sh} raygui-state-check.sh
          bash ${./raygui-state-check-selftest.sh} raygui-state-check.sh
          bash raygui-state-check.sh ui/src raylib-widgets/src raylib-compose/src
          touch $out
        '';

        # `checks.burl-tree-press`: `PressRoute.tree_press` is consulted
        # from `App#update_tree` and from nowhere else (#510).
        #
        # Fourth of the shape `burl-help-keys`, `burl-merge-input` and
        # `burl-gl-primitives` established, and the one with the clearest
        # case for it: the property it guards has **no runtime form at
        # all**, and that was established by trying rather than assumed.
        #
        # A render scenario would be *inverted*. `App#handle_click` has
        # no mode gating of its own -- its drawer arm fires in whatever
        # mode it is called in, and the gating lives entirely in who
        # calls it. A `BURL_UI_SCRIPT` step reaches `#handle_click`
        # directly, past the dispatch that does the gating. So a scenario
        # that opened a modal with the search strip up and clicked the
        # `any`/`all` chip would see the toggle flip today, against
        # correct code, and would go green on the hoist this refuses.
        # Red on correct, green on the bug.
        #
        # And a Crystal spec cannot reach it either: `app_*.cr` is not in
        # the spec binary's require graph, so only the `burl-ui` build
        # type-checks `#update_tree`. Two reasons, of different kinds.
        #
        # What it protects is fifteen behaviours nobody is watching. The
        # modal overlay modes -- settings, theme editor, both menus, the
        # section menu, the icon and spell pickers, the file menu and
        # browser, the conflict resolver, the merge editor, the line
        # conflict, help, serve and the merge preview -- swallow a press
        # on furniture behind them, and hoisting the drawer's arm above
        # `case @mode` would quietly overturn all of them.
        #
        # The script's header carries the rest, including the one
        # direction it fails *confident*: somebody open-coding the
        # dispatch without calling `tree_press` leaves it green. It was
        # run red before it was wired -- the call hoisted into
        # `#update_after_layout` (named, exit 1) and the call deleted
        # (zero references, exit 1) -- and green against a tree where a
        # naive grep counts two hits in `app.cr`, one of which is the
        # arm's own backticked comment.
        burl-tree-press = pkgs.runCommand "burl-tree-press" { } ''
          mkdir -p ui
          cp -r ${./src} ui/src
          cp ${./tree-press-check.sh} tree-press-check.sh
          bash tree-press-check.sh ui/src
          touch $out
        '';

        # `checks.burl-region-promises`: `Regions::PROMISED` and the
        # region names the code actually emits agree, in both directions
        # (#492).
        #
        # The half that had drifted is "emitted implies promised", and
        # nothing had ever asserted it. Nine names were being declared on
        # every frame their mode was up -- `panel.settings`,
        # `panel.theme_editor`, `panel.conflicts`, `panel.help`,
        # `panel.merge_editor`, `panel.line_conflict`, `panel.serve`,
        # `panel.merge_preview` and `footer.marked` -- with no promise behind
        # any of them. Under ADR-0024 §1 an unknown target id is ignored
        # and draws the default, which is right for a `.burl` decorated
        # by a newer burl and is a **silent no-op** when the name is one
        # this build genuinely draws: no error, no log line. Latent only
        # because `ShaderFeature::ENABLED` is false, so it would first be
        # met the day #250 unblocks -- the worst possible time to find a
        # year-old naming gap.
        #
        # `empty_state`, `panel.file_browser` and `panel.shader_offer` come out of
        # the same method under the same kind of `if` and *are* promised,
        # which is the argument that the nine are an oversight rather
        # than a policy: nothing distinguishes them but the year they
        # were added.
        #
        # They were exempt here rather than fixed, in a table the script
        # checks both ways -- an exemption whose name is no longer
        # emitted fails, and so does one whose name has since been
        # promised, so the list can only shrink.
        #
        # **Eight of the nine are promoted now and the table holds one
        # line** (#507 AC 13). What emptied it was not somebody working
        # through #502's list: it was
        # `checks.burl-region-check-selftest`'s sibling,
        # `region-drawn-check.sh`, answering "is this drawn" off the
        # render manifests instead of off source text. Once that question
        # has a measured answer, an exemption for a rectangle that is
        # demonstrably on real frames is not a to-do, it is this check
        # declining to do its job.
        #
        # `panel.help` is the line that is left, and it is a **coverage**
        # gap rather than a naming one: it is emitted exactly like the
        # eight and no render scenario opens the help overlay at all, so
        # promoting it would trade one gap for the other. The scenario is
        # the fix, and the day it lands this line fails as outlived.
        #
        # Same shape and the same argument as `burl-gl-primitives` above:
        # the property is readable off the text, awk over one source tree
        # costs milliseconds next to the Crystal build, and it needs no
        # display. The other direction -- "promised implies emitted" --
        # is `regions.cr`'s own rule, the one `divider.grab` was dropped
        # on, which `regions_spec.cr` can only assert for three names by
        # hand and this asserts for all of them.
        burl-region-promises = pkgs.runCommand "burl-region-promises" { } ''
          mkdir -p ui
          cp -r ${./src} ui/src
          cp ${./region-promise-check.sh} region-promise-check.sh
          bash region-promise-check.sh ui/src/burl_ui/regions.cr ui/src
          touch $out
        '';

        # `checks.burl-region-check-selftest`: the two region checks, run
        # against fixtures whose answers are known, in both directions
        # (#507 AC 13).
        #
        # A check needs a check when its finding is an **absence**, and
        # this repo learned that the afternoon three probes in a row each
        # measured nothing -- a `$input/docs/adr/README.md` test against a
        # flake that passes that directory flattened, a `grep -c 'changed
        # in both'` read as a conflict count, and one command run twice
        # from one worktree read as agreement across a rebase.
        #
        # Before this file, **neither region check had ever been run
        # against a region that was promised and drawn by nothing.** Both
        # would have passed while being structurally incapable of finding
        # one, and nothing in a green run would have distinguished that
        # from working.
        #
        # Eleven cases, each paired with its opposite. The three that
        # carry the argument sit together: the manifest check accepts a
        # name declared through a constant; the grep check now accepts it
        # too, which is the repair that ended `context.filters.query`
        # being refused for sitting in one; and the manifest check still
        # **refuses** that same name when no frame draws it -- which is
        # what stops the second from reading as "the check was made
        # quieter". Also asserted: an empty manifest directory is an
        # error rather than a pass.
        #
        # It needs no display, no Crystal and no render, so it is grep,
        # awk and sed over fixtures this derivation writes itself --
        # milliseconds beside `burl-ui-render`, and it fails at edit time
        # rather than after a three-minute render.
        # #107's gate, checked the way `burl-region-check-selftest`
        # below argues for: a check that has only ever been run against
        # cases it passes is not known to be able to fail, and this one
        # exists because a silent failure accumulated for three weeks.
        #
        # It caught two real defects in the gate before the gate ever
        # reached a render: `$OUT_DIR` being itself under `$TMPDIR`
        # outside a sandbox, which made the first version refuse all 428
        # artefacts locally while passing in the check; and a second
        # `grep` in the pipeline with no `--binary-files=text`, so the
        # binary case its own comment claimed to cover was not covered.
        #
        # No display, no Crystal, no render: it writes its own fixtures.
        burl-tempdir-check-selftest =
          pkgs.runCommand "burl-tempdir-check-selftest" { } ''
            bash ${./spec/render/tempdir-check-selftest.sh} \
              ${./spec/render/tempdir-check.sh}
            touch $out
          '';

        burl-region-check-selftest = pkgs.runCommand "burl-region-check-selftest" { } ''
          mkdir -p ui
          cp ${./region-promise-check.sh} ui/region-promise-check.sh
          cp ${./region-drawn-check.sh} ui/region-drawn-check.sh
          bash ${./region-check-selftest.sh} .
          touch $out
        '';

        # The render harness's own refusals, each fired for its own reason
        # (plan 283 slice 3, #423): no screenshot, a stale one in a reused
        # output directory (#422), burl-ui exiting nonzero, a blank frame,
        # no manifest, no `.rules` (#424), a frame not drawn at the
        # scenario's window size or a golden of another size than the
        # frame (plan 281, SIZEGUARD), a seed too large for an
        # environment string, and the scenario's own shader log (#137),
        # plus a green case so it cannot pass by refusing everything. It
        # runs the real harness.sh against a stub burl-ui and stub
        # instruments, so it needs no display, no GL and no render: magick
        # only. Measured 2026-10-14: deleting each refusal from harness.sh
        # turns exactly its own case red.
        burl-render-harness = pkgs.runCommand "burl-render-harness"
          { nativeBuildInputs = [ pkgs.imagemagick ]; } ''
            bash ${./spec/render/harness-selftest.sh} \
              ${./spec/render/harness.sh} \
              ${./spec/render/diff-pixels.sh} \
              ${./spec/render/tempdir-check.sh} \
              ${./spec/render/parallel.sh}
            touch $out
          '';

        # `burl-region-check-selftest`'s argument, applied to the number
        # the render harness prints (#513): a check that has only ever
        # been run against cases it passes is not known to be able to
        # fail. The harness compared every golden for the life of the
        # suite with `-metric AE`, which is not a count, and nobody had
        # ever checked its answer against a known one.
        #
        # Both directions, the way that file insists on. The red cases
        # are a changed pixel the old expression truncated to zero; the
        # green one is a sub-fuzz change that must still count zero, so
        # that "the counter got exact" cannot quietly become "`FUZZ` went
        # to zero". It runs the pre-#513 expression beside the new one
        # and requires them to disagree, which is the demonstration
        # rather than the claim.
        #
        # ImageMagick only -- no display, no Crystal, no render -- and it
        # builds its own fixtures rather than reading a golden, so
        # re-recording the corpus cannot change what it asserts.
        # `loggedRun`, the wrapper renderGoldens and renderVerify run their
        # harness in, copies its log to the build log while the body is still
        # running (plan 281). Without that, a full `just box-goldens` writes
        # nothing until it ends, and burl-route's stall watchdog kills it as
        # a hang. The probe's body prints a line and then waits, up to 10 s,
        # for that line to reach the probe's stdout. The wrapper it replaced
        # sent the line only to `$out/log`, so this goes red on it. It also
        # holds `$out/log` to exactly the body's output, so a parser of the
        # log reads what it read before, and the body's status to `rc`.
        burl-logged-run =
          let
            probe = pkgs.writeText "logged-run-probe.sh" (''
              mkdir -p "$out"
            '' + loggedRun ''
              echo "WROTE first"
              echo "to stderr" >&2
              for _ in $(seq 1 100); do
                grep -qx "WROTE first" "$SEEN" && break
                sleep 0.1
              done
              grep -qx "WROTE first" "$SEEN" || echo "NOT STREAMED"
              echo "WROTE last"
              (exit 3)
            '' + ''
              echo "$rc" > "$out/rc"
            '');
          in
          pkgs.runCommand "burl-logged-run" { } ''
            fail() { echo "burl-logged-run: $*" >&2; exit 1; }
            export SEEN=$TMPDIR/seen
            p=$TMPDIR/probe
            out=$p bash ${probe} >"$SEEN" 2>&1 || fail "the probe itself exited $?"
            if grep -qx "NOT STREAMED" "$p/log"; then
              fail "the body's first line did not reach stdout within 10 s while the body ran"
            fi
            printf 'WROTE first\nto stderr\nWROTE last\n' | cmp - "$p/log" \
              || fail "\$out/log is not exactly what the body wrote: $(cat "$p/log")"
            [ "$(cat "$p/rc")" = 3 ] || fail "rc was $(cat "$p/rc"); the body exited 3"
            cmp "$p/log" "$SEEN" || fail "stdout did not get the whole log by the end"
            echo "burl-logged-run: the log streamed, \$out/log is the body's output, rc is the body's"
            touch $out
          '';

        burl-diff-pixels-selftest = pkgs.runCommand "burl-diff-pixels-selftest"
          { nativeBuildInputs = [ pkgs.imagemagick ]; } ''
          bash ${./spec/render/diff-pixels-selftest.sh} ${./spec/render/diff-pixels.sh}
          touch $out
        '';

        # Every golden is stored the way `oxipng -o 4 --strip safe` stores it
        # (plan 1716, GOLDZIP-1): raylib writes PNGs with weak compression,
        # and every re-recording keeps the weak bytes in history. Fails on
        # any PNG under ui/spec that oxipng would still shrink, fixtures
        # excepted: they are inputs, compared byte for byte. The PNGs are
        # found by being PNGs, so a golden directory added tomorrow is
        # covered without a list to forget. The selftest runs first and
        # shows the guard red on a raw frame, green on the same frame
        # recompressed with identical pixels, blind to fixtures, and
        # refusing a directory with nothing in it.
        burl-golden-compressed =
          let
            specPngs = lib.fileset.toSource {
              root = ./spec;
              fileset = lib.fileset.fileFilter (f: f.hasExt "png") ./spec;
            };
          in
          pkgs.runCommand "burl-golden-compressed"
            { nativeBuildInputs = [ pkgs.oxipng pkgs.imagemagick ]; } ''
            bash ${./spec/render/golden-compressed-selftest.sh} ${./spec/render/golden-compress.sh}
            GOLDEN_COMPRESS_VERBOSE=1 bash ${./spec/render/golden-compress.sh} check ${specPngs}
            touch $out
          '';

        # The overlay invariant's standing positive control (#572): a frame
        # KNOWN to overhang a reserved strip, which the rule must fail by
        # name, pass once `content_h` is moved to the footer, and refuse
        # outright without the field. The frame is a fixture rather than a
        # scenario because it is the bug #265 has yet to fix, and a
        # golden of it would be a reference to a wrong picture; see the
        # script's header. No display and no render: the fixture is the
        # frame, so this runs wherever render-rules builds.
        burl-overlay-rule-selftest = pkgs.runCommand "burl-overlay-rule-selftest"
          { nativeBuildInputs = [ pkgs.imagemagick ]; } ''
          bash ${./spec/render/overlay-rule-selftest.sh} \
            ${config.packages.burl-render-rules}/bin/render-rules \
            ${./spec/render/fixtures/overlay-overhang.json} \
            ${./spec/render/fixtures/overlay-overhang.png}
          touch $out
        '';

        # The drag-target check's arm for a drop line one past the last
        # DRAWN row of a scrolled tree (plan 285 backlog, burl-navbar),
        # and its neighbours, on `tree-autoscroll-edge`'s frame. No
        # display: the fixture is the frame. The script's header lists
        # the arms.
        burl-drop-line-rule-selftest = pkgs.runCommand "burl-drop-line-rule-selftest"
          { nativeBuildInputs = [ pkgs.imagemagick pkgs.perl ]; } ''
          bash ${./spec/render/drop-line-rule-selftest.sh} \
            ${config.packages.burl-render-rules}/bin/render-rules \
            ${./spec/render/fixtures/drop-line-scrolled.json} \
            ${./spec/render/fixtures/drop-line-scrolled.png}
          touch $out
        '';

        # The arms of "exactly one row is selected" (plan 285, BUG TREEJUMP
        # (d)): a selection scrolled out of view with nothing highlighted
        # passes, a drawn selection with nothing highlighted fails, and a
        # highlight while the selection is off screen fails, each on a real
        # render and each by the rule's own words. See the script's header.
        burl-selection-rule-selftest = pkgs.runCommand "burl-selection-rule-selftest"
          { nativeBuildInputs = [ pkgs.imagemagick ]; } ''
          bash ${./spec/render/selection-rule-selftest.sh} \
            ${config.packages.burl-render-rules}/bin/render-rules \
            ${./spec/render/fixtures/selection-offscreen.json} \
            ${./spec/render/fixtures/selection-offscreen.png} \
            ${./spec/render/fixtures/selection-onscreen.json} \
            ${./spec/render/fixtures/selection-onscreen.png}
          touch $out
        '';

        # `region_look`'s verdicts on frames the script builds itself: a
        # blank reference or a blank rectangle must fail, a matching pair
        # must pass, a different ink must fail (plan 285 backlog). The
        # overlay fixture's manifest supplies the fields render-rules
        # requires; its frame is not used.
        burl-region-look-selftest = pkgs.runCommand "burl-region-look-selftest" { } ''
          bash ${./spec/render/region-look-selftest.sh} \
            ${config.packages.burl-render-rules}/bin/render-rules \
            ${./spec/render/fixtures/overlay-overhang.json}
          touch $out
        '';

        # `#coverings` on Decorate's name tag recorded before the file
        # browser paints over it, the order that hid the tag with every
        # rule green (plan 283 backlog): the pre-fix order must fail
        # naming both regions, the shipped order, a ringless panel and a
        # declared covering must pass, and a stale or malformed
        # declaration must fail. A tag straddling the browser's edge must
        # fail with the fraction hidden. No display: the fixtures are the
        # frame. perl edits copies of the fixtures for the arms that move a
        # region or drop a field.
        burl-covered-rule-selftest = pkgs.runCommand "burl-covered-rule-selftest"
          { nativeBuildInputs = [ pkgs.imagemagick pkgs.perl ]; } ''
          bash ${./spec/render/covered-rule-selftest.sh} \
            ${config.packages.burl-render-rules}/bin/render-rules \
            ${./spec/render/fixtures/covered-tag-prefix-order.json} \
            ${./spec/render/fixtures/covered-tag-shipped-order.json} \
            ${./spec/render/fixtures/covered-tag.png}
          touch $out
        '';

        # The scenario census (#205): every scenario in scenarios.tsv has
        # an `expect/*.rules` beside it with at least one rule in it, and
        # no `.rules` or golden is left over from a scenario that no
        # longer exists.
        #
        # The gap it closes is the one no *run* of the render suite can:
        # `rules.cr` reads an expectations file only `if File.exists?`,
        # so a scenario with none is checked against the built-in
        # invariants and nothing else and reports `ok` forever. Seventeen
        # of the then-170 were in that state, and were assumed to be
        # deliberate until somebody walked them and found that not one of
        # them was.
        #
        # A check of its own rather than a step inside `burl-ui-render`
        # below, for two reasons that are independent. That check exists
        # only on Linux, because it needs Xvfb, and this question has
        # nothing to do with pixels — a darwin `nix flake check` should
        # still refuse a scenario nobody wrote rules for. And it is
        # coreutils and milliseconds against a three-minute render, so
        # folding it in would price the cheap answer at the expensive
        # one's rate.
        #
        # It runs `spec/render/census.sh`, the same script `just
        # _scenario-census` runs before `just render` and `just goldens`,
        # on `nix/diagrams/flake-module.nix`'s reasoning: a check that
        # can disagree with the local loop that told you it was safe to
        # commit is worse than not having the local loop.
        burl-render-census = pkgs.runCommand "burl-render-census" { } ''
          cp -r ${./spec/render/expect} expect
          cp -r ${./spec/render/golden} golden
          cp ${./spec/render/scenarios.tsv} scenarios.tsv
          # And `external/`, so its orphan check runs here as it does locally:
          # without it, census.sh's `if [ -d external ]` found no folder and
          # an external file no scenario uses passed (plan 281,
          # CENSUSEXTERNAL). Read only for its names.
          cp -r ${./spec/render/external} external
          cp ${./spec/render/census.sh} census.sh
          bash census.sh
          touch $out
        '';

        # The crash artifact, driven through the real binary (#312).
        #
        # `ui/spec/crash_report_spec.cr` asserts what the report says;
        # this asserts that there *is* one -- that `ui.cr`'s `at_exit`
        # fires on an unhandled exception, that the context comes off a
        # live `App`, that the file lands on disk under the directory it
        # was pointed at, and that stderr names it before the runtime
        # prints its own dump. A crash handler nothing exercises is a
        # crash handler that is broken when it is finally needed, which
        # is the ticket's own sentence and this repo's #205 shape.
        #
        # **No Xvfb**, deliberately: `BURL_UI_CRASH_TEST=startup` raises
        # after the database is open and `App` exists but before
        # `Raylib.init_window`, so this is coreutils and one process
        # rather than another display-dependent check. Not in the
        # `isLinux` group below for the same reason -- there is nothing
        # here a Mac cannot run, and `$out/bin/burl-ui` exists on both
        # (darwin's is a symlink into the bundle).
        #
        # It builds `packages.burl-ui`, which is the expensive part and
        # is already built by `checks.burl-ui-render` and by anyone who
        # has run `just ui`, so in practice this costs a cache hit and a
        # second.
        burl-crash-artifact = pkgs.runCommand "burl-crash-artifact" { } ''
          export HOME=$TMPDIR
          bash ${./crash-artifact-check.sh} ${config.legacyPackages.plain-burl-ui}/bin/burl-ui
          touch $out
        '';

        # burl's own editing/undo/autosave logic (EditController, Autosaver)
        # — the actual widget algorithms (tree flattening, text cursor/
        # selection/wrap) moved to raylib-widgets/ and are checked by
        # checks.raylib-widgets-spec instead. It runs in `nix flake check`
        # with no display and no GPU, the same way pglite-embed-spec does,
        # and burl-ui-render below covers the half this cannot: the
        # pixels.
        #
        # **raylib-cr is vendored and raylib is linked, and this paragraph
        # used to say the opposite** -- *"no raylib-cr vendoring needed:
        # nothing under spec/ requires it"*, which was true until #563's
        # `app_trace_spec.cr` became the first spec here to compile `App`.
        # The premise that expired is *what is under `spec/`*, not
        # anything about displays: **no display or GPU is needed, then or
        # now.** `App` links raylib because it draws, and `App.new`
        # touches it exactly once (`GetFontDefault`, which returns a
        # zeroed struct with no context rather than failing); nothing in
        # this check opens a window. Linking a library is not the same
        # question as needing a framebuffer, and conflating the two is
        # what would send the next reader to look for an Xvfb that this
        # derivation has never wanted.
        #
        # What it costs is a compile: `App` plus sixty `app_*.cr` files,
        # the same code `packages.burl-ui` builds, without `--release`.
        #
        # cmark *is* vendored here, unlike raylib-cr: markdown_spec.cr
        # exercises the markdown wrapper, and that wrapper's whole point
        # is being independently testable with no GPU and no display, so
        # the C library it links has to be present for this check too.
        #
        # clay-cr is here on exactly that argument and is the clearest
        # case of it (#206/#207): Clay computes geometry and draws
        # nothing at all, so `clay_layout_spec.cr` runs a real frame
        # through the real C library with no display and no GPU. That is
        # the property that lets burl's layout be asserted as arithmetic
        # rather than only as pixels.
        burl-ui-spec = pkgs.stdenv.mkDerivation ({
          name = "burl-ui-spec";
          # `spec/` minus all of `spec/render/`, not `crystal spec` minus
          # a few of it. Nothing under `spec/render/` is opened by
          # `crystal spec`: `golden/` is 6.6 MB of PNGs, `expect/` is the
          # 180 `.rules` files, `harness.sh` and `census.sh` are shell
          # (ticket #168, then #236), and `rules.cr`, `scenarios.tsv` and
          # `README.md` are the same story checked again for ticket #239
          # -- grepped for a `require`, a `File.read`, anything under
          # `ui/spec/*_spec.cr` that names them, and found nothing but a
          # comment in `theme_spec.cr` pointing at `rules.cr` in prose.
          # All five files plus both directories are read only by
          # `spec/render/harness.sh` and `spec/render/census.sh`, which run
          # in `checks.burl-ui-render` and `checks.burl-render-census` and
          # reach them through their own `${./spec/render/...}` single-file
          # paths rather than through this `src` (see `harnessInvocation`
          # and `burl-render-census`).
          #
          # #236 excluded `golden/`, `expect/` and `*.sh` as three
          # separate names/predicates; #239 folds that into the one rule
          # below rather than adding three more names to the pile, since
          # by the time every file in the directory is confirmed unread
          # the precise list *is* the directory. A by-name or by-extension
          # list stops covering silently the day a new file lands in
          # `spec/render/` -- the shape #205 and #234 were filed for one
          # layer down -- and excluding the directory itself is the one
          # predicate a new file cannot slip past. `rules.cr` and
          # `scenarios.tsv` are still named from a dozen-plus places
          # across this repo (`justfile`, `ui/flake-module.nix` itself,
          # `ui/src/ui.cr`, `app_actions.cr`, `app_empty_state.cr`,
          # `note_ref_spec.cr`, three `.rules` files, `docs/adr/0013`,
          # `docs/how-to/regenerate-screenshots.sh`, `CLAUDE.md` and
          # `HANDOFF.md`, checked with `grep -rl`), so moving them out of
          # `spec/render/` would mean updating every one of those for no
          # gain this exclusion doesn't already give.
          #
          # One exception, named: `spec/render/seed/`, a few small `.sql`
          # files that `render_seed_tags_spec.cr` reads, so that a tag bump
          # making a seed's "future" tag current fails a named spec here
          # rather than two read-only renders (ADR-0056; burl-coordinator,
          # 2026-11-18). That spec asserts it finds the two seeds, so a
          # `src` that drops this directory again fails it rather than
          # passing over an empty list.
          #
          # The second exception, `spec/render/expect/`: the `.rules`
          # files, which `region_edges_named_spec.cr` reads to fail on a
          # promised edge no scenario asserts (plan 1857, DECOR-BORDERS).
          # It costs what #239 avoided: editing a `.rules` now reruns this
          # spec check as well. That spec asserts it finds
          # `panel.settings.border` in them, so a `src` that drops the
          # directory fails it rather than passing over an empty set.
          src = lib.fileset.toSource {
            root = ./.;
            fileset = lib.fileset.unions [
              (lib.fileset.difference
                (lib.fileset.unions (uiCode ++ [ ./spec ]))
                ./spec/render)
              ./spec/render/seed
              ./spec/render/expect
            ];
          };
          # openssh: identity_app_spec (plan 411 ID1-ROOT) runs a real ssh-agent
          # and makes keys with the real ssh-keygen, as backend/'s ssh_agent_spec does.
          nativeBuildInputs = [ pkgs.crystal pkgs.sqlite pkgs.cmark-gfm pkgs.pkg-config pkgs.gnumake pkgs.scdoc pkgs.mandoc pkgs.openssh ]
            ++ hunspellInputs;
          # `raylib` and `raygui-lib` are here on `packages.burl-ui`'s
          # terms exactly -- `raylib-cr` declares an unconditional
          # `@[Link("raygui")]` and nixpkgs' `raygui` ships only the
          # header, so the one compiled translation unit that package
          # builds is what any consumer links. Copied rather than shared
          # because these two derivations differ in everything else.
          buildInputs = [ pkgs.raylib ];
          LIBRARY_PATH = "${raygui-lib}/lib:${resvgLib}:${pkgs.cmark-gfm}/lib";
          buildPhase = ''
            export HOME=$TMPDIR
            ${vendorShards}
            # spell_spec.cr's Checker examples need a real dictionary;
            # without one they skip themselves and the interesting half
            # (`Spell.words`) still runs. Setting it means the suite
            # actually exercises the binding rather than only the
            # word-splitting around it.
            export BURL_UI_DICT_PATH=${hunspellDictPath}
            # svg_raster_spec.cr draws text with burl's own face, which is
            # what the app hands resvg first (plan 418). The sandbox has
            # no system fonts, so without this a text example has no font
            # at all, and its absence control would prove nothing.
            export BURL_UI_FONT_PATH=${uiFontPath}
            # puml_draw_spec.cr draws state and C4 with the pinned dot.
            export BURL_PLANTUML_DOT=${uiPlantumlDot}
            # #352: `help_text_spec.cr` requires `HelpText::TEXT` to be
            # the real embedded page, not the empty-string degradation
            # `read_file?` falls back to when this file is absent --
            # otherwise the spec would be asserting an empty string
            # contains no un-drawable codepoints, which is true and
            # proves nothing. Same generation line `packages.burl-ui`
            # runs, so both derivations test the one thing that ships.
            mkdir -p generated
            cp ${config.packages.burl-ui-help-text} generated/burl-ui-help.txt
            ${(import ../nix/spec-cap.nix).installBehindHelper}
            crystal spec --no-color
          '';
          installPhase = "touch $out";
        } // (import ../nix/spec-cap.nix).env { mb = 6144; });

        # #532: the mutation runner's per-mutant build entry for `ui/`,
        # the half of `checks.burl-mutation-entry-backend` (whose comment
        # says why) that broke on master. Written by `mutation/lib.sh`'s
        # own `mut_write_entry` and compiled `--no-codegen`, as the
        # runner does. `burl-ui-spec`'s source and inputs unchanged:
        # `spec/render/` holds no `*_spec.cr`, so its exclusion leaves
        # the entry the same, and that exclusion is the point -- a
        # non-spec file can no longer decide this build.
        burl-mutation-entry-ui = config.checks.burl-ui-spec.overrideAttrs (_: {
          name = "burl-mutation-entry-ui";
          buildPhase = ''
            export HOME=$TMPDIR
            ${vendorShards}
            . ${../mutation/lib.sh}
            mut_write_entry .
            echo "entry: $(grep -c '^require ' spec/__mut_entry.cr) spec file(s)"
            crystal build --no-codegen spec/__mut_entry.cr
          '';
        });
      } // lib.optionalAttrs isLinux {
        # burl-register-desktop's launcher follows the PROFILE, never a
        # build (Open, 2026-09-26; Paul's ruling). The script runs against
        # a fake prefix built here -- the real burl.desktop and mime XML,
        # a stub `burl` -- so this check does not depend on burl-ui and
        # costs no compile. `sed` rather than `substituteInPlace` puts the
        # placeholders in, so an older script that has no `@store_dir@`
        # still runs and fails on its behaviour rather than on the
        # substitution.
        #
        # Two arms, each naming what it saw when it fails:
        #   1. NO argument, run by its STORE path: the launcher half is
        #      refused by name (exit 3), and the MIME half still happens.
        #      On a script that copies Exec= as shipped, this arm is what
        #      goes red.
        #   2. Run from a profile-shaped bin/ (symlinks into the store):
        #      Exec= and TryExec= name that bin/, unresolved.
        burl-register-desktop = let
          underTest = pkgs.runCommand "burl-register-desktop-under-test" { } ''
            mkdir -p $out/bin
            sed -e "s|@prefix@|$out|g" \
                -e "s|@store_dir@|${builtins.storeDir}|g" \
                -e "s|@update_mime_database@|${pkgs.shared-mime-info}/bin/update-mime-database|g" \
                -e "s|@update_desktop_database@|${pkgs.desktop-file-utils}/bin/update-desktop-database|g" \
                ${./register-desktop.sh} > $out/bin/burl-register-desktop
            chmod 755 $out/bin/burl-register-desktop
            install -Dm644 ${./assets/burl.desktop} $out/share/applications/burl.desktop
            sed -i "s|@exec@|burl|g" $out/share/applications/burl.desktop
            install -Dm644 ${./assets/burl-router.desktop} $out/share/applications/burl-router.desktop
            sed -i "s|@exec@|burl-router|g" $out/share/applications/burl-router.desktop
            install -Dm644 ${./assets/burl-mime.xml} $out/share/mime/packages/burl.xml
            printf '#!/bin/sh\nexit 0\n' > $out/bin/burl-ui
            chmod 755 $out/bin/burl-ui
            cp $out/bin/burl-ui $out/bin/burl-router
            ln -s burl-ui $out/bin/burl
            patchShebangs $out/bin
          '';
        in pkgs.runCommand "burl-register-desktop-check" { } ''
          fail() { echo "FAIL: $*"; exit 1; }
          export HOME=$TMPDIR/home
          mkdir -p $HOME

          # --- arm 1: no argument, a store-shaped $0 ---------------------
          export XDG_DATA_HOME=$TMPDIR/store-arm
          rc=0
          ${underTest}/bin/burl-register-desktop >$TMPDIR/store.log 2>&1 || rc=$?
          sed 's/^/    /' $TMPDIR/store.log
          if [ -e $XDG_DATA_HOME/applications/burl.desktop ]; then
            fail "arm 1: a launcher was registered from a store path: $(grep '^Exec=' $XDG_DATA_HOME/applications/burl.desktop)"
          fi
          if [ -e $XDG_DATA_HOME/applications/burl-router.desktop ]; then
            fail "arm 1: the router's launcher was registered from a store path: $(grep '^Exec=' $XDG_DATA_HOME/applications/burl-router.desktop)"
          fi
          [ "$rc" = 3 ] || fail "arm 1: exit $rc, want 3 (launcher refused, type registered)"
          grep -q 'launcher NOT registered -- it was run from the nix store' $TMPDIR/store.log \
            || fail "arm 1: the refusal is not named"
          [ -f $XDG_DATA_HOME/mime/packages/burl.xml ] && [ -s $XDG_DATA_HOME/mime/mime.cache ] \
            || fail "arm 1: the MIME half did not happen"
          echo "PASS arm 1: store-shaped \$0 -- launcher refused by name, MIME registered"

          # --- arm 2: a profile-shaped bin/ ------------------------------
          profile=$TMPDIR/profile
          mkdir -p $profile/bin
          ln -s ${underTest}/bin/burl-register-desktop ${underTest}/bin/burl-ui ${underTest}/bin/burl ${underTest}/bin/burl-router $profile/bin/
          ln -s ${underTest}/share $profile/share
          export XDG_DATA_HOME=$TMPDIR/profile-arm
          rc=0
          $profile/bin/burl-register-desktop >$TMPDIR/profile.log 2>&1 || rc=$?
          sed 's/^/    /' $TMPDIR/profile.log
          launcher=$XDG_DATA_HOME/applications/burl.desktop
          [ -f $launcher ] || fail "arm 2: no launcher registered (exit $rc)"
          grep -qx "Exec=$profile/bin/burl %u" $launcher \
            || fail "arm 2: $(grep '^Exec=' $launcher), want Exec=$profile/bin/burl %u"
          grep -qx "TryExec=$profile/bin/burl" $launcher \
            || fail "arm 2: $(grep '^TryExec=' $launcher), want TryExec=$profile/bin/burl"
          echo "PASS arm 2: profile-shaped \$0 -- Exec=$profile/bin/burl %u"

          # The router window's launcher (v1.77.1): registered the same way, pointed at the profile's
          # burl-router, with no %u (it takes no file or link) and the same icon as burl's.
          router=$XDG_DATA_HOME/applications/burl-router.desktop
          [ -f $router ] || fail "arm 2: no launcher for the router window registered (exit $rc)"
          grep -qx "Exec=$profile/bin/burl-router" $router \
            || fail "arm 2: $(grep '^Exec=' $router), want Exec=$profile/bin/burl-router"
          grep -qx "TryExec=$profile/bin/burl-router" $router \
            || fail "arm 2: $(grep '^TryExec=' $router), want TryExec=$profile/bin/burl-router"
          grep -qx "Name=burl router" $router && grep -qx "Icon=burl" $router \
            || fail "arm 2: the router's launcher is not named burl router with burl's icon"
          ${pkgs.desktop-file-utils}/bin/desktop-file-validate $router $launcher \
            || fail "arm 2: desktop-file-validate rejects a registered launcher"
          echo "PASS arm 2: the router window's launcher -- Exec=$profile/bin/burl-router, valid"
          # 1723: a new entry may not show in the menu until the panel re-reads it.
          grep -q 'log out and back in, or restart your desktop.s panel' $TMPDIR/profile.log \
            || fail "arm 2: the run does not say a new entry may need a re-login or a panel restart"
          grep -q 'log out and back in, or restart your desktop.s panel' $TMPDIR/store.log \
            && fail "arm 1: the hint is printed though the run registered no launcher"
          echo "PASS arm 2: the run says a missing entry needs a re-login or a panel restart"
          touch $out
        '';

        # The package's two desktop entries, burl's and the router window's (v1.77.1). Both run a bare
        # command name, never a store path (plan 282, BUG DESKTOPPIN): a menu keeps the entry it read, so
        # an entry naming this build launches this build after the profile has been upgraded past it.
        # Each entry is valid, its program is in this output, and its icon ships here; the router's
        # claims no file type, and `nix run .#burl-router` runs the router binary.
        burl-desktop-entries = pkgs.runCommand "burl-desktop-entries" {
          nativeBuildInputs = [ pkgs.desktop-file-utils ];
        } ''
          fail() { echo "FAIL: $*"; exit 1; }
          p=${config.packages.burl-ui}
          for pair in burl.desktop:burl burl-router.desktop:burl-router; do
            f=''${pair%%:*} prog=''${pair#*:}
            e=$p/share/applications/$f
            [ -f $e ] || fail "burl-ui has no share/applications/$f"
            desktop-file-validate $e || fail "desktop-file-validate rejects $f"
            ! grep -q '${builtins.storeDir}' $e || fail "$f names a store path: $(grep '${builtins.storeDir}' $e)"
            want_exec="Exec=$prog"
            [ $f = burl.desktop ] && want_exec="Exec=$prog %u"
            grep -qx "$want_exec" $e || fail "$f: $(grep '^Exec=' $e), want $want_exec"
            grep -qx "TryExec=$prog" $e || fail "$f: $(grep '^TryExec=' $e), want TryExec=$prog"
            [ -x $p/bin/$prog ] || fail "$f runs $prog, which the package does not have"
            icon=$(sed -n 's/^Icon=//p' $e)
            [ -f $p/share/icons/hicolor/scalable/apps/$icon.svg ] || fail "$f's icon $icon is not in the package"
            echo "PASS $f: $want_exec, TryExec=$prog, valid"
          done
          e=$p/share/applications/burl-router.desktop
          grep -qx "Name=burl router" $e || fail "the router's entry is not named burl router"
          ! grep -q '^MimeType=' $e || fail "the router's entry claims a file type"
          [ "${config.apps.burl-router.program}" = "$p/bin/burl-router" ] || fail "apps.burl-router runs ${config.apps.burl-router.program}"
          touch $out
        '';

        # `nix run .#install-macos-app` and `.#install-router` on a Mac (v1.77.1), over fake bundles. The
        # script is ui/install-macos-app.sh; `uname` is renamed to a command that does not exist in a COPY, so
        # the check runs as Darwin on Linux without a stub-first PATH, and the Linux arm runs the unrenamed
        # script. Arms:
        #   1. the default installs burl.app AND burl router.app (before v1.77.1 only burl.app);
        #   2. `router` installs the router app alone and leaves burl.app out;
        #   3. a second run replaces both, and the result is writable;
        #   4. a foreign `burl router.app` is refused, and refused BEFORE burl.app is copied;
        #   5. on Linux the script says so and installs nothing.
        burl-install-macos-app = pkgs.runCommand "burl-install-macos-app" {
          nativeBuildInputs = [ pkgs.bash pkgs.coreutils pkgs.gnused ];
        } ''
          fail() { echo "FAIL: $*"; exit 1; }
          B=$TMPDIR/store/burl.app; R="$TMPDIR/store/burl router.app"
          mkdir -p $B/Contents/MacOS "$R/Contents/MacOS"
          printf '#!/bin/sh\necho "burl-ui 9.9.9"\n' > $B/Contents/MacOS/burl
          printf '#!/bin/sh\nexit 0\n' > "$R/Contents/MacOS/burl-router-helper"
          chmod 555 $B/Contents/MacOS/burl "$R/Contents/MacOS/burl-router-helper"
          chmod -R a-w $TMPDIR/store
          # The Darwin copy: `uname -s` made to print Darwin. A check that the rename happened.
          sed -e "s|@burl_app@|$B|" -e "s|@router_app@|$R|" -e 's|\$(uname -s)|Darwin|' ${./install-macos-app.sh} > darwin.sh
          grep -q '"Darwin" != "Darwin"' darwin.sh || fail "the uname rename did not land, so the Darwin arms test nothing"
          sed -e "s|@burl_app@|$B|" -e "s|@router_app@|$R|" ${./install-macos-app.sh} > linux.sh

          # --- arm 1 -----------------------------------------------------------
          d1=$TMPDIR/d1; mkdir $d1
          bash darwin.sh $d1 > out1 2>&1 || { cat out1; fail "arm 1: the default install exited $?"; }
          [ -x $d1/burl.app/Contents/MacOS/burl ] || fail "arm 1: burl.app was not installed"
          [ -x "$d1/burl router.app/Contents/MacOS/burl-router-helper" ] || fail "arm 1: burl router.app was not installed"
          grep -q 'burl router.app' out1 || fail "arm 1: the output does not say the router app was installed: $(cat out1)"
          echo "PASS arm 1: the default installs both apps"

          # --- arm 2 -----------------------------------------------------------
          d2=$TMPDIR/d2; mkdir $d2
          BURL_INSTALL_APPS=router bash darwin.sh $d2 > out2 2>&1 || { cat out2; fail "arm 2: the router install exited $?"; }
          [ -x "$d2/burl router.app/Contents/MacOS/burl-router-helper" ] || fail "arm 2: burl router.app was not installed"
          [ ! -e $d2/burl.app ] || fail "arm 2: the router install also installed burl.app"
          echo "PASS arm 2: BURL_INSTALL_APPS=router installs the router app alone"

          # --- arm 3 -----------------------------------------------------------
          echo stale > "$d1/burl router.app/Contents/MacOS/stale"
          bash darwin.sh $d1 > out3 2>&1 || { cat out3; fail "arm 3: the second run exited $?"; }
          [ ! -e "$d1/burl router.app/Contents/MacOS/stale" ] || fail "arm 3: the old router app was not replaced"
          grep -q 'replacing' out3 || fail "arm 3: the second run did not say it replaced"
          [ -w "$d1/burl router.app/Contents/MacOS/burl-router-helper" ] || fail "arm 3: the installed router app is read-only, as the store's copy was"
          echo "PASS arm 3: a second run replaces both, writable"

          # --- arm 4 -----------------------------------------------------------
          d4=$TMPDIR/d4; mkdir -p "$d4/burl router.app/Contents/MacOS"
          echo mine > "$d4/burl router.app/Contents/MacOS/other"
          rc=0; bash darwin.sh $d4 > out4 2>&1 || rc=$?
          [ "$rc" = 1 ] && grep -q 'does not look like burl' out4 || { cat out4; fail "arm 4: a foreign burl router.app was not refused (exit $rc)"; }
          [ -f "$d4/burl router.app/Contents/MacOS/other" ] || fail "arm 4: the foreign app was touched"
          [ ! -e $d4/burl.app ] || fail "arm 4: burl.app was copied before the refusal"
          echo "PASS arm 4: a foreign burl router.app is refused before anything is copied"

          # --- arm 5 -----------------------------------------------------------
          d5=$TMPDIR/d5; mkdir $d5
          rc=0; bash linux.sh $d5 > out5 2>&1 || rc=$?
          [ "$rc" = 1 ] && grep -q 'this is Linux' out5 || { cat out5; fail "arm 5: Linux was not turned away (exit $rc)"; }
          [ -z "$(ls -A $d5)" ] || fail "arm 5: something was installed on Linux"
          echo "PASS arm 5: Linux installs nothing"
          touch $out
        '';

        # `nix run .#install-router` on Linux (v1.77.1): ui/install-router-linux.sh over a fake package. The
        # command that makes the garbage-collection root, `nix-store`, is renamed in a COPY of the script
        # and given a stub under the new name only; a real-named `nix-store` that records itself is on PATH,
        # and must never be called.
        burl-install-router-linux = pkgs.runCommand "burl-install-router-linux" {
          nativeBuildInputs = [ pkgs.bash pkgs.coreutils pkgs.gnused pkgs.findutils pkgs.desktop-file-utils ];
        } ''
          fail() { echo "FAIL: $*"; exit 1; }
          pkg=$TMPDIR/pkg
          mkdir -p $pkg/bin $pkg/share/applications $pkg/share/icons/hicolor/256x256/apps
          printf '#!/bin/sh\nexit 0\n' > $pkg/bin/burl-router; chmod 755 $pkg/bin/burl-router
          sed "s|@exec@|$pkg/bin/burl-router|g" ${./assets/burl-router.desktop} > $pkg/share/applications/burl-router.desktop
          echo png > $pkg/share/icons/hicolor/256x256/apps/burl.png

          sed -e "s|@burl_ui@|$pkg|" -e 's|nix-store --add-root|nixstoreX --add-root|' ${./install-router-linux.sh} > run.sh
          grep -q 'nixstoreX --add-root' run.sh || fail "the rename did not land, so the root is never made here"
          mkdir -p tools; export BARE=$TMPDIR/bare.log ROOTLOG=$TMPDIR/root.log
          printf '#!%s\necho "nix-store $*" >> "$BARE"\nexit 99\n' ${pkgs.bash}/bin/bash > tools/nix-store
          printf '#!%s\nroot=$2; echo "$*" >> "$ROOTLOG"; ln -sfn "$4" "$root"\n' ${pkgs.bash}/bin/bash > tools/nixstoreX
          chmod 755 tools/*

          export HOME=$TMPDIR/home XDG_DATA_HOME=$TMPDIR/data XDG_STATE_HOME=$TMPDIR/state
          mkdir -p $HOME
          PATH=$TMPDIR/tools:$PATH bash run.sh > out 2>&1 || { cat out; fail "the install exited $?"; }
          e=$XDG_DATA_HOME/applications/burl-router.desktop
          [ -f $e ] || fail "no desktop entry written"
          root=$XDG_STATE_HOME/burl/router
          grep -qx "Exec=$root/bin/burl-router" $e || fail "Exec reads $(grep '^Exec=' $e), want the root's path $root/bin/burl-router"
          grep -qx "TryExec=$root/bin/burl-router" $e || fail "TryExec reads $(grep '^TryExec=' $e)"
          ! grep -q "$pkg" $e || fail "the entry names the package path, which a garbage collection would break: $(grep $pkg $e)"
          [ "$(readlink $root)" = "$pkg" ] || fail "the root does not point at the package: $(readlink $root)"
          [ -x $root/bin/burl-router ] || fail "the root's burl-router is not runnable"
          grep -qx "Name=burl router" $e && grep -qx "Icon=burl" $e || fail "the entry is not named burl router with burl's icon"
          desktop-file-validate $e || fail "desktop-file-validate rejects the entry"
          [ -f $XDG_DATA_HOME/icons/hicolor/256x256/apps/burl.png ] || fail "burl's icon was not installed beside the entry"
          [ ! -e $BARE ] || fail "the real nix-store was called: $(cat $BARE)"
          grep -q -- '--realise' $ROOTLOG || fail "the root was not made through --add-root --realise"
          grep -q 'log out and back in, or restart your desktop.s panel' out \
            || fail "the run does not say a new entry may need a re-login or a panel restart: $(cat out)"
          # Again: the same result, one entry.
          PATH=$TMPDIR/tools:$PATH bash run.sh > out2 2>&1 || { cat out2; fail "the second run exited $?"; }
          [ "$(ls $XDG_DATA_HOME/applications/*.desktop)" = "$e" ] || fail "a second run left $(ls $XDG_DATA_HOME/applications)"
          echo "PASS: install-router registers the router's entry and icon at a root, not a store path"
          touch $out
        '';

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
          ${softwareGlPreamble { }}
          mkdir -p $out
          ${harnessInvocation { outDir = "$out"; workers = 4; }}
        '';

        # #331's monitor clamp, end to end (#463): the real binary on an
        # Xvfb whose screen is the monitor, with NO `BURL_UI_WINDOW`, at
        # four screen sizes and one override control. The render suite
        # cannot reach this path (it sets `BURL_UI_WINDOW` on every
        # scenario); `window_clamp_spec.cr` pins the arithmetic, and this
        # pins that `ui.cr` runs it and X honours it. The script carries
        # the cases and the measurement that made it a gate.
        burl-monitor-clamp = pkgs.runCommand "burl-monitor-clamp"
          { nativeBuildInputs = renderDeps ++ [ pkgs.jq ]; } ''
          export HOME=$TMPDIR
          export LIBGL_DRIVERS_PATH="${pkgs.mesa}/lib/dri"
          export LIBGL_ALWAYS_SOFTWARE=1
          bash ${./spec/monitor-clamp-check.sh} ${renderClient}/bin/burl-ui $out
        '';

        # The router window (plan 1629, ROUTER-4a; ADR-0058): each scenario
        # of spec/router-render/ drawn through the real binary on software
        # GL and compared with its golden, with a control that proves the
        # comparison can fail. Its own small harness, because the burl-ui
        # one is welded to burl-ui's environment and manifest, and its own
        # directory, so the 1387 goldens of spec/render are not touched.
        burl-router-render = pkgs.runCommand "burl-router-render"
          { nativeBuildInputs = renderDeps; } ''
          export HOME=$TMPDIR
          export LIBGL_DRIVERS_PATH="${pkgs.mesa}/lib/dri"
          export LIBGL_ALWAYS_SOFTWARE=1
          export DIFF_PIXELS=${./spec/render/diff-pixels.sh}
          # A harness that cannot say what a failure looked like is not one to trust: its own self-test first.
          bash ${./spec/router-render/selftest.sh} ${./spec/router-render} ${./spec/router-render/run.sh} ${./spec/render/diff-pixels.sh}
          bash ${./spec/router-render/run.sh} ${routerClient}/bin/burl-router ${./spec/router-render} $out
        '';

        # The router window's presses, in the real window against a real
        # router (ui/spec/router-presses/): Allow, Reject, Stop, Start and
        # Remove link, each judged by what the router then says to the
        # phone's key. Every button is read off the frame drawn.
        burl-router-presses = routerPresses {
          window = config.legacyPackages.plain-burl-ui; strict = true; name = "burl-router-presses";
        };

        # Its mutant: a window whose Allow does nothing. The pass must report
        # FAILURES on it, name the phone not reading "accepted", and still have
        # driven the window (an earlier step passed), so a pass that failed for
        # some other reason does not count as killing it.
        burl-router-presses-selftest = let
          mutantRun = routerPresses {
            window = routerWindowAllowNoop; strict = false; name = "burl-router-presses-allow-noop"; await = "5";
          };
        in pkgs.runCommand "burl-router-presses-selftest" { } ''
          log=${mutantRun}/log
          fails() { echo "SELFTEST FAIL: $1"; echo "--- the mutant run's log:"; cat $log; exit 1; }
          grep -q '^real-display pass: FAILURES' $log || fails "the pass reported no FAILURES against a window whose Allow does nothing"
          grep -q '^FAIL: the phone did not read accepted' $log || fails "the pass did not notice that the phone was never accepted"
          grep -q '^FAIL: after Allow: wanted "200"' $log || fails "the pass did not notice that the router still refuses the key after Allow"
          grep -q '^ok  a waiting request appeared on the page' $log || fails "the window was not driven at all: the failure is not Allow's"
          # The window is alive in this mutant, so its report must say so and not call it a death.
          grep -q '^verdict: alive -- ' $log || fails "the report did not say the window was alive on a failure that was not a death"
          ! grep -q '^verdict: died' $log || fails "the report called a live window dead"
          touch $out
        '';

        # A window killed mid-pass (PRESSES_TEST_KILL in drive.sh): the failing log
        # must say it died, name the signal, and carry the window's own log and the
        # last shot. A run that is not killed and not failing prints no report, which
        # `burl-router-presses` shows by staying ALL OK; the selftest above is the case of
        # a failure with a live window, which must read "alive", not "died".
        burl-router-presses-windowdeath = let
          killedRun = routerPresses {
            window = config.legacyPackages.plain-burl-ui; strict = false; name = "burl-router-presses-killed"; await = "5"; testKill = "KILL";
          };
        in pkgs.runCommand "burl-router-presses-windowdeath" { } ''
          log=${killedRun}/log
          fails() { echo "SELFTEST FAIL: $1"; echo "--- the killed run's log:"; cat $log; exit 1; }
          grep -q '^test hook: sending SIGKILL to the window' $log || fails "the hook did not fire, so nothing was killed"
          grep -q '^real-display pass: FAILURES' $log || fails "a pass whose window was killed reported no FAILURES"
          grep -q '^FAIL: the window died' $log || fails "the pass did not notice that the window died"
          grep -q '^verdict: died -- killed by signal 9 (KILL)' $log || fails "the report did not name the signal"
          grep -q '^window log, last 40 lines' $log || fails "the report carries no window log"
          grep -q '^  | ' $log || fails "the report's window log is empty"
          grep -q '^GL driver lines the window logged:' $log || fails "the report names no GL driver section"
          grep -q '^last shot: .*png (size=' $log || fails "the report names no last shot"
          test -s ${killedRun}/window-last-shot.png || fails "the last shot was not kept in the output"
          grep -q "^last shot that is not blank: .*png" $log || fails "the report names no last shot that shows something"
          test -s ${killedRun}/window-last-nonblank-shot.png || fails "the last non-blank shot was not kept in the output"
          touch $out
        '';

        # A window mapped late takes the focus once it is viewable, and the pass goes on: the focus waits for the map
        # rather than racing it (s27 went red on "BadMatch (X_SetInputFocus) ... FAIL focus" at load 30). The hook
        # unmaps the window just before the focus and maps it again 2 s later (PRESSES_TEST_LATEMAP, drive.sh).
        burl-router-presses-latemap = let
          lateRun = routerPresses {
            window = config.legacyPackages.plain-burl-ui; strict = true; name = "burl-router-presses-latemap-run"; testLateMap = "2";
          };
        in pkgs.runCommand "burl-router-presses-latemap" { } ''
          log=${lateRun}/log
          fails() { echo "SELFTEST FAIL: $1"; echo "--- the late-map run's log:"; cat $log; exit 1; }
          grep -q '^test hook: unmapping the window for 2 s before the focus' $log || fails "the hook did not fire, so nothing was unmapped"
          grep -q '^test hook: the late-mapped window took the focus and drew its list' $log || fails "the late-mapped window did not take the focus and draw"
          touch $out
        '';
      };
    };
}
