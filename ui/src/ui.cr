require "raylib-cr"
require "raylib-cr/raygui"
require "burl-backend/burl"
require "./burl_ui/version"
require "./burl_ui/nuklear"
require "./burl_ui/demo_seed"
require "./burl_ui/fonts"
require "./burl_ui/clipboard"
require "./burl_ui/app"
require "./burl_ui/app_draw"
require "./burl_ui/app_body"
require "./burl_ui/app_structured_view"
require "./burl_ui/app_settings"
require "./burl_ui/app_footer"
require "./burl_ui/app_context_pane"
require "./burl_ui/app_attachments"
require "./burl_ui/app_empty_state"
require "./burl_ui/app_find"
require "./burl_ui/app_link_picker"
require "./burl_ui/app_manifest"
require "./burl_ui/app_context_menu"
require "./burl_ui/app_file_menu"
require "./burl_ui/app_rich_text"

# The entrypoint: env vars, window setup, and the frame loop's own
# begin/end-drawing bracket. Everything else -- state, input, drawing,
# the render-harness manifest -- lives in `Burl::UI::App` and its
# reopened-class files (`burl_ui/app_draw.cr`, `burl_ui/app_body.cr`,
# `burl_ui/app_structured_view.cr`, `burl_ui/app_settings.cr`,
# `burl_ui/app_footer.cr`, `burl_ui/app_context_pane.cr`,
# `burl_ui/app_attachments.cr`,
# `burl_ui/app_empty_state.cr`, `burl_ui/app_find.cr`,
# `burl_ui/app_manifest.cr`, `burl_ui/app_context_menu.cr`,
# `burl_ui/app_rich_text.cr`),
# split apart specifically because Crystal does not share
# top-level local variables across `require`d files (checked, not
# assumed) -- the ~15 loose locals this file used to hold (`mode`,
# `tree`, `body_editor`, `splitter`, the autosavers, ...) had nowhere
# else to go otherwise.

# The only two flags this binary takes, both handled before anything else
# happens -- before the window, before the database, before raylib is
# touched at all. `burl-ui --version` on a machine with no display has to
# answer, because "which version is installed" is the first question a
# packaged build gets asked and the last one that should need a GPU.
#
# Deliberately hand-rolled rather than OptionParser: two flags that both
# print and exit is not an option *parser*, it is two string comparisons,
# and every other knob here is an env var by design (see
# `BURL_UI_SCREENSHOT` below for why -- test hooks, not UI).
if ARGV.includes?("--version") || ARGV.includes?("-v")
  puts "burl-ui #{Burl::UI::VERSION}"
  exit 0
end

if ARGV.includes?("--help") || ARGV.includes?("-h")
  puts <<-USAGE
    burl-ui #{Burl::UI::VERSION} -- a tree/outline personal knowledge base

    Usage: burl-ui [FILE.burl]

    With a FILE, burl works against it directly, creating and seeding it
    with a small demo tree if it does not exist yet. With no FILE, burl
    opens an in-memory database that is never written anywhere on its
    own: ☰ > Save a copy... writes a snapshot, but the session stays in
    memory afterwards, so edits made after that snapshot are not in it.
    Pass a path to work against a real file.

      -v, --version   print the version and exit
      -h, --help      print this and exit

    Keys: F10 system menu, Ctrl-K find, Ctrl-, settings, Ctrl-S save.
    USAGE
  exit 0
end

# The `.burl` this run starts against, or nil for "none yet".
#
# A path on the command line is still how a run normally begins (there is
# a picker too, File > Open database). What changed is the *absence* of
# one: burl used to fall back to a demo file in the temp directory and
# seed it, so a first-time user's very first launch showed six notes
# about burl instead of their own empty database, and the empty-state
# screen docs/design/mockups.html rev 2 frame 6 specifies -- along with
# the footer's `no file - in-memory` / `unsaved -- never written`, both
# written and specced when the footer landed -- was a state no run could
# reach. Launched with nothing, burl now opens with nothing: a real,
# usable, never-written database (`Burl::Database.in_memory`).
#
# The demo seed stays exactly where it was for a *named* path that does
# not exist yet. That is not inertia: `ui/spec/render/harness.sh` hands
# every scenario a fresh nonexistent `.burl`, and the demo tree is the
# fixture every committed golden was recorded against. `burl-ui
# /tmp/anything.burl` is still the one-liner that gets it.
path = ARGV[0]?.try { |p| File.expand_path(p) }

