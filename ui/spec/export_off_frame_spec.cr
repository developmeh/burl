require "./spec_helper"
require "../src/burl_ui/*"

# Plan 196 S3 (c): File > Export runs off the frame, to the frames Paul
# ruled on note 196. Driven through the script steps a render scenario
# uses (`export-sql`, `browse-confirm`). The app's job runner is swapped
# for one whose work runs only when the example says, so "still running"
# and "fails" are states an example can hold rather than race.
class Burl::UI::App
  def export_spec_step(step : String) : Nil
    run_script(step)
  end

  def export_spec_mode : Mode
    @mode
  end

  def export_spec_jobs=(jobs : Burl::UI::Jobs) : Nil
    @jobs = jobs
  end

  def export_spec_typed!(text : String) : Nil
    @guidance_editor = RaylibWidgets::TextEditor.new(text)
  end

  def export_spec_guidance_text : String
    @guidance_editor.text
  end

  def export_spec_disarm_guidance_fault! : Nil
    @guidance_write_fault_armed = false
  end

  # The once-a-frame hook, run here because these examples step actions,
  # not frames.
  def export_spec_resume! : Nil
    resume_held_switch!
  end
end

# Runs each submitted job's work when `#run_next` is called, on the
# caller: the work itself is the real export.
private class ManualLaunch
  getter pending = [] of Proc(Nil)

  def launcher : Proc(Proc(Nil), Nil)
    ->(body : Proc(Nil)) { @pending << body; nil }
  end

  def run_next : Nil
    @pending.shift.call
  end
end

private def with_export_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    db = Burl::Database.create(File.join(dir, "book.burl"))
    begin
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "First", "a line")
      db.save
      app = Burl::UI::App.new(notes, db)
      launch = ManualLaunch.new
      app.export_spec_jobs = Burl::UI::Jobs.new(launch.launcher)
      yield app, launch, dir
    ensure
      # A switch leaves the window on a connection only this closes.
      app.try { |a| a.db.close unless a.db.same?(db) }
      db.close
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

private def start(app : Burl::UI::App, verb : String) : Nil
  app.export_spec_step(verb)
  app.export_spec_step("browse-confirm")
end

