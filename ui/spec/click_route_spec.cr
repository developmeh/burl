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
