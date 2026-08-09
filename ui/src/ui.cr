require "json"
require "raylib-cr"
require "raylib-cr/raygui"
require "burl-backend/burl"
require "raylib-widgets/tree_view"
require "raylib-widgets/text_editor"
require "raylib-widgets/splitter"
require "raylib-widgets/scrollbar"
require "raylib-widgets/popup_menu"
require "./burl_ui/edit_controller"
require "./burl_ui/autosaver"

# D2 spike: no `.burl` picker yet (that's later UI work), so a path can be
# given on the command line; absent that, open (or seed, on first run) a
# small demo file so there is always something real to render against.
path = File.expand_path(ARGV[0]? || File.join(Dir.tempdir, "burl-ui-demo.burl"))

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

# BURL_UI_MANIFEST writes a JSON record of what the draw loop actually
# drew for the captured frame: every row's text, depth, marker and
# selection state, plus the exact rectangles each occupies.
#
# This is the scene graph a vision model would otherwise have to infer
# from the pixels. We own the renderer, so it can be emitted as ground
# truth instead — and the geometry is measured with raylib's own
# MeasureText rather than recomputed from a second guess at the layout,
# so the manifest cannot disagree with the pixels about *where* things
# are. That is what makes it usable as a map for the region rules in
# ui/spec/render/rules.cr.
#
# Expanded before the chdir screenshot mode performs, so a relative path
# still resolves against the directory the user ran from.
manifest_path = ENV["BURL_UI_MANIFEST"]?.try { |p| File.expand_path(p) }

def seed_demo(db : Burl::Database)
  sql = db.db
  sql.exec "INSERT INTO notes (id, parent_id, sort_key, title, body) VALUES (1, NULL, 1.0, 'Welcome', 'Start here.')"
  sql.exec "INSERT INTO notes (id, parent_id, sort_key, title, body) VALUES (2, 1, 1.0, 'Getting started', 'D2 tree spike.')"
  sql.exec "INSERT INTO notes (id, parent_id, sort_key, title, body) VALUES (3, 1, 2.0, 'Examples', '')"
  sql.exec "INSERT INTO notes (id, parent_id, sort_key, title, body) VALUES (4, 3, 1.0, 'A nested note', 'Depth 2.')"
  sql.exec "INSERT INTO notes (id, parent_id, sort_key, title, body) VALUES (5, 3, 2.0, 'Another one', '')"
  sql.exec "INSERT INTO notes (id, parent_id, sort_key, title, body) VALUES (6, NULL, 2.0, 'Second root note', '')"
  db.save
end

db = File.exists?(path) ? Burl::Database.open(path) : Burl::Database.create(path).tap { |d| seed_demo(d) }
notes = Burl::Notes.new(db.db)
tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
ctl = Burl::UI::EditController.new(notes, tree)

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
# VSyncHint was added on the theory that it would also fix a real bug
# found this session: this window measured pinning ~100% of a CPU core
# continuously (`ps -o %cpu`, sampled twice a second apart, both ~99.9%)
# even with set_target_fps(60) below, suggesting EndDrawing's buffer swap
# had nothing to actually block on and raylib's frame-pacing was spinning
# instead of sleeping. That theory did NOT pan out -- the same ~101%
# reading persisted after adding this flag, re-measured the same way.
# Left in anyway (it's still correct to request for tearing, and does no
# harm), but the CPU root cause is still open. Whoever picks this up
# next should profile it (perf top / strace -c against the live process)
# rather than guess a second time -- see HANDOFF.md.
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
  db.close
  exit 1
end

Raylib.set_target_fps(60)
# A floor the layout math below doesn't have to defend itself against --
# panes/rows would start overlapping well before this, but nothing has
# tried to find the exact point they do, so this is a conservative rather
# than a measured minimum.
Raylib.set_window_min_size(500, 300)

