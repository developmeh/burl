require "./spec_helper"
require "../src/burl_ui/*"
require "./support/draw_stub"

# REVIEW 2026 item 2 (L2), Paul's answer B: a SQLite error raised by a
# read mid-frame -- a damaged page, or a crafted file -- keeps the notebook
# open read only, with `damaged - read only: <message>` in the save zone,
# and the crash report still written. The frame is l2-b-read-only.svg;
# its caption adds that the notebook stays "read only, as a held file
# is", that each further read that fails says the same in the save zone,
# and that a note that cannot be read shows an empty body.
#
# The fixture is a real damaged file, not a stub: `blocks` is pointed at
# an index's root page, through a second connection, as a damaged page
# would leave it. Every read of a note's text then raises SQLite's own
# `database disk image is malformed` (code 11), on every frame. Pointing
# it back is a torn read's shape: the same read, reading again.
#
# A read must go on failing for two seconds of `#elapsed`, with no clean
# frame between, before the notebook is latched (`app_damaged.cr`), so
# each example drives frames at the render harness's 1/60 s.

class Burl::UI::App
  def dn_advance!(seconds : Float64) : Nil
    @elapsed += seconds
  end

  # The damage half of `#repaint_hint?` alone: the whole hint is also lit
  # by the external change the fixture makes, for longer than a run lasts.
  def dn_damage_repaint? : Bool
    damaged_repaint_hint?
  end

  def dn_body_text : String
    @body_editor.text
  end

  def dn_mode : Mode
    @mode
  end

  def dn_selected_title : String?
    @tree.selected_row.try(&.item.title)
  end

  def dn_draw_surface(surface : RaylibCompose::Surface) : Nil
    draw_kit_surface(surface, RaylibCompose::Rect.new(0, 0, 100, 20))
  end
end

# A pane whose draw reads the note's text, so it raises on every frame.
private class DnReadingSurface
  include RaylibCompose::Surface
  getter tries = 0

  def initialize(@notes : Burl::Notes, @note_id : Int64)
  end

  def name : String
    "body"
  end

  def draw(canvas : RaylibCompose::Canvas, rect : RaylibCompose::Rect) : Nil
    @tries += 1
    @notes.blocks.of(@note_id)
  end
end

# A pane that reads nothing, standing for the context pane and the footer.
private class DnCountingSurface
  include RaylibCompose::Surface
  getter draws = 0

  def initialize(@name : String)
  end

  def name : String
    @name
  end

  def draw(canvas : RaylibCompose::Canvas, rect : RaylibCompose::Rect) : Nil
    @draws += 1
  end
end

# What another process's lock raises: SQLite's BUSY, not damage.
private class DnBusy < SQLite3::Exception
  def initialize
    @message = "database is locked"
    @code = 5
  end
end

# What a damaged `notes` table raises from the tree's reload, and only
# there: `#all` is the external-change reload's one read of every frame
# (`App#adopt_database_rows!`), so arming it fails that reload alone.
private class DnReadError < SQLite3::Exception
  def initialize(@message : String, @code : Int32)
  end
end

private class DnTornNotes < Burl::Notes
  property? torn = false
  # SQLite's CORRUPT, as a damaged `notes` table gives; or another code.
  property error : {String, Int32} = {"database disk image is malformed", 11}

  def all(including_views : Bool = false) : Array(Burl::Note)
    raise DnReadError.new(*error) if torn?
    super
  end
end

private class DnBusySurface
  include RaylibCompose::Surface

  def name : String
    "body"
  end

  def draw(canvas : RaylibCompose::Canvas, rect : RaylibCompose::Rect) : Nil
    raise DnBusy.new
  end
end

private MALFORMED = "database disk image is malformed"

# The render harness's frame (`BURL_UI_FRAME_TIME`), and the run a read
# has to go on failing for before the notebook is latched.
private FRAME = 1.0 / 60

