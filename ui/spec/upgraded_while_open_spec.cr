require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"

# BUG STALEUI, AC 1 (plan 284). Paul's laptop, 2026-12-04: burl 1.77.1
# had a notebook open when a 1.80.2 burl-mcp migrated it past this
# build. For about 1.5 h every write was refused with nothing on screen,
# and then the window died on an unhandled `Burl::NewerFormatRefused`.
#
# The read-only state (`app_read_only.cr`) was computed once, at open, so
# it never covered a file another process upgrades while it is open. Here
# the file is upgraded by a second connection mid-session, the way the
# newer burl-mcp did, and every way a write is reached is driven: the
# first refused write turns the window read-only and says so, and no
# refusal leaves the frame loop or the quit.

# Past the read-only flash, on `#elapsed`'s clock, which a spec does not
# advance by itself.
class Burl::UI::App
  def su_after_seconds!(seconds : Float64) : Nil
    @elapsed += seconds
  end

  # The autosave as a frame runs it, `dt` seconds after the last.
  def su_autosave!(dt : Float64) : Nil
    write_to_database!(dt)
  end
end

# What `ui.cr`'s frame loop rescues around `#update_guarded`, for the
# read-only family: anything else raised from a gesture would end the
# window. Kept to the one arm this bug is about, so a gesture that raises
# some other class still fails the example.
private def su_frame(app : Burl::UI::App, &) : Nil
  yield
rescue Burl::NewerFileRefused | Burl::UnknownSchemaRefused
  app.note_read_only_refusal!
end

private def su_app_window(db : Burl::Database, &)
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

# Every example here is a refusal and no failed save, so none leaves a crash
# report or says it could not save.
private def su_app(db : Burl::Database, &)
  previous = ENV["BURL_UI_CRASH_DIR"]?
  with_test_dir do |dir|
    ENV["BURL_UI_CRASH_DIR"] = crashes = File.join(dir, "crashes")
    begin
      su_app_window(db) { |app, recovered| yield app, recovered }
      Dir.glob(File.join(crashes, "*")).should be_empty
    ensure
      previous ? (ENV["BURL_UI_CRASH_DIR"] = previous) : ENV.delete("BURL_UI_CRASH_DIR")
    end
  end
end

# A notebook with two notes, saved, and open in this process.
private def su_db(&)
  with_test_dir do |dir|
    path = File.join(dir, "upgraded.burl")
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
      db.close rescue nil # the examples that quit have closed it already
    end
  end
end

# What a newer burl's migration leaves in the header: a format number
# past this build's, from another connection, while this one is open.
#
# **And a write log this build cannot use** (WLOG-8). With this build's
# log in the file, the window keeps taking typing and keeps its saves
# there instead (`kept_while_open_spec.cr`). This spec holds the other
# branch: the log append is refused too, so the window turns read-only
# and keeps its text at quit, as it did before the log existed.
private def su_upgrade!(path : String, by : Int32 = 2) : Int64
  version = (Burl::Migrate::CURRENT_VERSION + by).to_i64
  DB.open("sqlite3://#{URI.encode_path(path)}") do |raw|
    raw.exec "ALTER TABLE write_log ADD COLUMN from_a_newer_burl TEXT"
    raw.exec "PRAGMA user_version = #{version}"
  end
  version
end

private def su_user_version(path : String) : Int64
  DB.open("sqlite3://#{URI.encode_path(path)}?mode=ro") do |raw|
    raw.scalar("PRAGMA user_version").as(Int64)
  end
end

private def su_titles(db : Burl::Database) : Array(String)
  Burl::Notes.new(db.db).all.map(&.title).sort
end

private def su_select(app : Burl::UI::App, db : Burl::Database, title : String) : Nil
  app.spec_select!(Burl::Notes.new(db.db).all.find! { |n| n.title == title }.id)
end

# Everything the quit kept in the recovered folder, as one text.
private def su_kept(recovered : String) : String
  return "" unless Dir.exists?(recovered)
  Dir.children(recovered).sort.join("\n") { |name| File.read(File.join(recovered, name)) }
end

READ_ONLY_RESTING = "read-only: written by a newer burl, upgrade to edit"
READ_ONLY_FLASH   = "! older burl -- nothing was changed"

