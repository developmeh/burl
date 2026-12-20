require "./spec_helper"
require "../src/burl_ui/*"

# DESK-TREENAV (plan 285, note 1675; Paul, 2026-11-22: "Every note, as
# ticked"): the row above the open note, as `App` wires it. The layout and
# the click arithmetic are `path_row_spec.cr`'s; this holds what the app
# adds: when the row shows, how far it moves the body, and what a press on
# it does. The drawing is the `path-row-*` render scenarios'. Helpers are
# prefixed `pra_`, since every ui spec shares one binary.
class Burl::UI::App
  def pra_open(id : Int64) : Nil
    # 7 px a character: a headless App has no font, so its own measure is 0.
    @path_row_measure = ->(s : String) { s.size * 7 }
    @tree.replace_items(@notes.all)
    @tree.reveal(id)
    sync_body_to_selection!
  end

  def pra_shown? : Bool
    path_row_shown?
  end

  def pra_h : Int32
    path_row_h
  end

  def pra_text_top : Int32
    guidance_section_top
  end

  def pra_titles : Array(String)
    path_row_segs.map(&.text)
  end

  def pra_open_find : Nil
    @actions["note-find"].call
  end

  def pra_click(dx : Int32, y : Int32) : Bool
    path_row_click(@body_pane_x + dx, y)
  end

  def pra_seg_x(index : Int32) : Int32
    PATH_ROW_PAD + path_row_segs[index].x + 1
  end

  def pra_in_body_pane?(y : Int32) : Bool
    in_body_pane?(@body_pane_x + 10, y)
  end

  def pra_selected_id : Int64?
    @tree.selected_row.try(&.item.id)
  end
end

describe "Burl::UI::App's path row" do
  it "shows above an open note, moves the body down by one row, and names the whole path" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      a = notes.create(nil, "Work", "")
      b = notes.create(a.id, "Plans", "")
      c = notes.create(b.id, "Active", "body of active")
      app = Burl::UI::App.new(notes, db)
      app.pra_open(c.id)
      app.pra_shown?.should be_true
      app.pra_h.should eq(Burl::UI::App::PATH_ROW_H)
      app.pra_titles.should eq ["Work", "Plans", "Active"]
      # The text starts one row lower than it would with no row.
      app.pra_text_top.should eq(Burl::UI::App::TEXT_TOP + Burl::UI::App::PATH_ROW_H)
    end
  end

  it "shows for a root note too, as just its own title" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      a = notes.create(nil, "Solo", "text")
      app = Burl::UI::App.new(notes, db)
      app.pra_open(a.id)
      app.pra_shown?.should be_true
      app.pra_titles.should eq ["Solo"]
    end
  end

  it "gives the strip to Ctrl+F's bar while it is open, and takes it back after" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      a = notes.create(nil, "Solo", "text")
      app = Burl::UI::App.new(notes, db)
      app.pra_open(a.id)
      app.pra_open_find
      app.pra_shown?.should be_false
      app.pra_h.should eq 0
      app.pra_text_top.should eq(Burl::UI::App::TEXT_TOP + Burl::UI::App::NOTE_FIND_BAR_H)
    end
  end

  it "is not where the body's carets and clicks start: a press on the row is not a body press" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      a = notes.create(nil, "Solo", "text")
      app = Burl::UI::App.new(notes, db)
      app.pra_open(a.id)
      row_h = Burl::UI::App::PATH_ROW_H
      app.pra_in_body_pane?(row_h - 1).should be_false
      app.pra_in_body_pane?(Burl::UI::App::TEXT_TOP + row_h).should be_true
    end
  end

  it "selects the ancestor a press lands on, and does nothing for the note itself or below the row" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      a = notes.create(nil, "Work", "")
      b = notes.create(a.id, "Plans", "")
      c = notes.create(b.id, "Active", "body")
      app = Burl::UI::App.new(notes, db)
      app.pra_open(c.id)
      app.pra_selected_id.should eq c.id
      # The note itself (the last segment) is not a link.
      app.pra_click(app.pra_seg_x(2), 5).should be_true
      app.pra_selected_id.should eq c.id
      # Below the row is not the row's.
      app.pra_click(app.pra_seg_x(0), Burl::UI::App::PATH_ROW_H + 4).should be_false
      app.pra_selected_id.should eq c.id
      # An ancestor selects that note.
      app.pra_click(app.pra_seg_x(0), 5).should be_true
      app.pra_selected_id.should eq a.id
    end
  end
end