# Headless verification hook (ADR-0013). With BURL_UI_SCREENSHOT set to a
# PNG path, render a few frames, write that PNG, and exit instead of
# waiting for a human to close the window. This is what lets the render
# path be checked automatically -- under Xvfb and llvmpipe it needs no
# display and no GPU, so `nix flake check` can assert that the tree view
# actually draws pixels rather than only that it compiles.
#
# An env var rather than a flag: ARGV[0] is already the `.burl` path, and
# this is a test hook, not part of the eventual UI.
screenshot_path = ENV["BURL_UI_SCREENSHOT"]?
# Frames to draw before capturing. More than one because the buffer swap
# in EndDrawing means the very first read-back can catch the cleared
# back buffer rather than the drawn frame; the view is static without
# input, so any later frame is identical to the one a user would see.
screenshot_frames = (ENV["BURL_UI_SCREENSHOT_FRAMES"]? || "4").to_i

# BURL_UI_MANIFEST -- see Burl::UI::App#write_manifest. Expanded before
# the chdir screenshot mode performs, so a relative path still resolves
# against the directory the user ran from.
manifest_path = ENV["BURL_UI_MANIFEST"]?.try { |p| File.expand_path(p) }

# Constructed here and then deliberately never referred to again: `app`
# owns the open database from this line onward, and File > Open database
# can replace it with a different one mid-run. Everything after this
# reaches it through `app.db` (or, for the end-of-run flush/save/close,
# through `app.shutdown!`).
#
# That is not a stylistic preference. A second, separate `db` local here
# was the shape of a real bug: the shutdown code below used to `save` and
# `close` *this* reference, which after an "Open database" would be the
# original file -- saving and closing a database nobody was using while
# leaking the one actually open, with the current file's last unsaved
# edits going nowhere.
initial_db = if path.nil?
               Burl::Database.in_memory(Burl::UI::App.untitled_path)
             elsif File.exists?(path)
               Burl::Database.open(path)
             else
               Burl::Database.create(path).tap { |d| seed_demo(d) }
             end
app = Burl::UI::App.new(Burl::Notes.new(initial_db.db), initial_db)

# raylib's TakeScreenshot ignores the directory part of the path it is
# given -- it takes the basename and writes it under the working
# directory raylib captured during InitWindow. So to honour an absolute
# BURL_UI_SCREENSHOT the chdir has to happen here, before the window
# opens, and the capture below passes only the basename. (`path` was
# expanded to absolute above so this chdir cannot strand the `.burl`.)
if screenshot_path
  Dir.cd(File.dirname(File.expand_path(screenshot_path)))
end

# Resizable, and VSyncHint requested before the window exists (raylib's
# documented way to ask for it -- SetConfigFlags, not SetWindowState,
# which only toggles flags that are still changeable post-init).
#
# VSyncHint was added on the theory that it would fix the ~100%-of-a-core
# CPU pin, and did not -- because the spin was never about vsync. The
# actual root cause (found by strace -c: zero nanosleep calls; and gdb
# stack samples: all in EndDrawing -> WaitTime -> glfwGetTime): nixpkgs
# builds raylib with -DINCLUDE_EVERYTHING=TRUE, which enables
# SUPPORT_BUSY_WAIT_LOOP, compiling WaitTime into a pure
# `while (GetTime() < target) {}` spin -- no sleep at all, vsync
# irrelevant. Fixed by a raylib overlay in flake.nix
# (-DSUPPORT_BUSY_WAIT_LOOP=FALSE), which restores raylib's default
# partial-busy pacer (nanosleep ~95% of the wait, spin the last ~5%);
# measured afterwards at ~2.5-6% of one core, same `ps`/`top` method.
# VSyncHint stays: still correct to request for tearing, does no harm.
Raylib.set_config_flags((Raylib::ConfigFlags::WindowResizable | Raylib::ConfigFlags::VSyncHint).value)
Raylib.init_window(800, 450, "burl")