# Points `blocks` at an index's root page and returns the page it had, for
# `dn_repair_blocks!`.
private def dn_point_blocks!(path : String, root : Int64? = nil) : Int64
  DB.open("sqlite3://#{path}") do |raw|
    raw.using_connection do |c|
      had = c.scalar("SELECT rootpage FROM sqlite_master WHERE name = 'blocks'").as(Int64)
      index = c.scalar("SELECT rootpage FROM sqlite_master WHERE type = 'index' AND tbl_name = 'blocks' LIMIT 1").as(Int64)
      version = c.scalar("PRAGMA schema_version").as(Int64)
      c.exec("PRAGMA writable_schema = ON")
      c.exec("UPDATE sqlite_master SET rootpage = ? WHERE name = 'blocks'", root || index)
      c.exec("PRAGMA schema_version = #{version + 1}")
      c.exec("PRAGMA writable_schema = OFF")
      had
    end
  end
end

private def dn_damage_blocks!(path : String) : Int64
  dn_point_blocks!(path)
end

# What a torn read looks like from here: the same read reads again.
private def dn_repair_blocks!(path : String, root : Int64) : Nil
  dn_point_blocks!(path, root)
end

private def dn_reports(dir : String) : Array(String)
  Dir.exists?(dir) ? Dir.children(dir) : [] of String
end

# One frame of the frame loop: the clock, the update, and the draw.
private def dn_frame!(app : Burl::UI::App) : Nil
  app.dn_advance!(FRAME)
  app.update_guarded
  app.draw_guarded
end

private def dn_frames!(app : Burl::UI::App, seconds : Float64) : Nil
  (seconds / FRAME).round.to_i.times { dn_frame!(app) }
end

private def with_damaged_app(torn : Bool = false, &)
  keys = {"BURL_UI_SETTINGS", Burl::UI::CrashReport::DIR_ENV}
  previous = keys.map { |key| ENV[key]? }
  with_test_dir do |dir|
    crashes = File.join(dir, "crashes")
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::CrashReport::DIR_ENV] = crashes
    path = nil
    begin
      with_test_db do |db|
        path = db.path
        notes = torn ? DnTornNotes.new(db.db) : Burl::Notes.new(db.db)
        notes.create(nil, "Read first", "first text", format: "markdown")
        note = notes.create(nil, "Unreadable", "a line", format: "markdown")
        db.save
        app = Burl::UI::App.new(notes, db)
        # The frames below are the only clock: `#update` adds its own frame
        # step, and left on the real clock it adds the frames' wall time,
        # which latched a run early on a loaded machine (DAMAGEDREPAINTLOAD).
        still = Time.instant
        app.frame_clock = Burl::UI::FrameClock.new(-> { still })
        # The first note is shown before the damage, so a body left over
        # from it cannot pass for the empty one.
        app.run_script("down")
        app.dn_body_text.should eq("first text")
        root = dn_damage_blocks!(db.path)
        yield app, db, notes, note, crashes, root
      end
    ensure
      Burl::UI::App.draw_for_spec = nil
      path.try { |p| {"#{p}-wal", "#{p}-shm"}.each { |f| File.delete(f) if File.exists?(f) } }
      keys.zip(previous) { |key, value| value ? (ENV[key] = value) : ENV.delete(key) }
    end
  end
end