class Burl::UI::App
  # The Updates view's "<- Updates" link, offered on the open note.
  def pra_offer_back(width : Int32) : Nil
    @updates_back = @body_note_id
    @body_pane_x = 0
    @body_pane_width = width
  end

  def pra_back_x : Int32
    updates_back_bounds.not_nil![0]
  end

  def pra_back_y : Int32
    updates_back_bounds.not_nil![1]
  end

  def pra_path_end : Int32
    seg = path_row_segs.last
    PATH_ROW_PAD + seg.x + seg.w
  end

  def pra_back_pressable?(px : Int32, py : Int32) : Bool
    updates_back_at?(px, py)
  end

  def pra_set_no_back : Nil
    @updates_back = nil
  end

  def pra_click_abs(px : Int32, py : Int32) : Bool
    path_row_click(px, py)
  end
end

describe "Burl::UI::App's path row beside the Updates link" do
  it "puts the link below the row, over the note's first line, where it can be pressed" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      a = notes.create(nil, "Solo", "text")
      app = Burl::UI::App.new(notes, db)
      app.pra_open(a.id)
      app.pra_offer_back(300)
      # Under the row: the same place as with no row, one row lower.
      app.pra_back_y.should eq(Burl::UI::App::TEXT_TOP + Burl::UI::App::PATH_ROW_H)
      # ... and so a press on it is inside the pane and is the link's.
      app.pra_back_pressable?(app.pra_back_x + 2, app.pra_back_y + 1).should be_true
      app.pra_click_abs(app.pra_back_x + 2, app.pra_back_y + 1).should be_false
    end
  end

  it "leaves the whole row to the path, so a deep path is not cut for the link" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      a = notes.create(nil, "Workspace", "")
      b = notes.create(a.id, "Planning", "")
      c = notes.create(b.id, "Active items", "body")
      app = Burl::UI::App.new(notes, db)
      app.pra_open(c.id)
      app.pra_offer_back(300)
      app.pra_titles.should eq ["Workspace", "Planning", "Active items"]
      # The row is still the row's above the link's place.
      app.pra_click_abs(2, 5).should be_true
    end
  end

  it "takes the link back up when no row shows (control: Ctrl+F's bar has the strip)" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      a = notes.create(nil, "Solo", "text")
      app = Burl::UI::App.new(notes, db)
      app.pra_open(a.id)
      app.pra_offer_back(300)
      app.pra_open_find
      app.pra_shown?.should be_false
      app.pra_back_y.should eq(Burl::UI::App::TEXT_TOP + Burl::UI::App::NOTE_FIND_BAR_H)
    end
  end
end

class Burl::UI::App
  def pra_row_hit?(dx : Int32, y : Int32) : Bool
    path_row_hit?(@body_pane_x + dx, y)
  end

  def pra_manifest_titles : Array(String)
    path_row_titles
  end

  def pra_tree_changed(notes : Burl::Notes) : Nil
    @tree.replace_items(notes.all)
  end
end

# The manifest's `path_row` (plan 2623 slice 2b). s28's full render failed
# 126 typing scenarios with `ManifestReadError` in `manifest_body`: an edit
# moves the tree's revision past the row's cache, and the manifest, written
# after the database has closed, asked the notebook again. Predicted: it
# names the chain the last frame drew, even after the notebook and the
# tree have changed since.
describe "Burl::UI::App's path row in the render manifest" do
  it "names the titles the row last drew, without reading the notebook again" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      a = notes.create(nil, "Work", "")
      b = notes.create(a.id, "Active", "text")
      app = Burl::UI::App.new(notes, db)
      app.pra_open(b.id)
      app.pra_titles.should eq ["Work", "Active"]
      notes.rename(a.id, "Home")
      app.pra_tree_changed(notes)
      app.pra_manifest_titles.should eq ["Work", "Active"]
      # The control: the row itself reads the change on its next frame.
      app.pra_titles.should eq ["Home", "Active"]
    end
  end
end

describe "Burl::UI::App's path row and a real press" do
  # `#update_tree` offers `#path_row_hit?` to `PressRoute.tree_press` as a
  # target of its own, because the row is above `#in_body_pane?`: a real
  # press there otherwise reaches the tree and is dropped, while a scripted
  # `click:` calls `#handle_click` and passes (measured on a real display).
  it "is a target exactly where the row is drawn, and not below it or while the row is hidden" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      a = notes.create(nil, "Solo", "text")
      app = Burl::UI::App.new(notes, db)
      app.pra_open(a.id)
      row_h = Burl::UI::App::PATH_ROW_H
      app.pra_row_hit?(10, 0).should be_true
      app.pra_row_hit?(10, row_h - 1).should be_true
      app.pra_row_hit?(10, row_h).should be_false
      app.pra_row_hit?(-1, 5).should be_false
      app.pra_open_find
      app.pra_row_hit?(10, 5).should be_false
    end
  end
end
