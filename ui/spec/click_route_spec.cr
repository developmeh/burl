require "./spec_helper"
require "../src/burl_ui/*"

# Plan 285, "A scripted `click:` bypasses `PressRoute`" (REVIEW 1698): a
# scripted press takes the route a real press takes, so a press the real
# route would drop does nothing when a scenario scripts it.
#
# The property, over every pixel of a 1280x800 window in Tree mode: where
# `PressRoute.tree_press` hands the press to the tree and the point is not
# in the tree pane, the tree drops it, and a scripted `click:` there must
# leave the app as it found it. Helpers are prefixed `crs_`, since every ui
# spec shares one binary.
class Burl::UI::App
  def crs_setup(id : Int64) : Nil
    # 7 px a character: a headless App has no font, so its own measure is 0.
    @path_row_measure = ->(s : String) { s.size * 7 }
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(INITIAL_TREE_PANE_WIDTH)
    @tree.replace_items(@notes.all)
    @tree.reveal(id)
    sync_body_to_selection!
  end

  # What `#update_tree` asks, for a left press.
  def crs_dropped?(x : Int32, y : Int32) : Bool
    route = tree_press_route(x, y, true, false)
    route == Burl::UI::PressRoute::TreePress::TreeMouse && !@panes.tree.contains?(x, y)
  end

  def crs_state : String
    "#{@tree.selected_row.try(&.item.id)}|#{@mode}|#{@body_note_id}|#{@link_status}"
  end

  def crs_click(x : Int32, y : Int32) : Nil
    scripted_click(x, y)
  end
end

describe "Burl::UI::App's scripted click and a real press" do
  it "does nothing wherever the real route drops the press" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      a = notes.create(nil, "Work", "")
      b = notes.create(a.id, "Plans", "")
      c = notes.create(b.id, "Active", "hello [[Work]]\nline two\n- [ ] task")
      app = Burl::UI::App.new(notes, db)
      app.crs_setup(c.id)
      dropped = 0
      moved = [] of String
      (0...800).step(3) do |y|
        (0...1280).step(3) do |x|
          next unless app.crs_dropped?(x, y)
          dropped += 1
          before = app.crs_state
          app.crs_click(x, y)
          moved << "#{x},#{y}: #{before} -> #{app.crs_state}" if app.crs_state != before
          app.crs_setup(c.id)
        end
      end
      dropped.should be > 0 # the fixture fired: the window has points the tree drops
      moved.should eq([] of String)
    end
  end

  it "still selects the note named by an ancestor on the path row" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      a = notes.create(nil, "Work", "")
      b = notes.create(a.id, "Plans", "")
      c = notes.create(b.id, "Active", "text")
      app = Burl::UI::App.new(notes, db)
      app.crs_setup(c.id)
      before = app.crs_state
      # "Work" is the first segment; 14 px lands inside it at 7 px a character.
      app.crs_click(app.body_pane_x + 14, 11)
      app.crs_state.should_not eq before
    end
  end
end

