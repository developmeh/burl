require "json"
require "raylib-cr"
require "raylib-cr/raygui"
require "burl-backend/burl"
require "./burl_ui/tree_view"
require "./burl_ui/edit_controller"
require "./burl_ui/text_editor"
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
tree = Burl::UI::TreeView.new(notes.all)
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

ROW_HEIGHT   = 22
VISIBLE_ROWS = 18
TREE_PANE_WIDTH = 380
BODY_PANE_X     = TREE_PANE_WIDTH + 20
BODY_PANE_WIDTH = 400
# Fixed character-column budget for the body editor pane, matching
# docs/design/0003-ui-patterns.md's "one monospace face" mockup
# constraint -- with a real font metric this would be
# `BODY_PANE_WIDTH / char_width`, but nothing in this file has measured
# an actual glyph yet (draw_text's own default font is used as-is), so a
# fixed column count is the honest placeholder rather than a made-up
# pixel-to-character conversion.
BODY_WRAP_COLUMNS = 48

# D3/D4: keyboard tree editing (docs/design/0001-ui-overview.md SS5's
# binding choices -- Enter for a sibling, F2 for rename, Tab/Shift-Tab to
# re-parent, Ctrl-E to edit the selected note's body, Escape to leave any
# mode and go back to the tree per docs/design/0003-ui-patterns.md's
# "exactly one way back from every state") wired against
# `Burl::UI::EditController` and `Burl::UI::TextEditor`, whose own specs
# (ui/spec/edit_controller_spec.cr, ui/spec/text_editor_spec.cr) cover
# the actual create/rename/move/delete/undo and cursor/selection/wrap
# logic headlessly. What's here is only the raylib-specific glue --
# reading keys, driving raygui's `GuiTextBox` for inline rename, drawing
# wrapped body text -- which (like the rest of this file, see
# HANDOFF.md) compiles and links but has not been visually verified in
# this sandbox (no GPU/GLX).
enum Mode
  Tree
  Rename
  EditBody
end

mode = Mode::Tree
RENAME_BUFFER_SIZE = 256
rename_buffer = Bytes.new(RENAME_BUFFER_SIZE, 0_u8)

body_editor = Burl::UI::TextEditor.new
body_note_id = nil.as(Int64?)

ctrl_down = -> { Raylib::KeyboardKey::LeftControl.down? || Raylib::KeyboardKey::RightControl.down? }
shift_down = -> { Raylib::KeyboardKey::LeftShift.down? || Raylib::KeyboardKey::RightShift.down? }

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

def flush_body!(notes : Burl::Notes, body_note_id : Int64?, body_editor : Burl::UI::TextEditor,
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
      title_bytes = row.note.title.to_slice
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
      body_note_id = row.note.id
      body_editor = Burl::UI::TextEditor.new(row.note.body)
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
      collapsed.each { |r| tree.expand(r.note.id) }
    end
    nil
  },
}

# BURL_UI_SCRIPT replays a comma-separated action list before the first
# frame is drawn, which is how a render scenario reaches a specific view
# without an interactive user. Safe to run before the loop: these mutate
# widget state only, and the draw loop is a pure function of that state.
if script = ENV["BURL_UI_SCRIPT"]?
  script.split(',').each do |step|
    step = step.strip
    next if step.empty?
    unless action = actions[step]?
      STDERR.puts "burl: unknown script action #{step.inspect}"
      STDERR.puts "  known actions: #{actions.keys.sort.join(", ")}"
      Raylib.close_window
      db.close
      exit 2
    end
    action.call
  end
end

# Layout constants, named rather than inlined because the manifest below
# reports them and the region rules trust that report. A literal repeated
# between the drawing code and the manifest is exactly the drift that
# would make a rule assert something the screen never promised — so these
# are derived from the pane widths above rather than restated.
WINDOW_W  = 800
WINDOW_H  = 450
PANEL_X   =  4
PANEL_Y   =  8
PANEL_W   = TREE_PANE_WIDTH - 8
PANEL_H   = ROW_HEIGHT * VISIBLE_ROWS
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
# leave this undefined.
body_lines = 0

