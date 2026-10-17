require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 285, A4: a session launched with no path, from a directory that
# already holds an `untitled.burl`.
#
# That session is `Database.in_memory(App.untitled_path)`, and its path
# names the file sitting there, which is not this session's. `#db_on_disk?`
# is the guard that keeps every save path from asking `Database#save` for
# a database with no file, and the footer reads the same value. So it has
# to say "not on disk" whatever is at the path. Otherwise the autosave
# and the close reach `#save`, which on v1.65.2 dies with SIGSEGV in
# `MainFile#size` and since plan 285's A2 raises `NoFileHeldError`.
class Burl::UI::App
  def us_refresh! : Nil
    refresh_db_file_size
  end

  def us_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def us_step(step : String) : Nil
    run_script(step)
  end

  def us_type!(text : String) : Nil
    @body_editor.insert_text(text)
    @body_autosaver.edited
  end

  # One frame's write, with the frame counter moved on as `#update` would.
  def us_frame!(dt : Float64) : Nil
    @frame += 1
    write_to_database!(dt)
  end

  def us_saving? : Bool
    saving?
  end

  def us_refusals : Int32
    @write_refusals
  end
end

private STRANGER = "a file this session did not write\n"

# `closes: true` for an example that ends in `#close_database!`, which
# closes the handle itself; a second close here would be its own failure.
private def with_untitled_stranger(closes = false, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    stranger = File.join(dir, Burl::UI::App::UNTITLED_NAME)
    File.write(stranger, STRANGER)
    db = Burl::Database.in_memory(stranger)
    begin
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Typed", "first line", format: "markdown")
      app = Burl::UI::App.new(notes, db)
      app.us_refresh!
      yield app, stranger, note
    ensure
      db.close unless closes
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "an in-memory session with an untitled.burl already at its path (plan 285, A4)" do
  it "is not on disk" do
    with_untitled_stranger do |app, _, _|
      app.db_on_disk?.should be_false
      app.db_file_size.should be_nil
    end
  end

  # The control for the one above: the same file, opened, is on disk.
  # Without it a `db_on_disk?` that was false for everything would pass.
  it "is on disk when the file is the session's own" do
    with_test_dir do |dir|
      path = File.join(dir, Burl::UI::App::UNTITLED_NAME)
      db = Burl::Database.create(path)
      begin
        app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
        app.us_refresh!
        app.db_on_disk?.should be_true
      ensure
        db.close
      end
    end
  end

  it "never announces or writes an autosave, and leaves the file alone" do
    with_untitled_stranger do |app, stranger, note|
      app.us_select!(note.id)
      app.us_step("edit-body")
      app.us_type!("typed ")
      # Long enough for both autosavers to come due, over enough frames
      # for an announced save to be written.
      6.times { app.us_frame!(10.0) }

      app.us_saving?.should be_false
      File.read(stranger).should eq(STRANGER)
    end
  end

  it "writes nothing on close, and leaves the file alone" do
    with_untitled_stranger(closes: true) do |app, stranger, note|
      app.us_select!(note.id)
      app.us_step("edit-body")
      app.us_type!("typed ")
      app.us_frame!(10.0)
      app.close_database!

      File.read(stranger).should eq(STRANGER)
    end
  end
end

# The other way a database comes to hold no file of its own: its notebook
# was replaced on disk, and the pool reconnected onto the replacement
# (crystal-db opens by path), so the "held-key" step let the key go. A
# file is still at the path, so `#db_on_disk?` says yes and the autosave
# asks `Database#save`, which refuses with `NoFileHeldError`. That refusal
# has to land as a refused write, as a held lock's does, and not take
# the window. Plan 285's A1 adds the refusal that says why; this is the
# backstop under it.
describe "a session whose notebook was replaced on disk (plan 285, A2)" do
  it "refuses the autosave as a refused write, and does not raise" do
    previous = ENV["BURL_UI_SETTINGS"]?
    with_test_dir do |dir|
      ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
      path = File.join(dir, "replaced.burl")
      db = Burl::Database.create(path)
      begin
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Typed", "first line", format: "markdown")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.us_refresh!
        app.us_select!(note.id)
        app.us_step("edit-body")

        replacement = File.join(dir, "replacement.burl")
        # A copy, so the note being edited exists in the file the pool
        # moves to: what is refused is the save, not a missing row.
        File.copy(path, replacement)
        File.rename(replacement, path)
        db.db.close
        # The setup, controlled: the reconnect is refused, so the save
        # below cannot simply succeed and make this about nothing.
        expect_raises(Burl::ReplacedRefused) { db.db.scalar("SELECT 1") }

        app.us_type!("typed ")
        6.times { app.us_frame!(10.0) }

        app.us_refusals.should be > 0
      ensure
        db.close
        previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      end
    end
  end
end
