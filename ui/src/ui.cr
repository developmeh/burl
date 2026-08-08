require "raylib-cr"
require "raylib-cr/raygui"
require "burl-backend/burl"
require "./burl_ui/tree_view"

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
tree = Burl::UI::TreeView.new(Burl::Notes.new(db.db).all)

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

until Raylib.close_window?
  tree.move_selection(-1) if Raylib::KeyboardKey::Up.pressed?
  tree.move_selection(1) if Raylib::KeyboardKey::Down.pressed?
  tree.move_left if Raylib::KeyboardKey::Left.pressed?
  tree.move_right if Raylib::KeyboardKey::Right.pressed?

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
      Raylib.draw_rectangle(4, y - 2, 792, ROW_HEIGHT, Raylib::SKYBLUE)
    end
    Raylib.draw_text(text, 10, y, 18, Raylib::BLACK)
  end

  Raylib.end_drawing
end

Raylib.close_window
db.close