# GLFW/GLX init failure leaves raylib's window handle unset; every raylib
# call after that dereferences it and segfaults rather than raising a
# Crystal exception. Fail with a clear message instead.
#
# The message names the cause that is actually likely, because the
# obvious reading of this failure is wrong and cost a session once
# (ADR-0013): "no framebuffer config" reads as "this machine has no GPU",
# but far more often the GPU is fine and nix's libglvnd simply found no
# vendor library to dlopen, because it only looks in NixOS's
# /run/opengl-driver/lib. Running through `packages.burl-ui` or the
# devShell fixes that; running the bare binary does not.
unless Raylib.window_ready?
  STDERR.puts "burl: could not open a window -- no usable OpenGL framebuffer config."
  {% if flag?(:linux) %}
    STDERR.puts "  This is usually a missing GL vendor library, not a missing GPU."
    STDERR.puts "  Check that LD_LIBRARY_PATH contains a directory holding libGLX_mesa.so.0"
    STDERR.puts "  (currently: #{ENV["LD_LIBRARY_PATH"]? || "unset"})."
    STDERR.puts "  Run the wrapped `burl-ui` from packages.burl-ui, or use `nix develop`."
    STDERR.puts "  With no display at all, try: xvfb-run -a burl-ui"
  {% end %}
  app.db.close
  exit 1
end

# The real font, loaded exactly here and nowhere else: a font atlas is a
# GL texture, so this needs a live context (hence *after* the
# window_ready? check above) and it needs to exist before anything draws
# (hence before the frame loop). Falls back to raylib's built-in bitmap
# font, rather than failing, if no path was baked in at build time or
# the file is gone -- see `Burl::UI::Fonts`.
app.font = Burl::UI::Fonts.load

# Ctrl-C/X/V reach the real system clipboard from here on. Like the
# font above this needs a live window (raylib forwards both calls to
# GLFW, which owns this process's X11 selection), and like the font it
# is installed exactly once, in the one file that is allowed to know
# raylib exists at this level -- `RaylibWidgets::TextEditor` does the
# editing and never learns where the text came from.
Burl::UI::Clipboard.install!

Raylib.set_target_fps(60)
# A floor the layout math in `app.cr` doesn't have to defend itself
# against -- panes/rows would start overlapping well before this, but
# nothing has tried to find the exact point they do, so this is a
# conservative rather than a measured minimum.
Raylib.set_window_min_size(500, 300)

# raylib's default exit key is Escape (`SetExitKey` is never called
# otherwise) -- silently fighting docs/design/0003-ui-patterns.md's
# "Esc always returns to the tree with the previous selection intact,"
# since every Escape press was *also* arming a real window close
# underneath whatever `App#build_actions`' own `"escape"` entry did.
# `BURL_UI_SCRIPT`'s `"escape"` step calls that action directly and
# never touches raylib's key callback at all, so no render scenario --
# and nothing short of a real keypress -- could ever have caught this.
# Found by actually driving the running app with real X11 input
# (`xdotool`), not by reading anything: pressing Escape from the body
# editor correctly closed it back to Tree mode for one frame, then the
# whole process exited before the next frame ever drew.
Raylib.set_exit_key(Raylib::KeyboardKey::Null)

