require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 285, BUG WINTITLE: the OS window title names the open note as
# `<number> <title>` (Paul, 2026-10-17: "I would like the current page to
# change the pane title and include the note number at the start").
#
# This is `App#window_title`, the value `ui.cr` hands to
# `SetWindowTitle` whenever it changes. Whether the window manager shows
# it is `spec/realdisplay/window-title.sh`'s question, read off
# `_NET_WM_NAME`.
class Burl::UI::App
  def wt_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def wt_step(step : String) : Nil
    run_script(step)
  end

  # What a frame does before it draws: the footer's file size and the
  # body loaded from the selection.
  def wt_detect! : Nil
    detect_external_change!
  end

  def wt_frame! : Nil
    refresh_db_file_size
    sync_body_to_selection!
  end

  # The frame's once-a-frame `stat` for a notebook moved off its path.
  def wt_poll_away! : Nil
    poll_away!
  end
end

# `closes: true` for an example whose app closes the database itself
# (`new-empty-database`); a second close here would be its own failure.
private def with_titled_app(name = "notes.burl", closes = false, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    db = Burl::Database.create(File.join(dir, name))
    begin
      notes = Burl::Notes.new(db.db)
      yield db, notes, dir
    ensure
      db.close unless closes
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "the OS window title (plan 285, BUG WINTITLE)" do
  # The control the rest depend on: the notebook holds a note, but none
  # has been loaded into the body, so the title is the file's name. A
  # number in the titles below comes from opening a note, not from the
  # note existing.
  it "names the notebook's file before a note is open" do
    with_titled_app("project.burl") do |db, notes, _|
      notes.create(nil, "First", "body")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.window_title.should eq("project.burl")
    end
  end

  it "is the number and title of the note that is opened" do
    with_titled_app do |db, notes, _|
      note = notes.create(nil, "First", "body")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.wt_select!(note.id)
      app.wt_frame!
      app.window_title.should eq("#{note.id} First")
    end
  end

  it "follows a rename of the open note" do
    with_titled_app do |db, notes, _|
      note = notes.create(nil, "Old", "body")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.wt_select!(note.id)
      app.wt_frame!
      # Read before the rename, so a title computed once and kept would
      # still say "Old" below and fail.
      app.window_title.should eq("#{note.id} Old")
      app.wt_step("rename")
      app.wt_step("select-all")
      app.wt_step("type:New")
      app.wt_step("rename-commit")
      app.wt_frame!

      notes.find(note.id).not_nil!.title.should eq("New")
      app.window_title.should eq("#{note.id} New")
    end
  end

  it "follows a switch to another note" do
    with_titled_app do |db, notes, _|
      first = notes.create(nil, "First", "body")
      second = notes.create(nil, "Second", "body")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.wt_select!(first.id)
      app.wt_frame!
      app.window_title.should eq("#{first.id} First")
      app.wt_select!(second.id)
      app.wt_frame!
      app.window_title.should eq("#{second.id} Second")
    end
  end

  # Closing the notebook for a new, empty one leaves no note open and no
  # file, so the title goes back to burl's own.
  it "goes back to burl's own title when the notebook is closed" do
    with_titled_app(closes: true) do |db, notes, _|
      note = notes.create(nil, "First", "body")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.wt_select!(note.id)
      app.wt_frame!
      app.window_title.should eq("#{note.id} First")
      app.wt_step("new-empty-database")
      app.wt_frame!
      app.window_title.should eq(Burl::UI::App::DEFAULT_TITLE)
    end
  end

  it "names the notebook's file when it holds no notes" do
    with_titled_app("empty.burl") do |db, notes, _|
      db.save
      app = Burl::UI::App.new(notes, db)
      app.wt_frame!
      app.window_title.should eq("empty.burl")
    end
  end

  # Paul's real case: an assistant renames the open note through
  # burl-mcp, a second connection, and the window learns of it from the
  # frame's `#detect_external_change!`. Read before the rename too, so a
  # title that never moved would fail on the second read rather than
  # pass on the first.
  it "follows a rename made by another connection" do
    with_titled_app do |db, notes, _|
      note = notes.create(nil, "Old", "body")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.wt_select!(note.id)
      app.wt_frame!
      app.window_title.should eq("#{note.id} Old")

      other = Burl::Database.open(db.path)
      begin
        Burl::Notes.new(other.db).rename(note.id, "Renamed outside")
      ensure
        other.close
      end
      app.wt_detect!
      app.wt_frame!

      app.window_title.should eq("#{note.id} Renamed outside")
    end
  end

  # Deleting the open note must not leave its number and title behind.
  # With another note left, the title moves to the note now selected.
  # A delete moves the note into Deleted (plan 285 D2), so after the last
  # one the Deleted section is the row left, and the title names it.
  it "drops a deleted note's title, to the next note or the Deleted section" do
    with_titled_app("gone.burl") do |db, notes, _|
      first = notes.create(nil, "First", "body")
      second = notes.create(nil, "Second", "body")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.wt_select!(second.id)
      app.wt_frame!
      app.window_title.should eq("#{second.id} Second")

      app.wt_step("delete")
      app.wt_frame!
      app.window_title.should eq("#{first.id} First")

      app.wt_step("delete")
      app.wt_frame!
      section = notes.resolve_stable_id(Burl::Deleted::SECTION_STABLE_ID).not_nil!
      app.window_title.should eq("#{section} Deleted")
    end
  end

  # A title written now is folded at the write (plan 285, BUG NULTITLE),
  # but one stored before the fold keeps its control characters, so the
  # window still guards itself: one line, with no NUL to cut it short at
  # the C boundary, and a bounded length. `odd` and `prefold` are stored
  # past `Notes.fold_title`, as an older build would have stored them.
  it "gives the window one line of bounded length, whatever the title holds" do
    with_titled_app do |db, notes, _|
      odd = notes.create(nil, "Odd", "body")
      db.db.exec("UPDATE notes SET title = ? WHERE id = ?", "a\nb\tc\rd\u0007e", odd.id)
      prefold = notes.create(nil, "Prefold", "body")
      db.db.exec("UPDATE notes SET title = ? WHERE id = ?", "a\nb\u0000c", prefold.id)
      nul = notes.create(nil, "a\nb\u0000c", "body")
      long = notes.create(nil, "x" * 1000, "body")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.wt_select!(odd.id)
      app.wt_frame!
      app.window_title.should eq("#{odd.id} a b c d e")

      # A stored NUL cuts every read of the title: SQLite's `length()`
      # counts 3 of these 5 bytes and `Notes#find` returns "a\nb"
      # (measured 2026-10-17). So the window shows what the tree shows, on
      # one line, and never the NUL.
      app.wt_select!(prefold.id)
      app.wt_frame!
      app.window_title.should eq("#{prefold.id} a b")

      # Written now, the NUL is folded at the write and the window shows
      # the whole title.
      app.wt_select!(nul.id)
      app.wt_frame!
      app.window_title.should eq("#{nul.id} a b c")

      app.wt_select!(long.id)
      app.wt_frame!
      title = app.window_title
      title.size.should eq(Burl::UI::App::TITLE_MAX)
      title.should start_with("#{long.id} xxx")
      title.should end_with("…")
      title.should_not contain('\n')
    end
  end

  # Plan 285, BUG AWAYREADERS: while the file is away from its path the
  # notebook is still the one open, so the title keeps its name. The
  # notebook is empty, so no note is open and the name is all the title
  # has to show.
  it "keeps naming the notebook while its file is away from its path" do
    with_titled_app("project.burl") do |db, notes, dir|
      # Anything the away frame keeps goes to this test's folder, never
      # the person's own recovered folder.
      previous = ENV[Burl::UI::Recovered::DIR_ENV]?
      ENV[Burl::UI::Recovered::DIR_ENV] = File.join(dir, "recovered")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.wt_frame!
      app.window_title.should eq("project.burl")

      File.rename(File.join(dir, "project.burl"), File.join(dir, "project.burl.away"))
      app.wt_poll_away!
      app.wt_frame!
      app.notebook_away?.should be_true
      app.window_title.should eq("project.burl")
    ensure
      previous ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
    end
  end
end
