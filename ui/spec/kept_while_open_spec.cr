require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"

# WLOG-8 (plan 2320, ADR-0070 section 6, STALEUI part 2). A newer burl
# upgrades a notebook this window has open, and the file still holds this
# build's write log. The window is not read-only: it keeps taking typing,
# each save goes to the log once, the footer says the changes are kept,
# a new note is kept rather than opened, a change the log cannot keep
# flashes, and the quit keeps no recovered file for text already kept.
# `upgraded_while_open_spec.cr` holds the other branch, a log this build
# cannot use.

class Burl::UI::App
  def kw_after_seconds!(seconds : Float64) : Nil
    @elapsed += seconds
  end

  # The autosave as a frame runs it, `dt` seconds after the last.
  def kw_autosave!(dt : Float64) : Nil
    write_to_database!(dt)
  end
end

# What `ui.cr`'s frame loop rescues around `#update_guarded`, for the two
# arms this is about: a kept change, then the read-only family.
private def kw_frame(app : Burl::UI::App, &) : Nil
  yield
rescue ex : Burl::KeptInLog
  app.note_kept!(ex)
rescue Burl::NewerFileRefused | Burl::UnknownSchemaRefused
  app.note_read_only_refusal!
end

private def kw_app(db : Burl::Database, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = File.join(dir, "recovered")
    begin
      app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
      app.action_failure_io = IO::Memory.new
      yield app, File.join(dir, "recovered")
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      ENV.delete(Burl::UI::Recovered::DIR_ENV)
    end
  end
end

private def kw_db(&)
  with_test_dir do |dir|
    path = File.join(dir, "kept.burl")
    seed = Burl::Database.create(path)
    notes = Burl::Notes.new(seed.db)
    notes.create(nil, "Alpha", body: "alpha text")
    notes.create(nil, "Beta", body: "beta text")
    seed.save
    seed.close
    db = Burl::Database.open(path)
    begin
      yield db, path
    ensure
      db.close rescue nil
    end
  end
end

# A newer burl's migration, from another connection: a format number past
# this build's. The write log is left in its frozen shape.
private def kw_upgrade!(path : String) : Nil
  DB.open("sqlite3://#{URI.encode_path(path)}") do |raw|
    raw.exec "PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION + 2}"
  end
end

private def kw_entries(path : String) : Array({String, String})
  DB.open("sqlite3://#{URI.encode_path(path)}?mode=ro") do |raw|
    raw.query_all("SELECT kind, change FROM write_log ORDER BY seq", as: {String, String})
  end
end

private def kw_select(app : Burl::UI::App, db : Burl::Database, title : String) : Nil
  app.spec_select!(Burl::Notes.new(db.db).all.find! { |n| n.title == title }.id)
end

private def kw_recovered(recovered : String) : Array(String)
  Dir.exists?(recovered) ? Dir.children(recovered) : [] of String
end

describe "a notebook upgraded by a newer burl while open, with this build's write log in it (WLOG-8)" do
  it "keeps taking typing: one entry per save, the buffer clean, the footer saying it is kept" do
    kw_db do |db, path|
      kw_app(db) do |app, _recovered|
        kw_select(app, db, "Alpha")
        app.spec_step("edit-body,type: and more")
        kw_upgrade!(path)
        kw_frame(app) { app.spec_step("escape") } # leaving the editor flushes the body
        app.read_only?.should be_false
        app.kept_mode?.should be_true
        app.dirty_needs_save?.should be_false
        entries = kw_entries(path)
        entries.map(&.[0]).should eq(["save"])
        entries[0][1].should contain("and more")
        app.footer_save_state.should eq(Burl::UI::Footer::KEPT)
        # The autosave does not append it again, and asks no save the file
        # would refuse.
        saves = db.saves_issued
        3.times { kw_frame(app) { app.kw_autosave!(60.0) } }
        kw_entries(path).size.should eq(1)
        db.saves_issued.should eq(saves)
        app.footer_save_state.should eq(Burl::UI::Footer::KEPT)
        # And the editor opens again, as a read-only file's would not.
        kw_frame(app) { app.spec_step("edit-body") }
        app.mode.should eq(Burl::UI::App::Mode::EditBody)
      end
    end
  end

  it "keeps a new note rather than opening it, and the tree is unchanged" do
    kw_db do |db, path|
      kw_app(db) do |app, _recovered|
        kw_select(app, db, "Alpha")
        kw_upgrade!(path)
        kw_frame(app) { app.spec_step("create-sibling") }
        Burl::Notes.new(db.db).all.map(&.title).sort.should eq(["Alpha", "Beta"])
        kw_entries(path).map(&.[0]).should eq(["create"])
        app.mode.should_not eq(Burl::UI::App::Mode::Rename)
        app.footer_save_state.should eq(Burl::UI::Footer::KEPT)
      end
    end
  end

  it "flashes the not-kept sentence for a change the log cannot keep, then says kept again" do
    kw_db do |db, path|
      kw_app(db) do |app, _recovered|
        kw_select(app, db, "Alpha")
        app.spec_step("edit-body,type:x")
        kw_upgrade!(path)
        kw_frame(app) { app.spec_step("escape") }
        kw_frame(app) { app.spec_step("reorder-down") }
        app.read_only?.should be_false
        app.footer_save_state.should eq(Burl::UI::Footer::NOT_KEPT)
        app.kw_after_seconds!(Burl::UI::App::READ_ONLY_FLASH_SECONDS)
        app.footer_save_state.should eq(Burl::UI::Footer::KEPT)
        kw_entries(path).map(&.[0]).should eq(["save"])
      end
    end
  end

  it "quits keeping no recovered file for text already kept" do
    kw_db do |db, path|
      kw_app(db) do |app, recovered|
        kw_select(app, db, "Alpha")
        app.spec_step("edit-body,type: typed and never flushed")
        kw_upgrade!(path)
        app.ready_to_quit?.should be_true
        app.shutdown!
        app.close_database!
        kw_entries(path).map(&.[0]).should eq(["save"])
        kw_entries(path)[0][1].should contain("typed and never flushed")
        kw_recovered(recovered).should be_empty
      end
    end
  end

  it "keeps a rename being typed at quit, and keeps no recovered file for it" do
    kw_db do |db, path|
      kw_app(db) do |app, recovered|
        kw_select(app, db, "Alpha")
        app.spec_step("rename,type:Renamed at quit")
        app.mode.should eq(Burl::UI::App::Mode::Rename)
        kw_upgrade!(path)
        app.ready_to_quit?.should be_true
        app.shutdown!
        app.close_database!
        kw_entries(path).map(&.[0]).should eq(["rename"])
        kw_recovered(recovered).should be_empty
      end
    end
  end

  it "still keeps guidance being typed in a recovered file, since the log does not keep guidance" do
    kw_db do |db, path|
      kw_app(db) do |app, recovered|
        kw_select(app, db, "Alpha")
        app.spec_step("edit-guidance,type:guidance typed and never written")
        app.mode.should eq(Burl::UI::App::Mode::EditGuidance)
        kw_upgrade!(path)
        app.ready_to_quit?.should be_true
        app.shutdown!
        app.close_database!
        kw_recovered(recovered).join("\n") { |name| File.read(File.join(recovered, name)) }
          .should contain("guidance typed and never written")
      end
    end
  end
end