describe "a notebook whose reads raise a SQLite error, in the window" do
  # DAMAGEDREPAINTLOAD (plan 281): the two seconds a run lasts are
  # counted on `#elapsed`, and these examples drive it a frame at a time.
  # `#update` adds its own frame step too, read off the real clock, so
  # before the clock was pinned a loaded machine latched the run before
  # the 1.9 s an example waits, and the repaint it asserts had stopped.
  it "counts only the frames it drives on the clock a run is timed by" do
    with_damaged_app do |app, _db, _notes, _note, _crashes, _root|
      start = app.elapsed
      dn_frames!(app, 1.0)
      (app.elapsed - start).should be_close(60 * FRAME, 1e-9)
    end
  end

  it "shows a note that cannot be read with an empty body, and says damaged - read only once it has gone on failing" do
    with_damaged_app do |app, db, _notes, _note, crashes, _root|
      app.run_script_guarded("down")

      app.dn_selected_title.should eq("Unreadable")
      app.dn_body_text.should eq("")
      # A suspect, not yet damaged: a save by another writer fails a read
      # for a frame or two.
      app.damage_suspect?.should be_true
      dn_frames!(app, 1.9)
      app.dn_damage_repaint?.should be_true # an idle window reads again too
      app.damaged?.should be_false
      app.footer_save_state.should_not contain("damaged")
      dn_reports(crashes).should be_empty

      dn_frames!(app, 0.2)

      app.damaged?.should be_true
      app.dn_body_text.should eq("")
      app.footer_save_state.should eq("damaged - read only: #{MALFORMED}")
      app.footer_save_error?.should be_true # drawn in the error ink, red in the frame
      db.damaged.should eq(MALFORMED)
      dn_reports(crashes).size.should eq(1) # the crash report, as the record
      app.damage_reports.should eq(1)
    end
  end

  # Another writer's save (ADR-0011) fails a read on a healthy file for a
  # frame or two. That must never make the window read only: Paul's
  # notebook has MCP writers on it all day (burl-coordinator, 2026-12-01).
  it "does not latch a read that fails once and then reads, and shows the note again" do
    with_damaged_app do |app, db, _notes, _note, crashes, root|
      app.run_script_guarded("down")
      app.dn_body_text.should eq("") # the fixture fired: the read failed
      app.damage_suspect?.should be_true

      dn_repair_blocks!(db.path, root)
      dn_frame!(app)

      app.dn_body_text.should eq("a line")
      # A run is alive until a whole frame has passed without a failure:
      # a pane's failure lands after its frame's repaint was decided.
      dn_frame!(app)
      app.damage_suspect?.should be_false
      dn_frames!(app, 3.0)
      app.damaged?.should be_false
      app.dn_damage_repaint?.should be_false # and stops repainting for it
      db.damaged.should be_nil
      app.footer_save_state.should_not contain("damaged")
      dn_reports(crashes).should be_empty
    end
  end

  # Two seconds of failure with no clean frame between, as the torn-read
  # notice counts them (#311): a clean frame starts the count again.
  it "starts the count again after a clean frame" do
    with_damaged_app do |app, db, notes, note, _crashes, root|
      body = DnReadingSurface.new(notes, note.id)
      Burl::UI::App.draw_for_spec = -> { app.dn_draw_surface(body); nil }
      dn_frames!(app, 1.5)
      dn_repair_blocks!(db.path, root)
      dn_frame!(app)
      dn_damage_blocks!(db.path)
      dn_frames!(app, 1.5)
      app.damaged?.should be_false # 3 s of failure, but never 2 in a row
      dn_frames!(app, 0.6)
      app.damaged?.should be_true
    end
  end

  it "keeps the window through frames that read the file again, and writes nothing to it" do
    with_damaged_app do |app, db, notes, note, crashes, _root|
      app.run_script_guarded("down")
      dn_frames!(app, 2.1)
      app.damaged?.should be_true # the fixture fired
      before = File.read(db.path).to_slice.dup
      dn_frames!(app, 0.2)
      # An edit is ignored as a held file's is: the editor does not open,
      # and the save zone keeps its line rather than flashing. Refused
      # where a held file's is, by the end of the frame's update.
      app.run_script_guarded("edit-body")
      dn_frame!(app)
      app.dn_mode.should eq(Burl::UI::App::Mode::Tree)
      expect_raises(Burl::DamagedRefused) { notes.rename(note.id, "Renamed") }
      dn_frames!(app, 0.2)
      app.footer_save_state.should eq("damaged - read only: #{MALFORMED}")
      File.read(db.path).to_slice.should eq(before)
      dn_reports(crashes).size.should eq(1) # once, not once a frame
      app.damage_reports.should eq(1)       # the folder alone is named to the second
    end
  end

  # Found by the render scenario: the window closed and the process then
  # died at `close_database!`, whose save-on-close asks whether the file
  # can be written rather than rescuing. A damaged file is skipped there
  # as a held one is. The file's bytes are not compared: SQLite itself
  # checkpoints the WAL into the file when the last connection closes,
  # saved or not (measured: they differ either way). The refused save is
  # what raised, so the close finishing is the assertion.
  it "closes without saving, as a held file does" do
    with_damaged_app do |app, _db, _notes, _note, _crashes, _root|
      app.run_script_guarded("down")
      dn_frames!(app, 2.1)
      app.damaged?.should be_true
      app.close_database!
    end
  end

  # The review's own caveat: the error came from reading, so later frames
  # can raise again. A pane whose read raises on every frame is skipped,
  # every frame, and the panes after it -- the footer among them -- still
  # draw, so the window neither ends nor shows a frame cut short.
  it "skips a pane whose read raises on every frame and draws the rest, every frame" do
    with_damaged_app do |app, _db, notes, note, crashes, _root|
      body = DnReadingSurface.new(notes, note.id)
      context = DnCountingSurface.new("context")
      footer = DnCountingSurface.new("footer")
      resets = Burl::UI::App.draw_mode_resets
      Burl::UI::App.draw_for_spec = -> do
        app.dn_draw_surface(body)
        app.dn_draw_surface(context)
        app.dn_draw_surface(footer)
        nil
      end
      dn_frames!(app, 3.0)
      body.tries.should eq(180)
      context.draws.should eq(180)
      footer.draws.should eq(180)
      # The pane's scissor and shader modes are ended each time it stops.
      Burl::UI::App.draw_mode_resets.should eq(resets + 180)
      app.footer_save_state.should eq("damaged - read only: #{MALFORMED}")
      dn_reports(crashes).size.should eq(1)
      app.damage_reports.should eq(1)
    end
  end

  # A lock held by another process is not damage, and "damaged" would be
  # untrue: BUSY, LOCKED and INTERRUPT keep today's behavior and reach
  # the crash report (burl-coordinator, 2026-12-01).
  it "does not call a lock damage" do
    with_damaged_app do |app, db, _notes, _note, _crashes, _root|
      Burl::UI::App.draw_for_spec = -> do
        app.dn_draw_surface(DnBusySurface.new)
        nil
      end
      expect_raises(DnBusy) { app.draw_guarded }
      db.damaged.should be_nil
      app.damage_suspect?.should be_false
      app.footer_save_state.should_not contain("damaged")
    end
  end

  # DAMAGEDREPAINTLOAD (b), Paul's REVIEW 2791 item 1, "Yes: it counts like
  # any other failed read": a read that fails in the external-change reload
  # (`#detect_external_change!`) still retries every frame, and a run of
  # them two seconds long latches the notebook damaged.
  it "latches a reload of another writer's change that goes on failing for two seconds" do
    with_damaged_app(torn: true) do |app, db, notes, _note, crashes, root|
      # The body reads again; only the tree's reload fails from here.
      dn_repair_blocks!(db.path, root)
      notes.as(DnTornNotes).torn = true
      dn_frames!(app, 1.9)
      app.damage_suspect?.should be_true
      app.damaged?.should be_false
      dn_frames!(app, 0.2)
      app.damaged?.should be_true
      app.footer_save_state.should eq("damaged - read only: #{MALFORMED}")
      dn_reports(crashes).size.should eq(1)
    end
  end

  # security-coordinator's review of REVIEW 2791 item 1: that rescue covers
  # the write log's replay and the flush too, so only a read that found the
  # file damaged counts. A full disk for two seconds is no damaged file.
  it "does not latch a reload that goes on failing because the disk is full" do
    with_damaged_app(torn: true) do |app, db, notes, _note, crashes, root|
      dn_repair_blocks!(db.path, root)
      torn = notes.as(DnTornNotes)
      torn.error = {"database or disk is full", 13}
      torn.torn = true
      dn_frames!(app, 2.1)
      app.damage_suspect?.should be_false
      app.damaged?.should be_false
      app.footer_save_state.should_not contain("damaged")
      dn_reports(crashes).should be_empty
    end
  end

  # DAMAGEDREPAINTLOAD (c), security-coordinator's, ruled by Paul in REVIEW
  # 2791 item 2, "A: Any clean frame, as today": a file that fails a read on
  # every other frame never latches. Each failure finds the last one two
  # frames back and starts the two seconds again, so the window stays
  # writable. It stays suspect on every frame -- a clean frame right after a
  # failed one is still part of the run -- so it repaints and reads again the
  # whole time, as the review said A would: "redraws every frame while it is
  # unsure, which costs CPU".
  it "never latches a read that fails on every other frame" do
    with_damaged_app do |app, db, _notes, _note, crashes, root|
      app.run_script_guarded("down")
      suspect = [] of Bool
      180.times do |frame|
        frame.even? ? dn_repair_blocks!(db.path, root) : dn_damage_blocks!(db.path)
        dn_frame!(app)
        suspect << app.damage_suspect?
      end
      suspect.all?.should be_true
      app.damaged?.should be_false
      app.footer_save_state.should_not contain("damaged")
      dn_reports(crashes).should be_empty
    end
  end
end