# ---------------------------------------------------------------------
# THROWAWAY SMOKE TEST -- delete once Nuklear is really integrated.
#
# Not a feature. This exists only to prove, on a real display with real
# input, that the vendored libraylibnuklear.a + the hand-written bindings
# in burl_ui/nuklear.cr actually draw and actually receive clicks. The
# real integration (context menus, file menu) is other work, and lives in
# App, not here. Nothing in the normal app path touches this.
#
# The button's own label changes on click, so a screenshot taken after an
# xdotool click is visibly different from one taken before -- which is the
# only way to tell "nuklear is in raylib's input polling loop" apart from
# "nuklear merely rendered once".
if ENV["BURL_UI_NUKLEAR_SMOKE"]?
  ctx = Nuklear.init_nuklear(18)
  unless Nuklear.is_nuklear_valid(ctx)
    STDERR.puts "burl: InitNuklear failed"
    app.db.close
    exit 1
  end

  clicks = 0
  smoke_frame = 0
  until Raylib.close_window?
    # Input first (see the coexistence contract in burl_ui/nuklear.cr).
    Nuklear.update_nuklear(ctx)

    bounds = Nuklear::Rect.new(x: 60.0_f32, y: 60.0_f32, w: 320.0_f32, h: 140.0_f32)
    flags = Nuklear::WindowFlags::Border | Nuklear::WindowFlags::Title |
            Nuklear::WindowFlags::Movable
    if Nuklear.nk_begin(ctx, "nuklear smoke", bounds, flags.value)
      Nuklear.nk_layout_row_dynamic(ctx, 40.0_f32, 1)
      clicks += 1 if Nuklear.nk_button_label(ctx, clicks.zero? ? "click me" : "clicked #{clicks}x")
    end
    # Always paired, even when nk_begin returned false.
    Nuklear.nk_end(ctx)

    Raylib.begin_drawing
    Raylib.clear_background(Burl::UI::App::BACKGROUND)
    # Nuklear draws last, on top of everything else.
    Nuklear.draw_nuklear(ctx)
    Raylib.end_drawing

    smoke_frame += 1
    if screenshot_path && smoke_frame >= screenshot_frames
      Raylib.take_screenshot(File.basename(screenshot_path))
      break
    end
  end

  Nuklear.unload_nuklear(ctx)
  Raylib.close_window
  puts "burl: nuklear smoke test ended after #{clicks} button click(s)"
  app.db.close
  exit 0
end
# ---------------------------------------------------------------------

# BURL_UI_SCRIPT replays a comma-separated action list before the first
# frame is drawn, which is how a render scenario reaches a specific view
# without an interactive user -- see Burl::UI::App#run_script.
if script = ENV["BURL_UI_SCRIPT"]?
  app.run_script(script)
end

# `app.quit_requested?` is File > Quit: the menu sets a flag rather than
# calling `Raylib.close_window` itself, which would tear down GLFW state
# from the middle of a frame this loop is still in the middle of running.
# Both ways out land on the same `app.shutdown!` below, so quitting from
# the menu saves exactly as much as closing the window does.
until Raylib.close_window? || app.quit_requested?
  app.update

  Raylib.begin_drawing
  Raylib.clear_background(Burl::UI::App::BACKGROUND)
  app.draw
  Raylib.end_drawing

  if screenshot_path && app.frame >= screenshot_frames
    # Basename only, and after end_drawing: see the chdir note above for
    # the first, and the frame-count note for the second.
    Raylib.take_screenshot(File.basename(screenshot_path))
    break
  end
end

# Final flush on window close -- whatever the debounce timers hadn't
# gotten to yet still has to land before the process exits. This used to
# be spelled out here, against this file's own `db` local; it now lives in
# `App#shutdown!` so that it acts on whichever database the app currently
# holds (File > Open database can have replaced it), and so that Nuklear's
# GL textures are freed while the window they belong to still exists --
# hence before `close_window`, not after.
app.shutdown!
Raylib.close_window

# Written after the loop, from the records captured on the frame that was
# actually photographed, so the manifest and the PNG describe the same
# frame rather than two adjacent ones.
app.write_manifest(manifest_path) if manifest_path

if screenshot_path
  written = File.join(Dir.current, File.basename(screenshot_path))
  # raylib logs its own export failures but does not report them to the
  # caller, so confirm the file is really there before claiming success —
  # a check that trusts raylib's word here would pass on a no-op.
  if File.exists?(written) && File.size(written) > 0
    puts "burl: wrote screenshot #{written} (#{File.size(written)} bytes)"
  else
    STDERR.puts "burl: screenshot was requested but #{written} was not written"
    exit 1
  end
end