describe "File > Export off the frame (plan 196 S3)" do
  # S3-1 then S3-2. The control for "exporting" is the landed state, and
  # the file not existing before the work runs is the control for its
  # existing after.
  it "closes the panel at once, says 'exporting', then 'exported' once the file is written" do
    with_export_app do |app, launch, dir|
      start(app, "export-sql")
      app.export_spec_mode.should eq(Burl::UI::App::Mode::Tree)
      app.footer_save_state.should eq("exporting book.sql...")
      app.footer_save_error?.should be_false
      app.exports_pending?.should be_true
      File.exists?(File.join(dir, "book.sql")).should be_false
      launch.run_next
      app.jobs.apply_finished
      app.footer_save_state.should eq("exported book.sql")
      File.exists?(File.join(dir, "book.sql")).should be_true
      app.exports_pending?.should be_false
    end
  end

  # The stripped export (#336) is the one that runs `VACUUM INTO` on the
  # notebook, and still narrates in the file zone once it lands. Found by
  # its render scenario failing: a `query_only` reader refuses
  # `VACUUM INTO` as a write.
  it "exports without attachments too, and narrates it in the file zone" do
    with_export_app do |app, launch, dir|
      start(app, "export-stripped")
      app.footer_save_state.should eq("exporting book-light.burl...")
      launch.run_next
      app.jobs.apply_finished
      app.footer_save_state.should eq("exported book-light.burl")
      app.footer_file_details.should start_with("wrote book-light.burl")
      File.exists?(File.join(dir, "book-light.burl")).should be_true
    end
  end

  # S3-6: a second export, chosen while the first runs, is counted, and
  # starts when the first lands.
  it "queues a second export behind the first and runs it when the first lands" do
    with_export_app do |app, launch, dir|
      start(app, "export-sql")
      start(app, "export-markdown")
      app.footer_save_state.should eq("exporting book.sql... - 1 queued")
      launch.pending.size.should eq(1)
      launch.run_next
      app.jobs.apply_finished
      app.footer_save_state.should eq("exporting book-markdown...")
      launch.run_next
      app.jobs.apply_finished
      app.footer_save_state.should eq("exported book-markdown")
      Dir.exists?(File.join(dir, "book-markdown")).should be_true
    end
  end

  # S3-3 (P2) and S3-7 (P4): a failure is said in the footer, in the
  # error ink, and kept in front of a queued export that still runs.
  it "says a failure in the error ink, keeps it in front of the queued export, and runs that one" do
    with_export_app do |app, launch, dir|
      start(app, "export-sql")
      start(app, "export-markdown")
      # Before the work runs: `Database#export_sql` refuses an existing file.
      File.write(File.join(dir, "book.sql"), "in the way")
      launch.run_next
      app.jobs.apply_finished
      zone = app.footer_save_state
      zone.should start_with("could not write book.sql: ")
      zone.should end_with(" - exporting book-markdown...")
      app.footer_save_error?.should be_true
      launch.run_next
      app.jobs.apply_finished
      app.footer_save_state.should eq("exported book-markdown")
      app.footer_save_error?.should be_false
    end
  end

  it "says a lone failure in the error ink, until the zone's next message" do
    with_export_app do |app, launch, dir|
      start(app, "export-sql")
      File.write(File.join(dir, "book.sql"), "in the way")
      launch.run_next
      app.jobs.apply_finished
      app.footer_save_state.should start_with("could not write book.sql: ")
      app.footer_save_error?.should be_true
    end
  end

  # Paul, 2026-10-14: "switching notebooks while an export runs waits,
  # like quit". The notebook still open before the export lands is the
  # control for the switch happening after it.
  it "waits to switch notebooks until the export lands, saying so" do
    with_export_app do |app, launch, dir|
      other = File.join(dir, "other.burl")
      Burl::Database.create(other).close
      start(app, "export-sql")
      app.open_database!(other)
      app.db.path.should eq(File.join(dir, "book.burl"))
      app.footer_save_state.should eq("finishing book.sql, then switching...")
      launch.run_next
      app.jobs.apply_finished
      app.db.path.should eq(other)
    end
  end

  # ...and for the whole queue, as a quit does.
  it "waits for every queued export before switching" do
    with_export_app do |app, launch, dir|
      other = File.join(dir, "other.burl")
      Burl::Database.create(other).close
      start(app, "export-sql")
      start(app, "export-markdown")
      app.open_database!(other)
      app.footer_save_state.should eq("finishing book.sql, 1 queued, then switching...")
      launch.run_next
      app.jobs.apply_finished
      app.db.path.should eq(File.join(dir, "book.burl"))
      app.footer_save_state.should eq("finishing book-markdown, then switching...")
      launch.run_next
      app.jobs.apply_finished
      app.db.path.should eq(other)
    end
  end

  # burl-3a's W2, the coordinator's ruling: the switch still happens,
  # and a failed export's note survives it (Paul's P4: a failure stays
  # visible until something replaces it). Without the carry, the
  # switch's `#reset_to!` moved `last_saved_at` and the note was gone.
  it "switches after a failed export, and keeps the failure up in the new file" do
    with_export_app do |app, launch, dir|
      other = File.join(dir, "other.burl")
      Burl::Database.create(other).close
      start(app, "export-sql")
      File.write(File.join(dir, "book.sql"), "in the way")
      app.open_database!(other)
      launch.run_next
      app.jobs.apply_finished
      app.db.path.should eq(other)
      app.footer_save_state.should start_with("could not write book.sql: ")
      app.footer_save_error?.should be_true
    end
  end

  # burl-3a's W3, the coordinator's ruling: a pending Save As's copy is
  # always written once the exports land; only its switch can be
  # superseded. Here a later Open takes the switch: the window goes to
  # the opened file, the copy is on disk, and the footer says so.
  it "writes a waiting Save As's copy when a later Open takes its switch" do
    with_export_app do |app, launch, dir|
      copy = File.join(dir, "book-2.burl")
      other = File.join(dir, "other.burl")
      Burl::Database.create(other).close
      start(app, "export-sql")
      app.save_as!(copy)
      app.open_database!(other)
      File.exists?(copy).should be_false
      launch.run_next
      app.jobs.apply_finished
      File.exists?(copy).should be_true
      app.db.path.should eq(other)
      app.footer_file_details.should start_with("saved a copy as book-2.burl")
    end
  end

  # burl-3a's W4: Save As, Enter, Save As, Enter during one wait asks for
  # one path twice (the dialog proposes the same default while the first
  # copy is unwritten). That is one request: the copy is written once,
  # and the window switches to it, with no failure said.
  it "treats the same Save As asked for twice during a wait as one" do
    with_export_app do |app, launch, dir|
      copy = File.join(dir, "book-2.burl")
      start(app, "export-sql")
      app.save_as!(copy)
      app.save_as!(copy)
      launch.run_next
      app.jobs.apply_finished
      File.exists?(copy).should be_true
      app.db.path.should eq(copy)
      app.footer_file_details.should_not start_with("could not")
    end
  end

  # ...and a quit takes it: the copy is written, then the window leaves.
  it "writes a waiting Save As's copy before a quit leaves" do
    with_export_app do |app, launch, dir|
      copy = File.join(dir, "book-2.burl")
      start(app, "export-sql")
      app.save_as!(copy)
      app.export_spec_step("quit")
      app.leave_frame_loop?(false).should be_false
      launch.run_next
      app.jobs.apply_finished
      File.exists?(copy).should be_true
      app.leave_frame_loop?(false).should be_true
    end
  end

  # S3-5 (P3b): a quit waits for the export, says so, and goes once it
  # has landed.
  it "waits to quit until the export lands, saying so" do
    with_export_app do |app, launch, _|
      start(app, "export-sql")
      app.export_spec_step("quit")
      app.leave_frame_loop?(false).should be_false
      app.footer_save_state.should eq("finishing book.sql, then quitting...")
      launch.run_next
      app.jobs.apply_finished
      app.leave_frame_loop?(false).should be_true
    end
  end