ROW_HEIGHT = 22
# Where the tree/body split starts -- a `Splitter` (raylib-widgets) now
# owns this at runtime, but the render harness's 14 committed goldens were
# all recorded with the divider here, so moving this default would be a
# silent break of every one of them, not just a number.
INITIAL_TREE_PANE_WIDTH = 380
DIVIDER_GAP = 20 # px between the divider and the body pane's left edge

# D3/D4: keyboard tree editing (docs/design/0001-ui-overview.md SS5's
# binding choices -- Enter for a sibling, F2 for rename, Tab/Shift-Tab to
# re-parent, Ctrl-E to edit the selected note's body, Escape to leave any
# mode and go back to the tree per docs/design/0003-ui-patterns.md's
# "exactly one way back from every state") plus mouse input added this
# session (resizable window, a draggable pane divider, click-to-select/
# expand, wheel and thumb-drag scrolling) -- wired against
# `Burl::UI::EditController`, `RaylibWidgets::TreeView`/`TextEditor`
# (widget logic, specced in raylib-widgets/spec/) and `RaylibWidgets::
# Splitter`/`Scrollbar` (mouse-state machines, specced the same way).
# What's here is only the raylib-specific glue -- reading keys and mouse
# state, driving raygui's `GuiTextBox` for inline rename, drawing wrapped
# body text -- which (like the rest of this file, see HANDOFF.md) is
# checked by `checks.burl-ui-render` (ADR-0013), not just compiled.
enum Mode
  Tree
  Rename
  EditBody
end

mode = Mode::Tree
RENAME_BUFFER_SIZE = 256
rename_buffer = Bytes.new(RENAME_BUFFER_SIZE, 0_u8)

body_editor = RaylibWidgets::TextEditor.new
body_note_id = nil.as(Int64?)

ctrl_down = -> { Raylib::KeyboardKey::LeftControl.down? || Raylib::KeyboardKey::RightControl.down? }
shift_down = -> { Raylib::KeyboardKey::LeftShift.down? || Raylib::KeyboardKey::RightShift.down? }

# Mouse widgets (raylib-widgets, this session): the divider drag, and the
# tree/body panes' scroll position. Both start life owning exactly the
# fixed values this file used to hardcode (380, and the keep-selection-
# visible arithmetic that used to be inlined in the draw loop), so a
# default run's first frame is pixel-identical to before either widget
# existed -- verified by the unchanged golden images, not assumed.
splitter = RaylibWidgets::Splitter.new(position: INITIAL_TREE_PANE_WIDTH, min: 200, max: 700)
tree_scroll = RaylibWidgets::Scrollbar.new
body_scroll = RaylibWidgets::Scrollbar.new

# Two-tier autosave (`Burl::UI::Autosaver`, HANDOFF.md's previously-open
# question): a short debounce flushes the in-memory `TextEditor` buffer
# into `Notes#set_body` -- a single cheap `UPDATE`, WAL-protected the
# instant it runs -- so an in-progress edit doesn't sit undurable in
# memory for minutes just because the user hasn't pressed Escape yet. A
# longer debounce drives the actual `Database#save` (WAL checkpoint +
# lean-tail ZIP rebuild), which is O(every note) and not worth paying on
# every keystroke now that WAL (not `#save`) is what makes committed
# writes crash-safe -- `#save`'s remaining job is keeping the derived
# tail fresh and bounding WAL file growth.
body_autosaver = Burl::UI::Autosaver.new(idle_seconds: 1.5, max_interval_seconds: 15.0)
tail_autosaver = Burl::UI::Autosaver.new(idle_seconds: 5.0, max_interval_seconds: 60.0)

def flush_body!(notes : Burl::Notes, body_note_id : Int64?, body_editor : RaylibWidgets::TextEditor,
                 body_autosaver : Burl::UI::Autosaver, tail_autosaver : Burl::UI::Autosaver) : Nil
  return unless id = body_note_id
  notes.set_body(id, body_editor.text)
  body_autosaver.saved
  tail_autosaver.edited
