require "./spec_helper"
require "../src/burl_ui/*"

# REVIEW 3101: the File menu's row to the To accept page. When the list
# behind it is read, what an open menu may change, and where a press on
# the row lands. What the frame draws is in the render scenarios
# `file-menu*`. Helpers are prefixed `amr`, since every ui spec shares
# one binary.
class Burl::UI::App
  # A frame of a window with the menu closed: the first ask, landed.
  def amr_first_frame! : Nil
    accept_menu_first_ask!
    @jobs.drain
  end

  # The first frame has asked and nothing has landed yet.
  def amr_first_ask! : Nil
    accept_menu_first_ask!
  end

  # Every read that is out has landed: none outlives its notebook.
  def amr_settle! : Nil
    @jobs.drain
  end

  # The notebook moved, as after an accept on a note or another program's
  # write. No read is asked for.
  def amr_moved! : Nil
    refresh_seen!
    refresh_guidance_marks!
  end

  def amr_open! : Nil
    @actions["file-menu"].call
  end

  # A read that is out lands, and a frame of the open menu follows.
  def amr_land! : Nil
    @jobs.drain
    sync_file_menu_width!
    sync_accept_menu_row!
  end

  def amr_ask! : Nil
    to_accept_ask!
  end

  def amr_rows : Array(String)
    @file_menu.entries.map(&.label)
  end

  def amr_notes : Array(String?)
    @file_menu.entries.map(&.note)
  end

  def amr_bounds : Array(RaylibWidgets::PopupMenu::Bounds)
    Array.new(@file_menu.entries.size) { |i| @file_menu.bounds_for(i) }
  end

  def amr_menu : RaylibWidgets::PopupMenu
    @file_menu
  end

  def amr_press_at!(x : Int32, y : Int32) : Nil
    file_menu_press!(x, y)
    3.times do
      accept_page_ask!
      @jobs.drain
    end
  end

  def amr_page_empty? : Bool
    to_accept_page_shown? && !accept_page_looking? && accept_page_entries.empty?
  end

  # A page of the menu and what it left for More, as entries.
  def amr_paged(entries : Array(RaylibWidgets::PopupMenu::Entry)) : {Array(RaylibWidgets::PopupMenu::Entry), Array(RaylibWidgets::PopupMenu::Entry)}
    shown = file_menu_page(entries)
    {shown, @file_menu_overflow}
  end

  def amr_room : Int32
    overlay_budget.rows(1)
  end
end

private AMR_SCHEDULED = "Recipe: r\n  Schedule: every day at 07:00\n  Archive [[Inbox]]"
private AMR_ROW       = "Read and accept (1)..."