class Burl::UI::App
  def crs_edit! : Nil
    @actions["edit-body"].call
  end

  def crs_mode : Mode
    @mode
  end

  def crs_right_click(x : Int32, y : Int32) : Nil
    scripted_right_click(x, y)
  end

  def crs_menu_open? : Bool
    @mode == Mode::ContextMenu || @mode == Mode::SpellMenu
  end

  def crs_tree_row_point : {Int32, Int32}
    {@panes.tree.x + 40, PANEL_Y + views_band_h + ROW_HEIGHT // 2}
  end

  def crs_footer_point : {Int32, Int32}
    {@panes.body.x + 20, content_h + 4}
  end

  def crs_edit_route(x : Int32, y : Int32, left : Bool, right : Bool) : Burl::UI::PressRoute::Gesture
    edit_body_press(x, y, left, right).gesture
  end
end

# The editor's half (plan 285, REVIEW 1698, follow-up). A real press while
# the caret is in the body goes through `PressRoute.body_gesture` first: a
# press on a tree row leaves the editor and then clicks, a press on a dead
# strip leaves it, a right-click on a dead strip does nothing.
describe "Burl::UI::App's scripted click in the editor and a real press" do
  it "leaves the editor, as a real press on a tree row does" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      a = notes.create(nil, "Work", "")
      c = notes.create(a.id, "Active", "text")
      app = Burl::UI::App.new(notes, db)
      app.crs_setup(c.id)
      app.crs_edit!
      app.crs_mode.should eq Burl::UI::App::Mode::EditBody # the fixture fired
      x, y = app.crs_tree_row_point
      app.crs_click(x, y)
      app.crs_mode.should eq Burl::UI::App::Mode::Tree
    end
  end

  it "leaves the editor on the footer, as a real press there does, and clicks nothing" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      c = notes.create(nil, "Active", "text")
      app = Burl::UI::App.new(notes, db)
      app.crs_setup(c.id)
      app.crs_edit!
      x, y = app.crs_footer_point
      app.crs_click(x, y)
      app.crs_mode.should eq Burl::UI::App::Mode::Tree
    end
  end

  it "does nothing for a right-click the real route drops in the editor" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      c = notes.create(nil, "Active", "text")
      app = Burl::UI::App.new(notes, db)
      app.crs_setup(c.id)
      app.crs_edit!
      x, y = app.crs_footer_point
      app.crs_edit_route(x, y, false, true).should eq Burl::UI::PressRoute::Gesture::Ignore # the fixture fired
      before = app.crs_state
      app.crs_right_click(x, y)
      app.crs_state.should eq before
      app.crs_menu_open?.should be_false
    end
  end

  it "still opens the tree menu for a right-click on a tree row in Tree mode" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      c = notes.create(nil, "Active", "text")
      app = Burl::UI::App.new(notes, db)
      app.crs_setup(c.id)
      x, y = app.crs_tree_row_point
      app.crs_right_click(x, y)
      app.crs_menu_open?.should be_true
    end
  end
end

class Burl::UI::App
  def crs_type!(text : String) : Nil
    @body_editor.insert_text(text)
  end
end

describe "Burl::UI::App's scripted right-click and a real press" do
  # A real right-click on a tree row while the caret is in the body leaves
  # the editor first (`LeaveAndRightClick`), which saves what was typed.
  it "leaves the editor, saving what was typed, before it opens the tree menu" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      c = notes.create(nil, "Active", "text")
      app = Burl::UI::App.new(notes, db)
      app.crs_setup(c.id)
      app.crs_edit!
      app.crs_type!("typed ")
      notes.find(c.id).not_nil!.body.should_not contain("typed") # the fixture fired: not saved yet
      x, y = app.crs_tree_row_point
      app.crs_right_click(x, y)
      app.crs_menu_open?.should be_true
      notes.find(c.id).not_nil!.body.should contain("typed")
    end
  end
end

# `drag:`'s half (plan 285, CLICKROUTE). A real drag is lifted by
# `#tree_press!` and aimed by `#aim_drag!`: outside the tree pane there is no
# drop target (#582), and a press on a row's triangle toggles it and lifts
# nothing. The scripted step used to read the target from `TreeView` alone,
# so it moved a note where no hand can drop one.
class Burl::UI::App
  def crs_roots : Array(String)
    @notes.all.select { |n| n.parent_id.nil? }.sort_by(&.sort_key).map(&.title)
  end

  def crs_drag(step : String) : Nil
    # One step, not `#run_script`: that recomputes the layout from a Raylib
    # window a headless run does not have, which shrinks the panes to 1 px.
    run_script_step(step)
  end

  def crs_body_point : {Int32, Int32}
    {@panes.body.x + 100, 300}
  end
end

describe "Burl::UI::App's scripted drag and a real drag" do
  it "moves nothing when the drop is outside the tree pane, as a real release does" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "One", "")
      notes.create(nil, "Two", "")
      last = notes.create(nil, "Three", "")
      app = Burl::UI::App.new(notes, db)
      app.crs_setup(last.id)
      before = app.crs_roots
      x1, y1 = app.crs_tree_row_point
      x2, y2 = app.crs_body_point
      app.crs_drag("drag:#{x1}:#{y1}:#{x2}:#{y2}")
      app.crs_roots.should eq before
    end
  end

  it "still moves a note when the drop is inside the tree pane" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "One", "")
      notes.create(nil, "Two", "")
      last = notes.create(nil, "Three", "")
      app = Burl::UI::App.new(notes, db)
      app.crs_setup(last.id)
      before = app.crs_roots
      x1, y1 = app.crs_tree_row_point
      # The gap under the last root, at depth 0.
      app.crs_drag("drag:#{x1}:#{y1}:#{x1}:#{y1 + 2 * 22 + 12}")
      app.crs_roots.should_not eq before
    end
  end

  it "refuses a pickup on a row's triangle, which a real press toggles" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      parent = notes.create(nil, "Parent", "")
      child = notes.create(parent.id, "Child", "")
      app = Burl::UI::App.new(notes, db)
      app.crs_setup(child.id)
      _, y1 = app.crs_tree_row_point
      expect_raises(Exception, /triangle/) do
        app.crs_drag("drag:2:#{y1}:40:#{y1 + 60}")
      end
    end
  end
end

class Burl::UI::App
  def crs_drag_target : String
    @drag_target.try(&.inspect) || "none"
  end

  def crs_dragging? : Bool
    !@drag_item_id.nil?
  end
end