end

# Plan 285 Backlog, "a read-only `Database` open", its "Not done"
# sentence (EXPORTRO). The stripped export's reader was opened read-write
# with `query_only` off, for `VACUUM INTO`, so a write through that one
# handle would have committed into the notebook the frame is editing.
# SQLite refuses every write on a READONLY connection and still runs
# `VACUUM INTO`, which writes only the new file (measured on 3.53.3).
private def with_stripped_request(&)
  with_test_dir do |dir|
    db = Burl::Database.create(File.join(dir, "book.burl"))
    begin
      Burl::Notes.new(db.db).create(nil, "Kept", "a line")
      db.save
      request = Burl::UI::App::ExportRequest.new(Burl::UI::App::BrowsePurpose::ExportStripped,
        File.join(dir, "book-light.burl"), db.path, false, nil, nil)
      yield db, request, dir
    ensure
      db.close
    end
  end
end

describe "the stripped export's reader (plan 285, EXPORTRO)" do
  it "refuses an INSERT, and leaves the notebook's -wal as it was" do
    with_stripped_request do |db, request, _|
      wal = "#{db.path}-wal"
      before = File.exists?(wal) ? File.read(wal).to_slice.dup : nil
      reader = Burl::UI::App.open_export_reader(request)
      begin
        expect_raises(SQLite3::Exception, "attempt to write a readonly database") do
          reader.db.exec("INSERT INTO notes (title, body, sort_key, stable_id, format) " \
                         "VALUES ('Written', '', 'z', 'deadbeefdeadbeefdeadbeefdeadbeef', 'markdown')")
        end
      ensure
        reader.close
      end
      (File.exists?(wal) ? File.read(wal).to_slice : nil).should eq(before)
      db.db.scalar("SELECT COUNT(*) FROM notes WHERE title = 'Written'").should eq(0)
    end
  end

  # The control for the refusal above: the same reader still does the one
  # thing it is opened for, and the file is the one a read-write reader
  # writes, byte for byte.
  it "still writes the stripped export, the same file a read-write reader writes" do
    with_stripped_request do |db, request, dir|
      outcome = Burl::UI::App.export_off_frame(request)
      outcome.failure.should be_nil
      reference = File.join(dir, "reference-light.burl")
      writable = Burl::Database.open_reader(db.path, query_only: false)
      begin
        writable.publish_stripped_snapshot_to(reference)
      ensure
        writable.close
      end
      File.read(request.path).to_slice.should eq(File.read(reference).to_slice)
    end
  end
end

# Plan 285, GUIDEHIDESTRAND residual L2, the half that is built: guidance
# typed while a Save As waits for the exports is in the copy. The switch's
# own leave used to run after the copies were written, so the text went
# into the file the window was leaving. A refused leave holds the copies
# and the switch until the box is left (GUIDEHELDSWITCH, below).
private def copy_guidance(copy : String) : Array(String)
  db = Burl::Database.open(copy)
  begin
    first = Burl::Notes.new(db.db).all.find! { |n| n.title == "First" }
    Burl::Guidance.new(db.db).of(first.id).map(&.text)
  ensure
    db.close
  end
end

