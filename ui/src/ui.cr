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
path = ARGV[0]? || File.join(Dir.tempdir, "burl-ui-demo.burl")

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

Raylib.init_window(800, 450, "burl")

# GLFW/GLX init failure (no usable GL framebuffer config -- happens in
# sandboxed/headless environments without real GPU access, found while
# proving D0 out) leaves raylib's window handle unset; every raylib call
# after that dereferences it and segfaults rather than raising a Crystal
# exception. Fail with a clear message instead -- cheap, and a real
# desktop machine should never hit this path at all.
unless Raylib.window_ready?
  STDERR.puts "burl: could not open a window (no usable OpenGL/GLX framebuffer available)"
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

until Raylib.close_window?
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
    tree.move_selection(-1) if Raylib::KeyboardKey::Up.pressed?
    tree.move_selection(1) if Raylib::KeyboardKey::Down.pressed?
    tree.move_left if Raylib::KeyboardKey::Left.pressed?
    tree.move_right if Raylib::KeyboardKey::Right.pressed?

    if ctrl_down.call
      if Raylib::KeyboardKey::Z.pressed?
        shift_down.call ? ctl.redo : ctl.undo
        tail_autosaver.edited
      elsif Raylib::KeyboardKey::Y.pressed?
        ctl.redo
        tail_autosaver.edited
      elsif Raylib::KeyboardKey::E.pressed?
        if row = tree.selected_row
          flush_body!(notes, body_note_id, body_editor, body_autosaver, tail_autosaver) if mode == Mode::EditBody
          body_note_id = row.note.id
          body_editor = Burl::UI::TextEditor.new(row.note.body)
          mode = Mode::EditBody
        end
      end
    else
      if Raylib::KeyboardKey::Enter.pressed?
        ctl.create_sibling_after_selected
        tail_autosaver.edited
      elsif Raylib::KeyboardKey::Delete.pressed? || Raylib::KeyboardKey::Backspace.pressed?
        ctl.delete_selected
        tail_autosaver.edited
      elsif Raylib::KeyboardKey::Tab.pressed?
        shift_down.call ? ctl.outdent_selected : ctl.indent_selected
        tail_autosaver.edited
      elsif Raylib::KeyboardKey::F2.pressed?
        if row = tree.selected_row
          mode = Mode::Rename
          rename_buffer.fill(0_u8)
          title_bytes = row.note.title.to_slice
          copy_len = Math.min(title_bytes.size, RENAME_BUFFER_SIZE - 1)
          title_bytes[0, copy_len].copy_to(rename_buffer)
        end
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
  Raylib.clear_background(Raylib::RAYWHITE)

  rows.each_with_index do |row, i|
    next if i < scroll_offset || i >= scroll_offset + VISIBLE_ROWS
    y = (i - scroll_offset) * ROW_HEIGHT + 10
    marker = row.has_children ? (row.expanded ? "v " : "> ") : "  "
    text = "#{"  " * row.depth}#{marker}#{row.note.title}"
    if i == selected
      Raylib.draw_rectangle(4, y - 2, TREE_PANE_WIDTH - 8, ROW_HEIGHT, Raylib::SKYBLUE)
    end
    if mode == Mode::Rename && i == selected
      bounds = Raylib::Rectangle.new(x: 10, y: y - 2, width: TREE_PANE_WIDTH - 20, height: ROW_HEIGHT)
      Raygui.text_box(bounds, rename_buffer.to_unsafe.as(Pointer(LibC::Char)), RENAME_BUFFER_SIZE, true)
    else
      Raylib.draw_text(text, 10, y, 18, Raylib::BLACK)
    end
  end

  Raylib.draw_line(TREE_PANE_WIDTH, 0, TREE_PANE_WIDTH, 450, Raylib::LIGHTGRAY)

  if mode == Mode::EditBody
    wrapped = body_editor.wrapped_lines(BODY_WRAP_COLUMNS)
    cursor_idx = body_editor.visual_index_of(body_editor.cursor, wrapped) || 0
    wrapped.each_with_index do |wl, i|
      y = i * ROW_HEIGHT + 10
      if i == cursor_idx
        cursor_col = body_editor.cursor.col - wl.start_col
        cursor_x = BODY_PANE_X + cursor_col * 10
        Raylib.draw_rectangle(cursor_x, y - 2, 2, ROW_HEIGHT, Raylib::BLACK)
      end
      Raylib.draw_text(wl.text, BODY_PANE_X, y, 18, Raylib::DARKGRAY)
    end
  end

  Raylib.end_drawing
end

# Final flush on window close -- whatever the debounce timers hadn't
# gotten to yet still has to land before the process exits.
flush_body!(notes, body_note_id, body_editor, body_autosaver, tail_autosaver) if mode == Mode::EditBody
db.save if tail_autosaver.dirty?
Raylib.close_window
db.close