# A notebook with two scheduled recipes, Tidy and Sweep, neither accepted
# here unless `accepted`.
private def amr_app(accepted : Bool = false, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  state = ENV["XDG_STATE_HOME"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV["XDG_STATE_HOME"] = File.join(dir, "state")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Inbox")
        tidy = notes.create(nil, "Tidy", body: AMR_SCHEDULED, format: "recipe")
        sweep = notes.create(nil, "Sweep", body: AMR_SCHEDULED, format: "recipe")
        acceptance = Burl::Recipe::Acceptance.new(db.db, notes)
        acceptance.accept!(sweep.id).should be_true
        acceptance.accept!(tidy.id).should be_true if accepted
        db.save
        app = Burl::UI::App.new(notes, db)
        app.amr_moved!
        begin
          yield app, notes, db, tidy
        ensure
          app.amr_settle!
        end
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      state ? (ENV["XDG_STATE_HOME"] = state) : ENV.delete("XDG_STATE_HOME")
    end
  end
end

describe "REVIEW 3101: the File menu's row to the To accept page" do
  it "is there after the notebook's first read, between Serve and Settings, with its line under it" do
    amr_app do |app, _notes, db, _tidy|
      app.amr_first_frame!
      app.accept_menu_count.should eq(1)
      app.amr_open!
      rows = app.amr_rows
      at = rows.index!(AMR_ROW)
      rows[at - 1].should eq("Serve")
      rows[at + 1].should eq("Settings")
      app.amr_notes[at].should eq("Assistants and recipes wait until you accept")
      app.amr_notes.compact.size.should eq(1)
      db.db.scalar("SELECT COUNT(*) FROM recipe_acceptance").should eq(1)
    end
  end

  it "is absent while nothing waits, and the menu is then as wide and its rows as high as without it" do
    amr_app(accepted: true) do |app, _notes, _db, _tidy|
      app.amr_first_frame!
      app.accept_menu_count.should eq(0)
      app.amr_open!
      app.amr_rows.any?(&.starts_with?("Read and accept")).should be_false
      app.amr_menu.width.should eq(Burl::UI::App::FILE_MENU_WIDTH)
      top = app.amr_menu.menu_bounds.y
      app.amr_bounds.each_with_index do |b, i|
        b.should eq(RaylibWidgets::PopupMenu::Bounds.new(b.x, top + i * Burl::UI::App::FILE_MENU_ROW_H, Burl::UI::App::FILE_MENU_WIDTH, Burl::UI::App::FILE_MENU_ROW_H))
      end
    end
  end

  it "is missing from a menu opened before the first read has landed, which gains no row when it lands" do
    amr_app do |app, _notes, _db, _tidy|
      app.amr_first_ask!
      app.amr_open! # nothing has landed
      before_rows, before_bounds = app.amr_rows, app.amr_bounds
      before_rows.any?(&.starts_with?("Read and accept")).should be_false
      app.amr_land!
      app.accept_menu_count.should eq(1)
      app.amr_rows.should eq(before_rows)
      app.amr_bounds.should eq(before_bounds)
      app.run_script("escape")
      app.amr_open!
      app.amr_rows.should contain(AMR_ROW)
    end
  end

  it "stays in an open menu when nothing is left, and its page then says nothing waits" do
    amr_app do |app, notes, db, tidy|
      app.amr_first_frame!
      Burl::Recipe::Acceptance.new(db.db, notes).accept!(tidy.id).should be_true
      app.amr_moved!
      app.amr_open! # built from the read before the accept, and asks again
      before_rows, before_bounds = app.amr_rows, app.amr_bounds
      before_rows.should contain(AMR_ROW)
      app.amr_land!
      app.accept_menu_count.should eq(0)
      app.amr_rows.should eq(before_rows)
      app.amr_bounds.should eq(before_bounds)
      b = before_bounds[before_rows.index!(AMR_ROW)]
      app.amr_press_at!(b.x + 20, b.y + 5)
      app.amr_page_empty?.should be_true
      app.run_script("escape")
      app.amr_open!
      app.amr_rows.any?(&.starts_with?("Read and accept")).should be_false
    end
  end

  it "changes only its number when a read lands while the menu is open, and no row moves" do
    amr_app do |app, notes, db, _tidy|
      late = notes.create(nil, "Late", body: AMR_SCHEDULED, format: "recipe")
      db.save
      app.amr_moved!
      app.amr_first_frame!
      app.accept_menu_count.should eq(2)
      Burl::Recipe::Acceptance.new(db.db, notes).accept!(late.id).should be_true
      app.amr_moved!
      app.amr_open!
      before_rows, before_bounds = app.amr_rows, app.amr_bounds
      at = before_rows.index!("Read and accept (2)...")
      app.amr_land!
      after = app.amr_rows
      after[at].should eq(AMR_ROW)
      (after[0...at] + after[(at + 1)..]).should eq(before_rows[0...at] + before_rows[(at + 1)..])
      app.amr_bounds.should eq(before_bounds)
    end
  end

  it "opens the page from a press on either of its lines and accepts nothing; the rows around it are hit to the pixel" do
    amr_app do |app, _notes, db, _tidy|
      app.amr_first_frame!
      [3, 30].each do |dy| # the label's line, then the line under it
        app.amr_open!
        rows = app.amr_rows
        at = rows.index!(AMR_ROW)
        b = app.amr_bounds[at]
        b.h.should eq(Burl::UI::App::FILE_MENU_ROW_H + app.amr_menu.note_height)
        app.amr_menu.index_at(b.x + 20, b.y - 1).should eq(at - 1)
        app.amr_menu.index_at(b.x + 20, b.y).should eq(at)
        app.amr_menu.index_at(b.x + 20, b.y + b.h - 1).should eq(at)
        app.amr_menu.index_at(b.x + 20, b.y + b.h).should eq(at + 1)
        app.amr_menu.index_at(b.x + 20, b.y + b.h + Burl::UI::App::FILE_MENU_ROW_H - 1).should eq(at + 1)
        app.amr_menu.index_at(b.x + 20, b.y + b.h + Burl::UI::App::FILE_MENU_ROW_H).should eq(at + 2)
        app.amr_press_at!(b.x + 20, b.y + dy)
        app.to_accept_page_shown?.should be_true
        app.mode.file_menu?.should be_false
        db.db.scalar("SELECT COUNT(*) FROM recipe_acceptance").should eq(1)
        app.close_to_accept_page!
      end
    end
  end

  # How wide the line under the label makes the menu needs a font: the
  # render scenarios `file-menu*` draw it.
  it "is taller by the line under the label, and the menus it opens beside are as wide as ever" do
    amr_app do |app, _notes, _db, _tidy|
      app.amr_first_frame!
      app.amr_open!
      app.amr_menu.menu_bounds.h.should eq(app.amr_rows.size * Burl::UI::App::FILE_MENU_ROW_H + app.amr_menu.note_height)
      app.run_script("escape,file-menu,save-export-menu")
      app.amr_menu.width.should eq(Burl::UI::App::FILE_MENU_WIDTH)
    end
  end

  it "gives up the line under a label before any row goes behind More" do
    amr_app do |app, _notes, _db, _tidy|
      plain = RaylibWidgets::PopupMenu::Entry.new("Row", "escape")
      tall = RaylibWidgets::PopupMenu::Entry.new("Tall", "escape", note: "Under it")
      fits = app.amr_room // Burl::UI::App::FILE_MENU_ROW_H
      # Room for every row and the line: the line stays, and there is no More.
      shown, rest = app.amr_paged([tall] + Array.new(fits - 2, plain))
      shown.map(&.label).should_not contain("More >")
      shown.first.note.should eq("Under it")
      rest.should be_empty
      # Room for every row but not for the lines: one page, no line, no More.
      shown, rest = app.amr_paged([tall, tall] + Array.new(fits - 2, plain))
      shown.size.should eq(fits)
      shown.map(&.label).should_not contain("More >")
      shown.compact_map(&.note).should be_empty
      rest.should be_empty
      # More rows than the window holds: paged as rows without a line are,
      # all but the last slot and then More, and no row has a line on
      # either page.
      shown, rest = app.amr_paged([tall] + Array.new(fits + 2, plain))
      shown.size.should eq(fits)
      shown.last.label.should eq("More >")
      rest.size.should eq(4)
      (shown + rest).compact_map(&.note).should be_empty
    end
  end
end

# Where the first ask is made. An example that drives a frame of an App
# opens no window, and a read it never asked for could outlive its
# notebook, so the ask belongs to the window's own loop. Read off the
# source, since no spec runs that loop.
describe "REVIEW 3101: the first ask for the File menu's row" do
  amr_src = File.join(__DIR__, "..", "src")

  it "is made by the window's frame loop, before the frame's update" do
    source = File.read(File.join(amr_src, "ui.cr"))
    from = source.index("until app.leave_frame_loop?").should_not be_nil
    upto = source.index("app.update_guarded", from).should_not be_nil
    source[from...upto].should match(/^\s*app\.accept_menu_first_ask!$/m)
  end

  it "is made by no method of the app itself" do
    callers = [] of String
    Dir.glob(File.join(amr_src, "burl_ui", "**", "*.cr")).sort.each do |path|
      next if File.basename(path) == "app_accept_menu_row.cr"
      callers << File.basename(path) if File.read(path).includes?("accept_menu_first_ask!")
    end
    callers.should be_empty
  end
end