end

# Named UI actions.
#
# The keyboard bindings in the draw loop below and the scripted steps the
# headless harness replays both dispatch through this one table, and that
# is the point of it: a harness that poked the widget through some
# private back door would be verifying a code path no user ever takes.
# Binding a key and making that behaviour testable are the same act here.
#
# Declared here rather than up with the rest of the setup because these
# close over `mode`, `body_editor` and the autosavers, so Crystal needs
# those locals to exist first.
#
# Anything added to the keyboard model belongs here, and a render
# scenario naming it belongs in ui/spec/render/scenarios.tsv.
actions : Hash(String, Proc(Nil)) = {
  "up"    => ->{ tree.move_selection(-1); nil },
  "down"  => ->{ tree.move_selection(1); nil },
  "left"  => ->{ tree.move_left; nil },
  "right" => ->{ tree.move_right; nil },

  # D3 tree editing. The `tail_autosaver.edited` calls live here rather
  # than at the binding sites, so a scripted run and a real keypress
  # leave exactly the same state behind, autosave timers included.
  "create-sibling" => ->{ ctl.create_sibling_after_selected; tail_autosaver.edited },
  "delete"         => ->{ ctl.delete_selected; tail_autosaver.edited },
  "indent"         => ->{ ctl.indent_selected; tail_autosaver.edited },
  "outdent"        => ->{ ctl.outdent_selected; tail_autosaver.edited },
  "undo"           => ->{ ctl.undo; tail_autosaver.edited },
  "redo"           => ->{ ctl.redo; tail_autosaver.edited },

  "rename" => ->{
    if row = tree.selected_row
      mode = Mode::Rename
      rename_buffer.fill(0_u8)
      title_bytes = row.item.title.to_slice
      copy_len = Math.min(title_bytes.size, RENAME_BUFFER_SIZE - 1)
      title_bytes[0, copy_len].copy_to(rename_buffer)
    end
    nil
  },

  # D4. Opens the selected note's body in the editor pane — the only way
  # a render scenario can reach the second pane at all.
  "edit-body" => ->{
    if row = tree.selected_row
      flush_body!(notes, body_note_id, body_editor, body_autosaver, tail_autosaver) if mode == Mode::EditBody
      body_note_id = row.item.id
      body_editor = RaylibWidgets::TextEditor.new(row.item.body)
      mode = Mode::EditBody
    end
    nil
  },

  # "Exactly one way back from every state" (design 0003), so a scenario
  # can exercise leaving a mode and not only entering it.
  "escape" => ->{
    flush_body!(notes, body_note_id, body_editor, body_autosaver, tail_autosaver) if mode == Mode::EditBody
    mode = Mode::Tree
    nil
  },

  # Not a keybinding — a harness convenience, so a scenario can reach a
  # deep tree without spelling out a long path of arrow presses. Still
  # goes through the same public expand API the right-arrow does.
  "expand-all" => ->{
    loop do
      collapsed = tree.visible_rows.select { |r| r.has_children && !r.expanded }
      break if collapsed.empty?
      collapsed.each { |r| tree.expand(r.item.id) }
    end
    nil
  },
}

# Mouse click on the tree pane at (`px`, `py`) -- a click in the marker
# column of a row that has children toggles expand/collapse, any other
# click on a row selects it. Real mouse handling and `BURL_UI_SCRIPT`'s
# `"click:x,y"` steps both call this directly, the same "one path, not a
# scripted-only back door" rule the `actions` table follows above, just
# not foldable into that table since it takes coordinates rather than
# being zero-argument.
def handle_tree_click(tree, px : Int32, py : Int32, tree_scroll, panel_y : Int32, row_height : Int32) : Nil
  return if py < panel_y
  row_index = tree_scroll.offset + (py - panel_y) // row_height
  rows = tree.visible_rows
  return unless row = rows[row_index]?
  marker_column_width = (row.depth + 1) * 2 * 8 # "  " per depth + the marker glyph, ~8px/char
  if row.has_children && px < marker_column_width
    tree.toggle_expand(row.item.id)
  else
    tree.select_index(row_index)
  end