describe "a notebook upgraded by a newer burl while it is open (BUG STALEUI, AC 1)" do
  it "is writable until the upgrade, so the fixture starts where Paul's session did" do
    su_db do |db, _path|
      su_app(db) do |app, _recovered|
        app.read_only?.should be_false
        app.footer_save_state.should_not eq(READ_ONLY_RESTING)
      end
    end
  end

  it "turns read-only on the first refused write, and the footer says so" do
    su_db do |db, path|
      su_app(db) do |app, _recovered|
        su_select(app, db, "Alpha")
        version = su_upgrade!(path)
        su_frame(app) { app.spec_step("create-sibling") }
        app.read_only?.should be_true
        app.footer_save_state.should eq(READ_ONLY_FLASH) # the refused gesture is answered
        app.su_after_seconds!(Burl::UI::App::READ_ONLY_FLASH_SECONDS)
        app.footer_save_state.should eq(READ_ONLY_RESTING) # and the banner stays
        su_titles(db).should eq(["Alpha", "Beta"])         # nothing was written
        su_user_version(path).should eq(version)
      end
    end
  end

  it "survives every write path after the upgrade, and the quit, and writes nothing" do
    su_db do |db, path|
      su_app(db) do |app, recovered|
        su_select(app, db, "Alpha")
        # Committed before the upgrade, so the close has a save owed: the
        # guard below is what stops it, not an empty WAL.
        Burl::Notes.new(db.db).create(nil, "Gamma", body: "written before the upgrade")
        app.dirty_needs_save?.should be_true
        app.spec_step("edit-body,type:typed before the upgrade")
        version = su_upgrade!(path)
        # Each gesture as a frame runs it. Anything that is not the
        # read-only family raises out of `su_frame` and fails here.
        su_frame(app) { app.spec_step("escape") } # leaving the editor flushes the body
        su_frame(app) { app.spec_save_or_compact! }
        su_frame(app) { app.spec_detect_external_change! }
        su_frame(app) { app.spec_step("create-sibling") }
        su_frame(app) { app.spec_step("create-child") }
        su_frame(app) { app.spec_step("rename,type:Renamed after the upgrade,rename-commit") }
        su_frame(app) { app.spec_step("escape") }
        su_frame(app) { app.spec_step("delete") }
        su_frame(app) { app.spec_step("edit-body,type:typed after the upgrade") }
        app.read_only?.should be_true
        # The autosave does not retry what can never land: no write, and no
        # flash with nobody having made a gesture.
        app.su_after_seconds!(Burl::UI::App::READ_ONLY_FLASH_SECONDS)
        saves = db.saves_issued
        3.times { su_frame(app) { app.su_autosave!(60.0) } }
        app.read_only_flashing?.should be_false
        db.saves_issued.should eq(saves)

        # After the frame loop, where nothing rescues: `ui.cr`'s exit
        # order, every step of it.
        app.ready_to_quit?.should be_true
        app.shutdown!
        saves, compactions = db.saves_issued, db.compactions_issued
        app.close_database!
        # The newer build owns the file now: no save or compaction from
        # this one on the way out.
        {db.saves_issued, db.compactions_issued}.should eq({saves, compactions})

        su_user_version(path).should eq(version)
        su_kept(recovered).should contain("typed after the upgrade")
        su_kept(recovered).should contain("was upgraded by a newer burl while it was open")
        Dir.children(recovered).should eq(Dir.children(recovered).select(&.ends_with?("-upgraded.md")))
      end
    end
  end

  # `#write_guidance!` swallows its refusal rather than raising it, so the
  # quit has to ask again after it, or the guidance being typed is dropped.
  it "keeps guidance being typed when the quit is the first write to learn of the upgrade" do
    su_db do |db, path|
      su_app(db) do |app, recovered|
        su_select(app, db, "Alpha")
        app.spec_step("edit-guidance,type:guidance typed and never written")
        app.mode.should eq(Burl::UI::App::Mode::EditGuidance) # the fixture fired
        su_upgrade!(path)
        app.ready_to_quit?.should be_true
        app.shutdown!
        app.close_database!
        su_kept(recovered).should contain("guidance typed and never written")
      end
    end
  end

  it "quits cleanly when the upgrade lands after the last frame, with an edit still owed" do
    su_db do |db, path|
      su_app(db) do |app, recovered|
        su_select(app, db, "Alpha")
        app.spec_step("edit-body,type:typed and never flushed")
        su_upgrade!(path)
        # No frame ran between the upgrade and the quit, so the window
        # learns of it from the quit's own writes.
        app.ready_to_quit?.should be_true
        app.shutdown!
        app.close_database!
        su_kept(recovered).should contain("typed and never flushed")
      end
    end
  end

  # The likeliest shape of Paul's crash, read off source (the backtrace has
  # no symbols): nothing typed, and the quit's own save is the first write
  # to meet the upgrade. After 1.5 h and 57 saves a checkpoint prune is
  # due, and the prune is a write, so `Database#save` raised
  # `NewerFormatRefused` past the frame loop. Old checkpoints make one due
  # here, as `database_spec`'s cascade example does.
  it "quits cleanly when the close's own save is the first write to meet the upgrade" do
    su_db do |db, path|
      su_app(db) do |app, _recovered|
        hash = db.merkle.root_hash
        ancient = (Time.utc - 4000.days).at_beginning_of_month
        3.times do |i|
          db.db.exec("INSERT INTO merkle_roots (name, hash, kind, created_at) VALUES (?, ?, 'checkpoint', ?)",
            "checkpoint:su#{i}", Burl::Merkle.bin(hash), (ancient + i.minutes).to_s("%Y-%m-%dT%H:%M:%S.000Z"))
        end
        db.retirable_checkpoints.should be > 0 # the fixture fired: the close's save will prune
        su_upgrade!(path)
        app.ready_to_quit?.should be_true # nothing typed, so nothing written yet
        app.shutdown!
        app.close_database!
      end
    end
  end

  # Paul's sentence (REVIEW 2154, Q2), pinned literally: the file was
  # opened for writing, so "opened it read-only" would be untrue here.
  it "heads the kept text with the sentence for a file upgraded while open" do
    Burl::UI::Recovered.render("/n/notes.burl", [] of Burl::UI::Recovered::Entry,
      Time.local(2026, 11, 1, 9, 30, 0), Burl::UI::Recovered::Why::Upgraded, archived_title: "T")
      .should eq("# Unsaved text from notes.burl\n\n/n/notes.burl was upgraded by a newer burl while it " \
                 "was open, so burl could not write this text to it. burl kept it here, and wrote it to no note.\n")
  end
end