describe "guidance typed while a Save As waits (plan 285, GUIDEHIDESTRAND L2)" do
  it "is in the copy, and the window switches to it" do
    with_export_app do |app, launch, dir|
      copy = File.join(dir, "book-2.burl")
      start(app, "export-sql")
      app.save_as!(copy)
      app.export_spec_step("edit-guidance")
      app.export_spec_typed!("typed while waiting")
      launch.run_next
      app.jobs.apply_finished
      app.db.path.should eq(copy)
      copy_guidance(copy).should eq(["typed while waiting"])
    end
  end

  # GUIDEHELDSWITCH (burl-coordinator, the keep-until-left half): a refused
  # leave holds the copy and the switch rather than writing the copy
  # without the text and dropping the switch, as this example used to pin.
  # Nothing is written, the window stays, the box keeps its line and text.
  it "holds the copy and the switch when the leave is refused: nothing written, window and box kept" do
    with_export_app do |app, launch, dir|
      copy = File.join(dir, "book-2.burl")
      start(app, "export-sql")
      app.save_as!(copy)
      app.export_spec_step("edit-guidance")
      app.export_spec_typed!("typed while waiting")
      app.arm_guidance_write_fault!
      launch.run_next
      app.jobs.apply_finished
      File.exists?(copy).should be_false
      File.basename(app.db.path).should eq("book.burl")
      app.export_spec_mode.should eq(Burl::UI::App::Mode::EditGuidance)
      app.guidance_write_failed.should eq(Burl::UI::App::GUIDANCE_NOT_SAVED_BUSY)
      app.held_after_exports?.should be_true
      # Still held while the box is open, however many frames go by.
      app.export_spec_resume!
      File.exists?(copy).should be_false
    end
  end

  # Kept until the box is left, and the copy written only after it is: it
  # carries the text, and the window switches to it.
  it "writes the held copy with the text and switches once the box is left" do
    with_export_app do |app, launch, dir|
      copy = File.join(dir, "book-2.burl")
      start(app, "export-sql")
      app.save_as!(copy)
      app.export_spec_step("edit-guidance")
      app.export_spec_typed!("typed while waiting")
      app.arm_guidance_write_fault!
      launch.run_next
      app.jobs.apply_finished
      app.held_after_exports?.should be_true # the hold happened
      app.export_spec_disarm_guidance_fault!
      app.export_spec_step("escape")
      app.export_spec_mode.should_not eq(Burl::UI::App::Mode::EditGuidance)
      app.export_spec_resume!
      app.held_after_exports?.should be_false
      app.db.path.should eq(copy)
      copy_guidance(copy).should eq(["typed while waiting"])
    end
  end

  # A quit with a hold in place waits for it, writes the box at quit and
  # then the copy, which carries the text; only then may the window go.
  it "writes the held copy at a quit, with the text, before the window may go" do
    with_export_app do |app, launch, dir|
      copy = File.join(dir, "book-2.burl")
      start(app, "export-sql")
      app.save_as!(copy)
      app.export_spec_step("edit-guidance")
      app.export_spec_typed!("typed while waiting")
      app.arm_guidance_write_fault!
      launch.run_next
      app.jobs.apply_finished
      app.export_spec_disarm_guidance_fault!
      app.export_spec_step("quit")
      app.leave_frame_loop?(false).should be_false # held: the quit waits
      app.export_spec_resume!
      copy_guidance(copy).should eq(["typed while waiting"])
      app.held_after_exports?.should be_false
    end
  end

  # The hold's own window: the box is left and, before the frame that
  # resumes the hold, an Open of another notebook is asked. It waits behind
  # the hold and takes its switch (the last request wins), so the held copy
  # is still of this notebook, with the text, and the window ends on the
  # notebook asked for last.
  it "writes the held copy of this notebook, not of one opened before the hold resumed" do
    with_export_app do |app, launch, dir|
      copy = File.join(dir, "book-2.burl")
      other = File.join(dir, "other.burl")
      Burl::Database.create(other).close
      start(app, "export-sql")
      app.save_as!(copy)
      app.export_spec_step("edit-guidance")
      app.export_spec_typed!("typed while waiting")
      app.arm_guidance_write_fault!
      launch.run_next
      app.jobs.apply_finished
      app.export_spec_disarm_guidance_fault!
      app.export_spec_step("escape")
      app.open_database!(other)
      File.basename(app.db.path).should eq("book.burl") # the Open waited
      app.export_spec_resume!
      copy_guidance(copy).should eq(["typed while waiting"])
      app.db.path.should eq(other)
    end
  end

  # Only when something waits: an export alone, landing while the box is
  # being typed in, leaves it alone (burl-support L2a). The leave runs
  # whenever the export queue drains, and closed the box under the typing.
  it "leaves the box open when an export lands with nothing waiting" do
    with_export_app do |app, launch, _dir|
      start(app, "export-sql")
      app.export_spec_step("edit-guidance")
      app.export_spec_typed!("typed while exporting")
      launch.run_next
      app.jobs.apply_finished
      app.export_spec_mode.should eq(Burl::UI::App::Mode::EditGuidance)
      app.export_spec_guidance_text.should eq("typed while exporting")
    end
  end

  # At a quit the box is written, not left: the copy carries the text and
  # the mode stays what the frame showed (N2).
  it "is in the copy a quit writes, and the box stays open" do
    with_export_app do |app, launch, dir|
      copy = File.join(dir, "book-2.burl")
      start(app, "export-sql")
      app.save_as!(copy)
      app.export_spec_step("edit-guidance")
      app.export_spec_typed!("typed while waiting")
      app.export_spec_step("quit")
      launch.run_next
      app.jobs.apply_finished
      copy_guidance(copy).should eq(["typed while waiting"])
      app.export_spec_mode.should eq(Burl::UI::App::Mode::EditGuidance)
    end
  end
end