end

# BURL_UI_SCRIPT replays a comma-separated action list before the first
# frame is drawn, which is how a render scenario reaches a specific view
# without an interactive user. Safe to run before the loop: these mutate
# widget state only, and the draw loop is a pure function of that state.
# `"click:x:y"` steps call `handle_tree_click` directly rather than going
# through `actions` -- everything else here is zero-argument by design,
# and a click fundamentally isn't. Colon, not comma, between x and y --
# the outer script itself splits on comma, so a step containing one would
# silently fragment into two garbage steps instead of one click. Found by
# running it: the first attempt used "click:x,y" and the harness caught
# it immediately as an IndexError, not a comment that would have caught
# it first.
if script = ENV["BURL_UI_SCRIPT"]?
  script.split(',').each do |step|
    step = step.strip
    next if step.empty?
    if step.starts_with?("click:")
      x_s, y_s = step[6..].split(':')
      handle_tree_click(tree, x_s.to_i, y_s.to_i, tree_scroll, PANEL_Y, ROW_HEIGHT)
      next
    end
    unless action = actions[step]?
      STDERR.puts "burl: unknown script action #{step.inspect}"
      STDERR.puts "  known actions: #{actions.keys.sort.join(", ")}, or click:x:y"
      Raylib.close_window
      db.close
      exit 2
    end
    action.call
  end
end

# Layout: what used to be all fixed constants is now mostly recomputed
# every frame from the actual window size and the splitter's position,
# now that the window resizes and the divider drags -- named the same as
# before (lowercased: these are frame-local variables now, not
# constants) because the manifest below reports them and the region
# rules trust that report, the same "no drift between drawing and the
# manifest" reasoning that named them in the first place. What's still a
# real constant (PANEL_X, TEXT_X, TEXT_TOP, FONT_SIZE) doesn't depend on
# window size at all.
PANEL_X   =  4
PANEL_Y   =  8
TEXT_X    = 10
TEXT_TOP  = 10
FONT_SIZE = 18

BACKGROUND = Raylib::RAYWHITE
HIGHLIGHT  = Raylib::SKYBLUE

record DrawnRow,
  index : Int32,
  depth : Int32,
  marker : String,
  title : String,
  text : String,
  selected : Bool,
  rendered_as : String,
  text_x : Int32,
  text_y : Int32,
  text_w : Int32,
  text_h : Int32,
  band_x : Int32,
  band_y : Int32,
  band_w : Int32,
  band_h : Int32

frame = 0
drawn_rows = [] of DrawnRow
# Declared before the loop, not inside it: the manifest is written after
# the loop exits, and a run that never draws a frame would otherwise
# leave these undefined.
body_lines = 0
window_w = 800
window_h = 450
tree_pane_width = INITIAL_TREE_PANE_WIDTH
panel_w = tree_pane_width - 8
panel_h = 0
body_pane_x = tree_pane_width + DIVIDER_GAP
body_pane_width = 0
body_wrap_columns = 48
visible_rows = 0

