require "./spec_helper"
require "../src/burl_ui/*"

# PAIR-STRIP-NAV (plan 3239): a control drawn over or beside the panes takes a
# press in every view that draws it. Each press here goes through
# `#scripted_click`, which asks the routes a real press asks
# (`#tree_press_route`, `#edit_body_press`). The specs have no window, so the
# rectangles a draw would record are set by hand. Helpers are prefixed `pp_`,
# since every ui spec shares one binary.
class Burl::UI::App
  def pp_layout! : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(INITIAL_TREE_PANE_WIDTH)
  end

  def pp_click(x : Int32, y : Int32) : Nil
    scripted_click(x, y)
  end

  def pp_mode : Mode
    @mode
  end

  def pp_no_computers! : Nil
    use_discovery_source!(Burl::Discovery::FakeListing.new(Burl::Discovery::Listing::Snapshot.new(
      Burl::Discovery::Listing::State::Listed, [] of Burl::Discovery::Listing::Row, taken_at: Time.utc)))
  end

  # The empty page's button, in the middle of the body pane.
  def pp_get_button : {Int32, Int32}
    rect = {@body_pane_x + 100, 400, 200, 28}
    @empty_get_rect = rect
    {rect[0] + 100, rect[1] + 14}
  end

  def pp_page_listing! : Nil
    @get_list = GetList::Page
  end

  def pp_listing? : Bool
    @get_list == GetList::Page
  end

  def pp_row_button : {Int32, Int32}
    @get_row_hits.clear
    @get_row_hits << {@body_pane_x + 200, 300, 120, 22, "http://10.0.0.5:7373", "research on nixos"}
    {@body_pane_x + 260, 311}
  end

  def pp_type_link : {Int32, Int32}
    @get_type_rect = {@body_pane_x + 100, 500, 120, 22}
    {@body_pane_x + 160, 511}
  end

  # The offer, with its two buttons on the strip starting at `left`.
  def pp_offer!(left : Int32) : Nil
    offer_pairing!("nixos", "http://10.0.0.5:7373")
    pp_layout!
    @pairing_strip_hits.clear
    @pairing_strip_hits << {left, content_h + 3, 60, GET_ROW_BUTTON_H, "get-pair"}
    @pairing_strip_hits << {left + 70, content_h + 3, 70, GET_ROW_BUTTON_H, "get-pair-not-now"}
  end

  def pp_pair : {Int32, Int32}
    hit = @pairing_strip_hits[0]
    {hit[0] + 30, hit[1] + 4}
  end

  def pp_not_now : {Int32, Int32}
    hit = @pairing_strip_hits[1]
    {hit[0] + 35, hit[1] + 4}
  end

  def pp_edit! : Nil
    @actions["edit-body"].call
  end

  def pp_open(id : Int64) : Nil
    # 7 px a character: a headless App has no font, so its own measure is 0.
    @path_row_measure = ->(s : String) { s.size * 7 }
    @tree.replace_items(@notes.all)
    @tree.reveal(id)
    sync_body_to_selection!
  end

  def pp_type!(text : String) : Nil
    @body_editor.insert_text(text)
    @body_autosaver.edited
  end

  def pp_selected : Int64?
    @tree.selected_row.try(&.item.id)
  end

  # Where the strip's buttons stand: at the window's right edge, past
  # CONTEXT's x, as they are drawn, and over the body pane.
  def pp_strip_places : Array(Int32)
    [@window_w - 160, @body_pane_x + 100]
  end
end

# A window with no notebook: the empty page.
private def pp_empty(&)
  with_test_dir do |dir|
    db = Burl::Database.in_memory(File.join(dir, "untitled.burl"))
    begin
      app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
      app.pp_no_computers!
      app.pp_layout!
      yield app
    ensure
      db.close
    end
  end
end

# A window with a note two levels down open, in nav or in the editor.
private def pp_note(view : Symbol, &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    a = notes.create(nil, "Work", "")
    b = notes.create(a.id, "Plans", "text")
    app = Burl::UI::App.new(notes, db)
    app.pp_no_computers!
    app.pp_layout!
    app.pp_open(b.id)
    app.pp_edit! if view == :src
    yield app, a.id, notes, b.id
  end
end

describe "A press on the empty page" do
  it "opens the list from Get notebook" do
    pp_empty do |app|
      x, y = app.pp_get_button
      app.pp_click(x, y)
      app.pp_listing?.should be_true
    end
  end

  it "asks where to save from a listed row's button" do
    pp_empty do |app|
      app.pp_page_listing!
      x, y = app.pp_row_button
      app.pp_click(x, y)
      app.pp_mode.should eq(Burl::UI::App::Mode::FileBrowser)
    end
  end

  it "opens Serve from Type an address" do
    pp_empty do |app|
      app.pp_page_listing!
      x, y = app.pp_type_link
      app.pp_click(x, y)
      app.pp_mode.should eq(Burl::UI::App::Mode::Serve)
    end
  end
end

describe "A press on the pairing strip" do
  {:nav, :src}.each do |view|
    it "answers Not now in #{view}, wherever the button stands" do
      pp_note(view) do |app, _|
        app.pp_strip_places.each do |left|
          app.pp_edit! if view == :src && app.pp_mode.tree?
          app.pp_offer!(left)
          x, y = app.pp_not_now
          app.pp_click(x, y)
          app.pair_offer.should be_nil
        end
      end
    end

    it "answers Pair... in #{view}" do
      pp_note(view) do |app, _|
        app.pp_offer!(app.pp_strip_places.last)
        x, y = app.pp_pair
        app.pp_click(x, y)
        app.pp_mode.should eq(Burl::UI::App::Mode::Serve)
      end
    end
  end
end

describe "A press on the path row above a note" do
  {:nav, :src}.each do |view|
    it "selects the ancestor it names in #{view}" do
      pp_note(view) do |app, ancestor|
        app.pp_click(app.body_pane_x + 14, 11)
        app.pp_selected.should eq(ancestor)
      end
    end
  end
end

describe "Text typed just before a press on the path row" do
  it "is saved as the press leaves the editor" do
    pp_note(:src) do |app, ancestor, notes, id|
      app.pp_type!("typed ")
      app.pp_click(app.body_pane_x + 14, 11)
      app.pp_selected.should eq(ancestor)
      notes.find(id).not_nil!.body.should contain("typed ")
    end
  end
end