until Raylib.close_window?
  frame += 1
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
      body_editor.move_up(BODY_WRAP_COLUMNS, extending) if Raylib::KeyboardKey::Up.pressed?
      body_editor.move_down(BODY_WRAP_COLUMNS, extending) if Raylib::KeyboardKey::Down.pressed?
      body_editor.move_home(extending) if Raylib::KeyboardKey::Home.pressed?
      body_editor.move_end(extending) if Raylib::KeyboardKey::End.pressed?
      body_editor.insert_newline if Raylib::KeyboardKey::Enter.pressed?
      body_editor.delete_backward if Raylib::KeyboardKey::Backspace.pressed?
      body_editor.delete_forward if Raylib::KeyboardKey::Delete.pressed?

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
  # half of D2: only the rows actually on screen ever get drawn.
  scroll_offset = 0
  scroll_offset = selected - VISIBLE_ROWS + 1 if selected >= scroll_offset + VISIBLE_ROWS
  scroll_offset = selected if selected < scroll_offset

  Raylib.begin_drawing
  Raylib.clear_background(BACKGROUND)

  drawn_rows.clear
  rows.each_with_index do |row, i|
    next if i < scroll_offset || i >= scroll_offset + VISIBLE_ROWS
    y = (i - scroll_offset) * ROW_HEIGHT + TEXT_TOP
    marker = row.has_children ? (row.expanded ? "v " : "> ") : "  "
    text = "#{"  " * row.depth}#{marker}#{row.note.title}"
    if i == selected
      Raylib.draw_rectangle(PANEL_X, y - 2, PANEL_W, ROW_HEIGHT, HIGHLIGHT)
    end
    if mode == Mode::Rename && i == selected
      bounds = Raylib::Rectangle.new(x: TEXT_X, y: y - 2, width: TREE_PANE_WIDTH - 20, height: ROW_HEIGHT)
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
        index: i, depth: row.depth, marker: marker.strip, title: row.note.title,
        text: text, selected: i == selected,
        rendered_as: renaming ? "text_box" : "text",
        text_x: TEXT_X, text_y: y,
        text_w: renaming ? TREE_PANE_WIDTH - 20 : Raylib.measure_text(text, FONT_SIZE),
        text_h: renaming ? ROW_HEIGHT : FONT_SIZE,
        band_x: PANEL_X, band_y: y - 2, band_w: PANEL_W, band_h: ROW_HEIGHT)
    end
  end

  Raylib.draw_line(TREE_PANE_WIDTH, 0, TREE_PANE_WIDTH, WINDOW_H, Raylib::LIGHTGRAY)

  body_lines = 0
  if mode == Mode::EditBody
    wrapped = body_editor.wrapped_lines(BODY_WRAP_COLUMNS)
    body_lines = wrapped.size
    cursor_idx = body_editor.visual_index_of(body_editor.cursor, wrapped) || 0
    wrapped.each_with_index do |wl, i|
      y = i * ROW_HEIGHT + TEXT_TOP
      if i == cursor_idx
        cursor_col = body_editor.cursor.col - wl.start_col
        cursor_x = BODY_PANE_X + cursor_col * 10
        Raylib.draw_rectangle(cursor_x, y - 2, 2, ROW_HEIGHT, Raylib::BLACK)
      end
      Raylib.draw_text(wl.text, BODY_PANE_X, y, FONT_SIZE, Raylib::DARKGRAY)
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
      j.field "window" { j.object { j.field "w", WINDOW_W; j.field "h", WINDOW_H } }
      j.field "panel" do
        j.object do
          j.field "x", PANEL_X; j.field "y", PANEL_Y
          j.field "w", PANEL_W; j.field "h", PANEL_H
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
          emit_region.call("tree", 0, 0, TREE_PANE_WIDTH, WINDOW_H)
          # Two pixels wide for a one-pixel line: `draw_line(380, ...)`
          # actually rasterises at x=379 here, and which side of the
          # coordinate a thin line lands on is a GL/driver detail rather
          # than something raylib pins down. Spanning both keeps the
          # "divider is drawn" rule meaningful (it still fails outright
          # if the line disappears) without asserting a rasterisation
          # convention we do not control. Measured, not assumed.
          emit_region.call("divider", TREE_PANE_WIDTH - 1, 0, 2, WINDOW_H)
          if mode == Mode::EditBody
            emit_region.call("body", BODY_PANE_X, 0, BODY_PANE_WIDTH, WINDOW_H)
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