until Raylib.close_window?
  frame += 1

  # Recomputed every frame, first, so both this frame's input handling
  # (hit-testing a click, wrapping the body editor for Up/Down) and its
  # drawing use the same numbers -- resizing the OS window or dragging
  # the divider takes effect on the very next frame, not with a one-frame
  # lag against whichever one happened to read a stale value.
  window_w = Raylib.get_screen_width
  window_h = Raylib.get_screen_height
  splitter.update(Raylib.get_mouse_x, Raylib::MouseButton::Left.down?)
  tree_pane_width = splitter.position
  panel_w = tree_pane_width - 8
  visible_rows = {(window_h - PANEL_Y) // ROW_HEIGHT, 1}.max
  panel_h = ROW_HEIGHT * visible_rows
  body_pane_x = tree_pane_width + DIVIDER_GAP
  body_pane_width = {window_w - body_pane_x, 1}.max
  # Still not a real font metric (that needs Raylib.measure_text against
  # whatever font/size settings eventually control, see HANDOFF.md) --
  # just no longer a flat constant blind to how wide the pane actually
  # is. 10px/char matches the same ratio the cursor-position math below
  # already assumed.
  body_wrap_columns = {body_pane_width // 10, 1}.max

  case mode
  when Mode::Rename
    if Raylib::KeyboardKey::Enter.pressed? || Raylib::KeyboardKey::KpEnter.pressed?
      # rename_buffer is a fixed-capacity, null-padded C string buffer that
      # GuiTextBox edits in place -- String.new stops at the first NUL.
      title = String.new(rename_buffer.to_unsafe.as(Pointer(UInt8)))
      ctl.rename_selected(title) unless title.empty?
      tail_autosaver.edited
      mode = Mode::Tree
    elsif Raylib::KeyboardKey::Escape.pressed?
      mode = Mode::Tree
    end
  when Mode::EditBody
    if Raylib::KeyboardKey::Escape.pressed?
      flush_body!(notes, body_note_id, body_editor, body_autosaver, tail_autosaver)
      mode = Mode::Tree
    else
      text_before = body_editor.text
      extending = shift_down.call
      body_editor.move_left(extending) if Raylib::KeyboardKey::Left.pressed?
      body_editor.move_right(extending) if Raylib::KeyboardKey::Right.pressed?
      body_editor.move_up(body_wrap_columns, extending) if Raylib::KeyboardKey::Up.pressed?
      body_editor.move_down(body_wrap_columns, extending) if Raylib::KeyboardKey::Down.pressed?
      body_editor.move_home(extending) if Raylib::KeyboardKey::Home.pressed?
      body_editor.move_end(extending) if Raylib::KeyboardKey::End.pressed?
      body_editor.insert_newline if Raylib::KeyboardKey::Enter.pressed?
      body_editor.delete_backward if Raylib::KeyboardKey::Backspace.pressed?
      body_editor.delete_forward if Raylib::KeyboardKey::Delete.pressed?

      # Click (or click-and-drag) to position the cursor --
      # `TextEditor#position_at` already did the screen-row/col ->
      # logical-position math (built for D4, never wired to a real
      # pointer until now) and `#move_to` (added this session for exactly
      # this) jumps the cursor there directly. A press sets the cursor;
      # continuing to hold and move extends the selection to the new
      # point the same way Shift-arrow does, since both are "move with
      # extending: true" as far as `TextEditor` is concerned -- a drag
      # has no selection logic of its own beyond that.
      mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
      clicking = Raylib::MouseButton::Left.pressed?
      dragging = Raylib::MouseButton::Left.down? && !clicking
      if (clicking || dragging) && mx >= body_pane_x && my >= TEXT_TOP
        visual_row = body_scroll.offset + (my - TEXT_TOP) // ROW_HEIGHT
        visual_col = (mx - body_pane_x) // 10
        pos = body_editor.position_at(body_wrap_columns, visual_row, visual_col)
        body_editor.move_to(pos, extending: dragging)
      end
      # Mouse wheel scrolls the body pane directly -- independent of
      # where the cursor is, the same "wheel moves the view, arrows move
      # the cursor" split every text editor makes.
      wheel = Raylib.get_mouse_wheel_move
      body_scroll.scroll(-(wheel * 3).to_i) if wheel != 0 && mx >= body_pane_x

      if ctrl_down.call
        if Raylib::KeyboardKey::Z.pressed?
          shift_down.call ? body_editor.redo : body_editor.undo
        elsif Raylib::KeyboardKey::Y.pressed?
          body_editor.redo
        elsif Raylib::KeyboardKey::C.pressed?
          body_editor.copy
        elsif Raylib::KeyboardKey::X.pressed?
          body_editor.cut
        elsif Raylib::KeyboardKey::V.pressed?
          body_editor.paste
        end
      else
        # raylib queues typed characters separately from key-press
        # events specifically so a caller can drain more than one per
        # frame; GetCharPressed returns 0 once the queue is empty.
        while (ch = Raylib.get_char_pressed) != 0
          body_editor.insert_char(ch.chr)
        end
      end

      # A single before/after text compare per frame -- cheap at
      # single-note-body scale (the same "not worth optimising further"
      # call this file already makes elsewhere) -- is simpler and just
      # as correct as threading an `edited` call through every one of
      # the dozen call sites above, including undo/redo, which change
      # the text without going through any single "this is an edit"
      # chokepoint.
      body_autosaver.edited if body_editor.text != text_before
    end
  else # Mode::Tree
    # Every tree-mode binding dispatches through `actions` — see the note
    # on that table. Anything reachable only by a direct call here is
    # unreachable from a render scenario, and so goes unverified.
    actions["up"].call if Raylib::KeyboardKey::Up.pressed?
    actions["down"].call if Raylib::KeyboardKey::Down.pressed?
    actions["left"].call if Raylib::KeyboardKey::Left.pressed?
    actions["right"].call if Raylib::KeyboardKey::Right.pressed?

    # Click-to-select/expand and wheel scrolling -- `handle_tree_click`
    # (declared above `actions`) is the one code path both a real click
    # and a `BURL_UI_SCRIPT` `"click:x,y"` step call, same reasoning as
    # the `actions` table itself.
    if Raylib::MouseButton::Left.pressed? && Raylib.get_mouse_x < tree_pane_width
      handle_tree_click(tree, Raylib.get_mouse_x, Raylib.get_mouse_y, tree_scroll, PANEL_Y, ROW_HEIGHT)
    end
    wheel = Raylib.get_mouse_wheel_move
    tree_scroll.scroll(-(wheel * 3).to_i) if wheel != 0 && Raylib.get_mouse_x < tree_pane_width

    if ctrl_down.call
      if Raylib::KeyboardKey::Z.pressed?
        shift_down.call ? actions["redo"].call : actions["undo"].call
      elsif Raylib::KeyboardKey::Y.pressed?
        actions["redo"].call
      elsif Raylib::KeyboardKey::E.pressed?
        actions["edit-body"].call
      end
    else
      if Raylib::KeyboardKey::Enter.pressed?
        actions["create-sibling"].call
      elsif Raylib::KeyboardKey::Delete.pressed? || Raylib::KeyboardKey::Backspace.pressed?
        actions["delete"].call
      elsif Raylib::KeyboardKey::Tab.pressed?
        shift_down.call ? actions["outdent"].call : actions["indent"].call
      elsif Raylib::KeyboardKey::F2.pressed?
        actions["rename"].call
      end
    end
  end

  dt = Raylib.get_frame_time.to_f64
  if body_autosaver.tick(dt)
    flush_body!(notes, body_note_id, body_editor, body_autosaver, tail_autosaver)
  end
  if tail_autosaver.tick(dt)
    db.save
    tail_autosaver.saved
  end

  rows = tree.visible_rows
  selected = tree.selected
  # Keep the selected row inside the visible window -- the "virtualised"
  # half of D2, now delegated to `Scrollbar#ensure_visible` instead of
  # hand-rolled here (same arithmetic that used to be inlined; see that
  # class for the reasoning). `update` first so a resize or an edit that
  # changed the row count re-clamps `tree_scroll.offset` before anything
  # reads it this frame.
  tree_scroll.update(rows.size, visible_rows)
  tree_scroll.ensure_visible(selected)
  scroll_offset = tree_scroll.offset

  Raylib.begin_drawing
  Raylib.clear_background(BACKGROUND)

  drawn_rows.clear
  rows.each_with_index do |row, i|
    next if i < scroll_offset || i >= scroll_offset + visible_rows
    y = (i - scroll_offset) * ROW_HEIGHT + TEXT_TOP
    marker = row.has_children ? (row.expanded ? "v " : "> ") : "  "
    text = "#{"  " * row.depth}#{marker}#{row.item.title}"
    if i == selected
      Raylib.draw_rectangle(PANEL_X, y - 2, panel_w, ROW_HEIGHT, HIGHLIGHT)
    end
    if mode == Mode::Rename && i == selected
      bounds = Raylib::Rectangle.new(x: TEXT_X, y: y - 2, width: tree_pane_width - 20, height: ROW_HEIGHT)
      Raygui.text_box(bounds, rename_buffer.to_unsafe.as(Pointer(LibC::Char)), RENAME_BUFFER_SIZE, true)
    else
      Raylib.draw_text(text, TEXT_X, y, FONT_SIZE, Raylib::BLACK)
    end

    # Recorded from the same values just passed to raylib, in the same
    # iteration -- not reconstructed afterwards from the tree state.
    #
    # `rendered_as` distinguishes the ordinary text row from the raygui
    # text box that replaces it during a rename: they occupy the same
    # band but look nothing alike, so a region rule that assumed "text"
    # for both would assert the wrong thing about half of them.
    if manifest_path
      renaming = mode == Mode::Rename && i == selected
      drawn_rows << DrawnRow.new(
        index: i, depth: row.depth, marker: marker.strip, title: row.item.title,
        text: text, selected: i == selected,
        rendered_as: renaming ? "text_box" : "text",
        text_x: TEXT_X, text_y: y,
        text_w: renaming ? tree_pane_width - 20 : Raylib.measure_text(text, FONT_SIZE),
        text_h: renaming ? ROW_HEIGHT : FONT_SIZE,
        band_x: PANEL_X, band_y: y - 2, band_w: panel_w, band_h: ROW_HEIGHT)
    end
  end

  Raylib.draw_line(tree_pane_width, 0, tree_pane_width, window_h, Raylib::LIGHTGRAY)

  body_lines = 0
  if mode == Mode::EditBody
    wrapped = body_editor.wrapped_lines(body_wrap_columns)
    body_lines = wrapped.size
    cursor_idx = body_editor.visual_index_of(body_editor.cursor, wrapped) || 0
    # The body pane was drawing every wrapped line unconditionally before
    # this session -- harmless with the demo seed's short bodies, a real
    # bug the moment a body actually grew past the window. Virtualised
    # the same way the tree pane always was, now that `body_scroll`
    # exists to own the offset.
    body_scroll.update(wrapped.size, visible_rows)
    body_scroll.ensure_visible(cursor_idx)
    wrapped.each_with_index do |wl, i|
      next if i < body_scroll.offset || i >= body_scroll.offset + visible_rows
      y = (i - body_scroll.offset) * ROW_HEIGHT + TEXT_TOP
      if i == cursor_idx
        cursor_col = body_editor.cursor.col - wl.start_col
        cursor_x = body_pane_x + cursor_col * 10
        Raylib.draw_rectangle(cursor_x, y - 2, 2, ROW_HEIGHT, Raylib::BLACK)
      end
      Raylib.draw_text(wl.text, body_pane_x, y, FONT_SIZE, Raylib::DARKGRAY)
    end
  end

  Raylib.end_drawing

  if screenshot_path && frame >= screenshot_frames
    # Basename only, and after end_drawing: see the chdir note above for
    # the first, and the frame-count note for the second.
    Raylib.take_screenshot(File.basename(screenshot_path))
    break
  end
end

# Final flush on window close -- whatever the debounce timers hadn't
# gotten to yet still has to land before the process exits.
flush_body!(notes, body_note_id, body_editor, body_autosaver, tail_autosaver) if mode == Mode::EditBody
db.save if tail_autosaver.dirty?
Raylib.close_window

# Written after the loop, from the records captured on the frame that was
# actually photographed, so the manifest and the PNG describe the same
# frame rather than two adjacent ones.
if manifest_path
  colour = ->(c : Raylib::Color) { [c.r.to_i, c.g.to_i, c.b.to_i] }
  File.write(manifest_path, JSON.build(indent: "  ") do |j|
    j.object do
      j.field "window" { j.object { j.field "w", window_w; j.field "h", window_h } }
      j.field "panel" do
        j.object do
          j.field "x", PANEL_X; j.field "y", PANEL_Y
          j.field "w", panel_w; j.field "h", panel_h
        end
      end
      # Emitted rather than hardcoded in the rule checker: a theme change
      # should not quietly turn every colour assertion into a lie.
      j.field "colors" do
        j.object do
          j.field "background" { j.array { colour.call(BACKGROUND).each { |v| j.number v } } }
          j.field "highlight" { j.array { colour.call(HIGHLIGHT).each { |v| j.number v } } }
        end
      end
      # Every region this frame is allowed to have drawn into. The "no
      # ink outside" rule tests against the union of these rather than
      # one panel, because D4 made the window genuinely multi-pane —
      # tree, divider, and (only in EditBody mode) the body editor. A
      # new pane that forgets to declare itself here fails that rule,
      # which is the intended pressure: regions are a claim about the
      # layout, and the pixels are what audits the claim.
      j.field "regions" do
        j.array do
          emit_region = ->(name : String, x : Int32, y : Int32, w : Int32, h : Int32) do
            j.object do
              j.field "name", name
              j.field "bbox" { j.array { [x, y, w, h].each { |v| j.number v } } }
            end
            nil
          end
          emit_region.call("tree", 0, 0, tree_pane_width, window_h)
          # Two pixels wide for a one-pixel line: `draw_line(380, ...)`
          # actually rasterises at x=379 here, and which side of the
          # coordinate a thin line lands on is a GL/driver detail rather
          # than something raylib pins down. Spanning both keeps the
          # "divider is drawn" rule meaningful (it still fails outright
          # if the line disappears) without asserting a rasterisation
          # convention we do not control. Measured, not assumed.
          emit_region.call("divider", tree_pane_width - 1, 0, 2, window_h)
          if mode == Mode::EditBody
            emit_region.call("body", body_pane_x, 0, body_pane_width, window_h)
          end
        end
      end
      j.field "mode", mode.to_s
      j.field "body_lines", body_lines
      j.field "selected", tree.selected
      j.field "rows" do
        j.array do
          drawn_rows.each do |r|
            j.object do
              j.field "index", r.index
              j.field "depth", r.depth
              j.field "marker", r.marker
              j.field "title", r.title
              j.field "text", r.text
              j.field "selected", r.selected
              j.field "rendered_as", r.rendered_as
              j.field "text_bbox" do
                j.array { [r.text_x, r.text_y, r.text_w, r.text_h].each { |v| j.number v } }
              end
              j.field "band_bbox" do
                j.array { [r.band_x, r.band_y, r.band_w, r.band_h].each { |v| j.number v } }
              end
            end
          end
        end
      end
    end
  end)
  puts "burl: wrote manifest #{manifest_path} (#{drawn_rows.size} rows)"
end

if screenshot_path
  written = File.join(Dir.current, File.basename(screenshot_path))
  # raylib logs its own export failures but does not report them to the
  # caller, so confirm the file is really there before claiming success —
  # a check that trusts raylib's word here would pass on a no-op.
  if File.exists?(written) && File.size(written) > 0
    puts "burl: wrote screenshot #{written} (#{File.size(written)} bytes)"
  else
    STDERR.puts "burl: screenshot was requested but #{written} was not written"
    db.close
    exit 1
  end
end
db.close
