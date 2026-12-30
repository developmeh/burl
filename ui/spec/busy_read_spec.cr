require "./spec_helper"
require "../src/burl_ui/*"
require "./support/draw_stub"

# A read refused because another program holds the notebook (SQLite's
# BUSY and LOCKED) used to end the window through the crash report (plan
# 1967, L2 residual (a): "the window survives them, with a drawn state").
# The pane that could not read is cut short and reads again next frame, the
# save zone counts `waiting N s` as it does for a held lock, and nothing is
# marked damaged.

class Burl::UI::App
  # Waits for the reads a drawn frame starts off the frame.
  def br_settle! : Nil
    @jobs.drain
  end

  def br_advance!(seconds : Float64) : Nil
    @elapsed += seconds
  end

  def br_repaint? : Bool
    damaged_repaint_hint?
  end

  def br_draw_surface(surface : RaylibCompose::Surface) : Nil
    draw_kit_surface(surface, RaylibCompose::Rect.new(0, 0, 100, 20))
  end

  def br_body_text : String
    @body_editor.text
  end

  def br_type!(text : String) : Nil
    @body_editor.insert_text(text)
    @body_autosaver.edited
  end

  def br_mode : Mode
    @mode
  end

  def br_edit! : Nil
    @mode = Mode::EditBody
  end

  def br_reload! : Nil
    reload_body_from_tree!
  end

  def br_unread? : Bool
    @body_unread
  end

  def br_dirty? : Bool
    @body_autosaver.dirty?
  end
end

private class BrRefused < SQLite3::Exception
  def initialize(@code : Int32)
    @message = "database is locked"
  end
end

private class BrSurface
  include RaylibCompose::Surface
  property code : Int32? = nil
  getter draws = 0

  def initialize(@name : String = "body", @code : Int32? = nil)
  end

  def name : String
    @name
  end

  def draw(canvas : RaylibCompose::Canvas, rect : RaylibCompose::Rect) : Nil
    @draws += 1
    @code.try { |code| raise BrRefused.new(code) }
  end
end

# Refuses the read of a note's lines, and only that.
private class BrNotes < Burl::Notes
  property? refusing = false

  def blocks : Burl::Blocks
    raise BrRefused.new(5) if refusing?
    super
  end
end

private BR_FRAME = 1.0 / 60

private def with_busy_app(&)
  keys = {"BURL_UI_SETTINGS", Burl::UI::CrashReport::DIR_ENV, Burl::UI::Recovered::DIR_ENV}
  previous = keys.map { |key| ENV[key]? }
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::CrashReport::DIR_ENV] = File.join(dir, "crashes")
    ENV[Burl::UI::Recovered::DIR_ENV] = File.join(dir, "recovered")
    begin
      with_test_db do |db|
        notes = BrNotes.new(db.db)
        notes.create(nil, "First", "first text", format: "markdown")
        second = notes.create(nil, "Second", "a line that must stay", format: "markdown")
        db.save
        app = Burl::UI::App.new(notes, db)
        still = Time.instant
        app.frame_clock = Burl::UI::FrameClock.new(-> { still })
        begin
          yield app, db, notes, second
        ensure
          # A read still open when the notebook is deleted leaves its -wal
          # and -shm, which the leak guard fails on (LEAKGUARD-LATE-READER).
          app.br_settle!
        end
      end
    ensure
      Burl::UI::App.draw_for_spec = nil
      keys.zip(previous) { |key, value| value ? (ENV[key] = value) : ENV.delete(key) }
    end
  end
end

private def br_frame!(app : Burl::UI::App) : Nil
  app.br_advance!(BR_FRAME)
  app.update_guarded
  app.draw_guarded
end

describe "a read refused because another program holds the notebook" do
  # 15 is what SQLite's own retry inside a read ends in (SQLITE_PROTOCOL).
  {5 => "busy", 6 => "locked", 15 => "refused by the locking protocol"}.each do |code, word|
    it "cuts the pane short and keeps the window when the read is #{word}" do
      with_busy_app do |app, db, _notes, _second|
        refused = BrSurface.new(code: code)
        after = BrSurface.new("footer")
        Burl::UI::App.draw_for_spec = -> do
          app.br_draw_surface(refused)
          app.br_draw_surface(after)
          nil
        end
        180.times { br_frame!(app) }
        refused.draws.should eq(180)
        after.draws.should eq(180)
        db.damaged.should be_nil
        app.damage_reports.should eq(0)
        app.footer_save_state.should start_with("waiting ")
        app.br_repaint?.should be_true
      end
    end
  end

  it "counts the wait, and stops once a frame reads" do
    with_busy_app do |app, _db, _notes, _second|
      surface = BrSurface.new(code: 5)
      Burl::UI::App.draw_for_spec = -> do
        app.br_draw_surface(surface)
        nil
      end
      br_frame!(app)
      app.br_advance!(3.0)
      br_frame!(app)
      app.footer_save_state.should eq("waiting 3 s")
      surface.code = nil
      5.times { br_frame!(app) }
      app.footer_save_state.should_not contain("waiting")
      app.br_repaint?.should be_false
    end
  end

  it "still raises an interrupt" do
    with_busy_app do |app, _db, _notes, _second|
      Burl::UI::App.draw_for_spec = -> do
        app.br_draw_surface(BrSurface.new(code: 9))
        nil
      end
      expect_raises(BrRefused) { app.draw_guarded }
    end
  end

  it "never writes the empty body it shows in place of the one it could not read" do
    with_busy_app do |app, _db, notes, second|
      notes.refusing = true
      app.run_script_guarded("down")
      app.br_body_text.should eq("")
      app.br_unread?.should be_true
      app.br_edit!
      br_frame!(app)
      app.br_mode.should_not eq(Burl::UI::App::Mode::EditBody)
      app.flush_body!
      notes.refusing = false
      notes.find(second.id).not_nil!.body.should eq("a line that must stay")
      br_frame!(app)
      app.br_body_text.should eq("a line that must stay")
    end
  end

  it "keeps the unsaved text when a reload of the same note cannot read it" do
    with_busy_app do |app, _db, notes, second|
      app.run_script_guarded("down")
      br_frame!(app)
      app.br_edit!
      app.br_type!("typed ")
      typed = app.br_body_text
      typed.should contain("a line that must stay")
      notes.refusing = true
      app.br_reload!
      app.br_unread?.should be_false
      app.br_body_text.should eq(typed)
      app.br_dirty?.should be_true
      notes.refusing = false
      app.flush_body!
      notes.find(second.id).not_nil!.body.should eq(typed)
    end
  end

  # No gesture reaches this: the editor and every gesture that asks
  # `#editor_refused?` are shut while the text is unread. It is the backstop.
  it "does not report text put into the stand-in as saved, on quit as well" do
    with_busy_app do |app, _db, notes, second|
      notes.refusing = true
      app.run_script_guarded("down")
      br_frame!(app)
      app.br_type!("typed into nothing")
      expect_raises(Burl::UI::App::UnreadBodyTyped) { app.flush_body! }
      app.br_dirty?.should be_true
      app.ready_to_quit?.should be_false
      app.br_dirty?.should be_true
      kept = Dir.children(Burl::UI::Recovered.dir).map { |name| File.read(File.join(Burl::UI::Recovered.dir, name)) }
      kept.any?(&.includes?("typed into nothing")).should be_true
      notes.refusing = false
      5.times { br_frame!(app) }
      app.br_body_text.should eq("typed into nothing")
      notes.find(second.id).not_nil!.body.should eq("a line that must stay")
      app.ready_to_quit?.should be_true
    end
  end
end