# Plan 285 backlog, the remainder of CLICKROUTE: `drag-hover:` is
# `drag:` left held for the frame, and lifts and aims as `drag:` now
# does (`#scripted_drag_lifts!`, `#aim_drag!`), so a held frame cannot
# show a target no hand could aim at.
describe "Burl::UI::App's scripted drag-hover and a real held drag" do
  it "aims at nothing while held outside the tree pane, as a real drag does" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "One", "")
      notes.create(nil, "Two", "")
      last = notes.create(nil, "Three", "")
      app = Burl::UI::App.new(notes, db)
      app.crs_setup(last.id)
      x1, y1 = app.crs_tree_row_point
      x2, y2 = app.crs_body_point
      app.crs_drag("drag-hover:#{x1}:#{y1}:#{x2}:#{y2}")
      app.crs_dragging?.should be_true
      app.crs_drag_target.should eq "none"
    end
  end

  # The presence control: held over the tree, it has a target.
  it "still aims at a slot while held inside the tree pane" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "One", "")
      notes.create(nil, "Two", "")
      last = notes.create(nil, "Three", "")
      app = Burl::UI::App.new(notes, db)
      app.crs_setup(last.id)
      x1, y1 = app.crs_tree_row_point
      app.crs_drag("drag-hover:#{x1}:#{y1}:#{x1}:#{y1 + 2 * 22 + 12}")
      app.crs_drag_target.should_not eq "none"
    end
  end

  it "refuses a pickup on a row's triangle, which a real press toggles" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      parent = notes.create(nil, "Parent", "")
      child = notes.create(parent.id, "Child", "")
      app = Burl::UI::App.new(notes, db)
      app.crs_setup(child.id)
      _, y1 = app.crs_tree_row_point
      expect_raises(Exception, /triangle/) do
        app.crs_drag("drag-hover:2:#{y1}:40:#{y1 + 60}")
      end
    end
  end
end

