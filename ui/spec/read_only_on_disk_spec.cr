require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"

# RO-CRASH (plan 2320, measured in WLOG-0, note 2324). A notebook whose
# file cannot be written on disk (`chmod 444`, its folder writable)
# opened as an ordinary window: the editor took typing, nothing could be
# saved, and Ctrl+Q died on SQLite's "attempt to write a readonly
# database", leaving the text only in a crash report. A notebook that is
# locked or newer at open already opens read-only, so this one does too.
# Helpers are prefixed `rod_`, since every UI spec shares one binary.

ROD_RESTING = "read-only: this file's permissions do not allow saving"

# What `ui.cr`'s frame loop rescues around a gesture for a held file,
# which a read-only file's refusal is one of: anything else raised from
# a gesture would end the window, so it still fails the example.
private def rod_frame(&) : Nil
  yield
rescue Burl::HeldElsewhereRefused
end

private def rod_app(db : Burl::Database, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = File.join(dir, "recovered")
    begin
      app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
      app.action_failure_io = IO::Memory.new
      yield app
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      ENV.delete(Burl::UI::Recovered::DIR_ENV)
    end
  end
end

# A notebook with two notes, saved and closed, then opened again with
# its file at `mode`.
private def rod_db(mode : Int32, &)
  with_test_dir do |dir|
    path = File.join(dir, "on-disk.burl")
    seed = Burl::Database.create(path)
    notes = Burl::Notes.new(seed.db)
    notes.create(nil, "Alpha", body: "alpha text")
    notes.create(nil, "Beta", body: "beta text")
    seed.save
    seed.close
    File.chmod(path, mode)
    db = Burl::Database.open(path)
    begin
      yield db, path
    ensure
      db.close rescue nil # the examples that quit have closed it already
      File.chmod(path, 0o644)
    end
  end
end

private def rod_select(app : Burl::UI::App, db : Burl::Database, title : String) : Nil
  app.spec_select!(Burl::Notes.new(db.db).all.find! { |n| n.title == title }.id)
end

private def rod_body(db : Burl::Database, title : String) : String
  Burl::Notes.new(db.db).all.find! { |n| n.title == title }.body
end

describe "a notebook whose file is read-only on disk (RO-CRASH)" do
  it "opens writable when the file is writable, so the fixture is the file's mode alone" do
    rod_db(0o644) do |db, _path|
      rod_app(db) do |app|
        app.read_only?.should be_false
        app.footer_save_state.should_not eq(ROD_RESTING)
      end
    end
  end

  it "opens read-only, and the footer says why" do
    rod_db(0o444) do |db, _path|
      rod_app(db) do |app|
        app.read_only?.should be_true
        app.footer_save_state.should eq(ROD_RESTING)
      end
    end
  end

  it "does not open the editor, so nothing typed is lost" do
    rod_db(0o444) do |db, _path|
      rod_app(db) do |app|
        rod_select(app, db, "Alpha")
        rod_frame { app.spec_step("edit-body,type:typed and never saved") }
        app.mode.should_not eq(Burl::UI::App::Mode::EditBody)
        rod_body(db, "Alpha").should eq("alpha text")
      end
    end
  end

  it "refuses every write as a read-only file does, and quits without a crash or a write" do
    rod_db(0o444) do |db, path|
      before = File.read(path)
      rod_app(db) do |app|
        rod_select(app, db, "Alpha")
        rod_frame { app.spec_step("create-sibling") }
        rod_frame { app.spec_step("rename,type:Renamed,rename-commit") }
        rod_frame { app.spec_step("escape") }
        rod_frame { app.spec_step("delete") }
        rod_frame { app.spec_save_or_compact! }
        Burl::Notes.new(db.db).all.map(&.title).sort.should eq(["Alpha", "Beta"])
        # After the frame loop, where nothing rescues: `ui.cr`'s exit order.
        app.ready_to_quit?.should be_true
        app.shutdown!
        saves, compactions = db.saves_issued, db.compactions_issued
        app.close_database!
        {db.saves_issued, db.compactions_issued}.should eq({saves, compactions})
      end
      File.read(path).should eq(before)
    end
  end
end