class Burl::UI::App
  def crs_caret_count : Int32
    @body_editor.cursors.size
  end

  def crs_body_row_point(row : Int32) : {Int32, Int32}
    {@panes.body.x + 60, body_text_top + row * ROW_HEIGHT + ROW_HEIGHT // 2}
  end

  # The middle of the rich-text toolbar's first button, as drawn.
  def crs_toolbar_point : {Int32, Int32}
    bounds = rich_toolbar.buttons.first.bounds
    {bounds.x + bounds.w // 2, bounds.y + bounds.h // 2}
  end
end

# Plan 285 backlog, CLICKROUTE's remainder: `add-cursor:` is a Ctrl+click.
# A real one is routed twice: `PressRoute.body_gesture` decides the
# press's arm (the toolbar, a click-away that leaves the editor, the
# gutter...) and only its `Ignore` reaches the caret, where
# `PressRoute.body_caret` with Ctrl held answers `AddCursor` for a press in
# the editing pane. The step called `#add_body_cursor` directly, in any
# mode and at any point.
describe "Burl::UI::App's scripted add-cursor and a real Ctrl+click" do
  it "refuses a Ctrl+click on a tree row while editing, which a real one takes as a click away" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Lines", "one\ntwo\nthree")
      app = Burl::UI::App.new(notes, db)
      app.crs_setup(note.id)
      app.crs_edit!
      app.crs_mode.should eq Burl::UI::App::Mode::EditBody # the fixture fired
      x, y = app.crs_tree_row_point
      expect_raises(Exception, /add-cursor/) { app.crs_drag("add-cursor:#{x}:#{y}") }
      app.crs_caret_count.should eq 1
    end
  end

  it "refuses a Ctrl+click while reading, where no caret is added" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Lines", "one\ntwo\nthree")
      app = Burl::UI::App.new(notes, db)
      app.crs_setup(note.id)
      app.crs_mode.should eq Burl::UI::App::Mode::Tree
      x, y = app.crs_body_row_point(2)
      expect_raises(Exception, /add-cursor/) { app.crs_drag("add-cursor:#{x}:#{y}") }
    end
  end

  # The presence control: in the text, it adds a caret.
  it "adds a caret for a Ctrl+click in the body's text while editing" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Lines", "one\ntwo\nthree")
      app = Burl::UI::App.new(notes, db)
      app.crs_setup(note.id)
      app.crs_edit!
      app.crs_caret_count.should eq 1
      x, y = app.crs_body_row_point(2)
      app.crs_drag("add-cursor:#{x}:#{y}")
      app.crs_caret_count.should eq 2
    end
  end

  # Inside the editing pane but on something `PressRoute.body_gesture`
  # takes first: a real Ctrl+click on the rich-text toolbar presses the
  # button, and no caret is added. The tree-row example above cannot see
  # the gesture check, because the pane check refuses that press too.
  it "refuses a Ctrl+click on the rich-text toolbar while editing, which a real one takes as a button press" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Rich", "one\ntwo\nthree", format: "richtext")
      app = Burl::UI::App.new(notes, db)
      app.crs_setup(note.id)
      app.crs_edit!
      x, y = app.crs_toolbar_point
      app.crs_edit_route(x, y, true, false).toolbar_button?.should be_true # the fixture: a real press is the toolbar's
      expect_raises(Exception, /add-cursor/) { app.crs_drag("add-cursor:#{x}:#{y}") }
      app.crs_caret_count.should eq 1
    end
  end
end

class Burl::UI::App
  def crs_action!(name : String) : Nil
    @actions[name].call
  end

  def crs_matrix? : Bool
    matrix_view?
  end
end

private def crs_todo_app(db, &)
  notes = Burl::Notes.new(db.db)
  note = notes.create(nil, "Tasks", "(A) Ship ike:do\n(B) Plan ike:schedule", format: "todotxt")
  app = Burl::UI::App.new(notes, db)
  app.crs_setup(note.id)
  yield app
end

# Plan 285 backlog, CLICKROUTE's remainder: `matrix-drag:` and
# `matrix-drag-hover:` read the pickup and the quadrant through the same
# two lookups a real drag does, but not `#handle_matrix_mouse`'s guards:
# the matrix view, not editing, a press in the body pane, and a move past
# DRAG_THRESHOLD_PX, below which the release is a click.
describe "Burl::UI::App's scripted matrix drag and a real one" do
  it "refuses a matrix drag on a note not shown as the matrix" do
    with_test_db do |db|
      crs_todo_app(db) do |app|
        app.crs_matrix?.should be_false
        x, y = app.crs_body_row_point(0)
        expect_raises(Exception, /matrix-drag/) { app.crs_drag("matrix-drag:#{x}:#{y}:#{x}:#{y + 200}") }
        expect_raises(Exception, /matrix-drag-hover/) { app.crs_drag("matrix-drag-hover:#{x}:#{y}:#{x}:#{y + 200}") }
      end
    end
  end

  it "refuses a matrix drag while the body is being edited" do
    with_test_db do |db|
      crs_todo_app(db) do |app|
        app.crs_action!("toggle-matrix-view")
        app.crs_matrix?.should be_true # the fixture fired
        app.crs_edit!
        x, y = app.crs_body_row_point(0)
        expect_raises(Exception, /matrix-drag/) { app.crs_drag("matrix-drag:#{x}:#{y}:#{x}:#{y + 200}") }
      end
    end
  end

  it "refuses a move no further than the threshold, which a real release takes as a click" do
    with_test_db do |db|
      crs_todo_app(db) do |app|
        app.crs_action!("toggle-matrix-view")
        x, y = app.crs_body_row_point(0)
        expect_raises(Exception, /threshold/) { app.crs_drag("matrix-drag:#{x}:#{y}:#{x + 3}:#{y + 4}") }
      end
    end
  end

  # The control: a drag the guards allow goes on to the lookups, which
  # find no task at a point a headless matrix has not laid out, and
  # nothing happens, as for a real press there.
  it "lets a drag past the threshold in the matrix through to the lookups" do
    with_test_db do |db|
      crs_todo_app(db) do |app|
        app.crs_action!("toggle-matrix-view")
        x, y = app.crs_body_row_point(0)
        app.crs_drag("matrix-drag:#{x}:#{y}:#{x}:#{y + 200}")
        app.crs_drag("matrix-drag-hover:#{x}:#{y}:#{x}:#{y + 200}")
      end
    end
  end
end

class Burl::UI::App
  # The mode a scripted click meets, set directly: this asks only how
  # `#scripted_click` dispatches, not how each mode is opened.
  def crs_force_mode!(mode : Mode) : Nil
    @mode = mode
  end
end

# Plan 285 backlog, CLICKROUTE's remainder (burl-coordinator's ruling A,
# 2026-11-29): a scripted click in a mode whose own press handling it does
# not take is refused, naming the mode, rather than landing on the tree or
# the body under a panel, which no hand can do.
describe "Burl::UI::App's scripted click in a mode it does not route" do
  it "refuses a click while Help is open, naming the mode" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "One", "text")
      app = Burl::UI::App.new(notes, db)
      app.crs_setup(note.id)
      app.crs_force_mode!(Burl::UI::App::Mode::Help)
      x, y = app.crs_tree_row_point
      expect_raises(Exception, /click: .*Help/) { app.crs_click(x, y) }
    end
  end

  # The control: Find reads its press through `#handle_click`, so a
  # scripted click there is the real route and goes through.
  it "still clicks while Find is open, whose press is handle_click's" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "One", "text")
      app = Burl::UI::App.new(notes, db)
      app.crs_setup(note.id)
      app.crs_force_mode!(Burl::UI::App::Mode::Find)
      x, y = app.crs_tree_row_point
      app.crs_click(x, y)
    end
  end
end
