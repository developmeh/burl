require "./spec_helper"
require "./support/app_helpers"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 285's backlog: the autosave freeze cycle (burl-ff, note 379) and
# the leave gate's flag-only exposure.
#
# ## The freeze
#
# Under a lock another connection holds (`BEGIN IMMEDIATE`), each
# autosave attempt froze the window ~5 s: `#flush_body!`'s
# `BEGIN IMMEDIATE` and `Database#save`'s `wal_checkpoint(TRUNCATE)` both
# wait out `busy_timeout`. #313's backoff then retried, so the window was
# frozen ~90% of the hold and the footer said nothing new. Measured on
# 4040da9c: the flush 5005 ms, the save 5009 ms -- and the save 5005 ms
# even inside lane-busyfreeze's `with_busy_timeout(0)`, which reached only
# `WriteTransaction.open`.
#
# The instrument is `#write_to_database!` itself, the frame's own call,
# timed: a call that returns inside a frame cannot freeze the window.
# The frame's clocks (`@frame`, `@elapsed`) are driven directly, so the
# backoff and the footer's two seconds are exact rather than slept.
class Burl::UI::App
  def af_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def af_step(step : String) : Nil
    run_script(step)
  end

  def af_type_unmarked!(text : String) : Nil
    @body_editor.insert_text(text)
  end

  def af_type!(text : String) : Nil
    @body_editor.insert_text(text)
    @body_autosaver.edited
  end

  def af_write!(dt : Float64) : Nil
    write_to_database!(dt)
  end

  # The next frame the backoff allows a retry on.
  def af_to_retry_frame! : Nil
    @frame = {@frame, @write_retry_frame}.max
  end

  # An announced save, old enough to be written this frame.
  def af_announce_save! : Nil
    @saving = true
    @save_announced_frame = @frame - SAVE_ANNOUNCE_FRAMES
  end

  def af_advance!(seconds : Float64) : Nil
    @elapsed += seconds
  end

  def af_body_dirty? : Bool
    @body_autosaver.dirty?
  end

  def af_tail_dirty? : Bool
    @tail_autosaver.dirty?
  end

  def af_refusals : Int32
    @write_refusals
  end

  def af_reload! : Nil
    reload_body_from_tree!
  end

  def af_sync! : Nil
    sync_body_to_selection!
  end

  def af_mode : Mode
    @mode
  end

  def af_body_note_id : Int64?
    @body_note_id
  end

  def af_selected_id : Int64?
    @tree.selected_row.try(&.item.id)
  end

  def af_tick_markdown!(index : Int32) : Nil
    toggle_markdown_task!(index)
  end

  def af_body_line(row : Int32) : String
    @body_editor.line(row)
  end
end

# "Refused at once", without a clock (plan 281 LOADBOUNDS): the frame's
# write began at busy_timeout 0, on WriteTransaction's own witness
# (`.last_scoped_begin`). It was `< 100` ms, which flaked under box load;
# a write that began at 0 cannot have waited, however loaded the machine.
private def began_at_zero(&) : Nil
  Burl::WriteTransaction.forget_last_scoped_begin!
  yield
  Burl::WriteTransaction.last_scoped_begin.should eq({Fiber.current, 0})
end

private def with_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        yield db, Burl::Notes.new(db.db)
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

private def with_open_note(&)
  with_app do |db, notes|
    note = notes.create(nil, "Typed", "first line", format: "markdown")
    db.save
    app = Burl::UI::App.new(notes, db).spec_without_queue!
    app.af_select!(note.id)
    app.af_step("edit-body")
    yield app, db, notes, note
  end
end

# Both notes exist before the app loads its tree, so selecting the second
# is a selection the tree can make.
private def with_two_notes(&)
  with_app do |db, notes|
    note = notes.create(nil, "Typed", "first line", format: "markdown")
    other = notes.create(nil, "Other", "other line", format: "markdown")
    db.save
    app = Burl::UI::App.new(notes, db).spec_without_queue!
    app.af_select!(note.id)
    app.af_step("edit-body")
    yield app, db, notes, note, other
  end
end

private def holding_lock(db : Burl::Database, &)
  other = Burl::Database.open(db.path)
  begin
    other.db.exec "BEGIN IMMEDIATE"
    yield
  ensure
    other.db.exec "ROLLBACK"
    other.close
  end
end

describe "the autosave under a held lock (plan 285, note 379)" do
  it "refuses the body flush inside a frame, and keeps the edit" do
    with_open_note do |app, db, notes, note|
      app.af_type!("typed ")
      holding_lock(db) { began_at_zero { app.af_write!(10.0) } }
      app.af_refusals.should eq(1)
      app.af_body_dirty?.should be_true
      notes.find(note.id).not_nil!.body.should eq("first line")
    end
  end

  # The second blocking site: `Database#save`'s WAL checkpoint, which a
  # `WriteTransaction` scope does not reach on its own.
  it "refuses the announced save inside a frame, and keeps it owed" do
    with_open_note do |app, db, _, _|
      app.af_type!("typed ")
      app.af_write!(10.0) # flushed, which arms the tail
      app.af_tail_dirty?.should be_true
      app.af_announce_save!
      holding_lock(db) { began_at_zero { app.af_write!(0.0) } }
      app.af_refusals.should eq(1)
      app.af_tail_dirty?.should be_true
    end
  end

  it "writes everything owed on the first attempt after the lock is released" do
    with_open_note do |app, db, notes, note|
      app.af_type!("typed ")
      holding_lock(db) { app.af_write!(10.0) }
      app.af_to_retry_frame!
      app.af_write!(10.0)

      notes.find(note.id).not_nil!.body.should eq("typed first line")
      app.af_body_dirty?.should be_false
      app.af_refusals.should eq(0)
    end
  end

  # The footer (coordinator's ruling (i)): the drawn `waiting N s`, after
  # refusals have persisted for TORN_READ_SECONDS_BEFORE_NOTICE, counted
  # from the first; cleared by the first success. Before the two seconds,
  # an ordinary contention stays invisible (#313).
  it "says waiting after two seconds of refusal, and stops at the first success" do
    with_open_note do |app, db, _, _|
      app.af_type!("typed ")
      holding_lock(db) do
        app.af_write!(10.0)
        app.footer_save_state.should_not start_with("waiting")
        app.af_advance!(2.5)
        app.af_to_retry_frame!
        app.af_write!(0.0)
        app.footer_save_state.should eq("waiting 2 s")
      end
      app.af_to_retry_frame!
      app.af_write!(10.0)
      app.footer_save_state.should_not start_with("waiting")
    end
  end
end

# The leave gate's exposure (plan 285's backlog, 2026-10-07): an edit in
# the buffer that marked no saver was neither flushed on leave nor
# autosaved, and the next reload threw it away.
describe "leaving the editor with an edit the saver was not told about" do
  it "keeps it through a leave and a reload" do
    with_open_note do |app, _, notes, note|
      app.af_type_unmarked!("unmarked ")
      app.af_step("escape")
      app.af_reload!

      notes.find(note.id).not_nil!.body.should eq("unmarked first line")
    end
  end
end

# Note 400 (burl-ff's break pass on ce9cef1b): leave gestures that flush
# outside the autosave's scope and rescue, each crashing the app under a
# held lock with the typing unsaved. Master 4040da9c raises on them too
# when the gesture lands during the hold (measured headless: 5006 ms,
# then `WriteRefused`); on a real display it survived only because its
# own frozen window took the gesture after the release. Here each lands
# during the hold, on purpose.
describe "a leave gesture under a held lock (note 400)" do
  it "Esc is refused at once, and the editor stays open with the text" do
    with_open_note do |app, db, notes, note|
      app.af_type!("typed ")
      holding_lock(db) { began_at_zero { app.af_step("escape") } }
      app.af_mode.should eq(Burl::UI::App::Mode::EditBody)
      app.af_body_dirty?.should be_true
      app.af_refusals.should eq(1)
      app.af_to_retry_frame!
      app.af_write!(10.0)
      notes.find(note.id).not_nil!.body.should eq("typed first line")
    end
  end

  it "says waiting after two seconds of a refused Esc" do
    with_open_note do |app, db, _, _|
      app.af_type!("typed ")
      holding_lock(db) do
        app.af_step("escape")
        app.af_advance!(2.5)
        app.footer_save_state.should eq("waiting 2 s")
      end
    end
  end

  it "refuses a selection change, keeping the note and its text" do
    with_two_notes do |app, db, notes, note, other|
      app.af_type!("typed ")
      holding_lock(db) do
        began_at_zero do
          app.af_select!(other.id)
          app.af_selected_id.should eq(other.id) # the click did move it
          app.af_sync!
        end
      end
      app.af_body_note_id.should eq(note.id)
      app.af_selected_id.should eq(note.id)
      app.af_mode.should eq(Burl::UI::App::Mode::EditBody)
      app.af_to_retry_frame!
      app.af_write!(10.0)
      notes.find(note.id).not_nil!.body.should eq("typed first line")
    end
  end

  # The control: with no lock, the same gesture moves to the other note
  # and saves on the way, so the refusal above is the lock's doing.
  it "lets the same selection change through once nothing holds the lock" do
    with_two_notes do |app, _, notes, note, other|
      app.af_type!("typed ")
      app.af_select!(other.id)
      app.af_sync!

      app.af_body_note_id.should eq(other.id)
      notes.find(note.id).not_nil!.body.should eq("typed first line")
    end
  end
end

# Quit waits (note 400's ruling (2)): master's blocking wait, on purpose.
# `#ready_to_quit?` is what the frame loop asks before it lets the window
# go. A refusal is an answer, not a raise, and the loop keeps drawing
# "waiting N s" between attempts.
describe "quitting under a held lock (note 400)" do
  it "is not ready while the lock is held, and keeps the text" do
    with_open_note do |app, db, notes, note|
      app.af_type!("typed ")
      ready = holding_lock(db) { app.ready_to_quit? }

      ready.should be_false
      app.af_body_dirty?.should be_true
      app.af_refusals.should eq(1)
      notes.find(note.id).not_nil!.body.should eq("first line")
    end
  end

  it "is ready once the lock is released, with the text written" do
    with_open_note do |app, db, notes, note|
      app.af_type!("typed ")
      holding_lock(db) { app.ready_to_quit? }
      app.ready_to_quit?.should be_true
      notes.find(note.id).not_nil!.body.should eq("typed first line")
    end
  end

  # The window's X is reported by raylib for one poll only, so the loop's
  # test latches it: the frames after it, which report no X, still wait
  # to quit, and then quit.
  it "keeps waiting after the window's X, and leaves once the text is in" do
    with_open_note do |app, db, notes, note|
      app.af_type!("typed ")
      holding_lock(db) do
        app.leave_frame_loop?(true).should be_false
        app.af_advance!(2.5)
        app.leave_frame_loop?(false).should be_false
        app.footer_save_state.should eq("waiting 2 s")
      end
      app.leave_frame_loop?(false).should be_true
      notes.find(note.id).not_nil!.body.should eq("typed first line")
    end
  end

  it "never raises out of keep_open_edits! under a held lock" do
    with_open_note do |app, db, _, _|
      app.af_type!("typed ")
      holding_lock(db) { app.keep_open_edits! }
      app.af_body_dirty?.should be_true
    end
  end
end

# The mid-gesture flushes (note 400's enumeration): a Tree-mode edit is
# made in the buffer and flushed as the gesture's last step. Under a held
# lock that flush is refused at once and the edit waits in the buffer for
# the autosave -- and, being outside the editor, it is the selection sync
# that must not reload over it.
describe "a Tree-mode edit under a held lock (note 400)" do
  it "keeps a ticked task through a refused flush and a refused selection change" do
    with_app do |db, notes|
      note = notes.create(nil, "Tasks", "- [ ] buy milk", format: "markdown")
      other = notes.create(nil, "Other", "other line", format: "markdown")
      db.save
      app = Burl::UI::App.new(notes, db).spec_without_queue!
      app.af_select!(note.id)
      app.af_sync!
      holding_lock(db) do
        began_at_zero do
          app.af_tick_markdown!(0)
          app.af_select!(other.id)
          app.af_sync!
        end
      end
      app.af_body_line(0).should start_with("- [x] ")
      app.af_body_dirty?.should be_true
      app.af_body_note_id.should eq(note.id)
      app.af_selected_id.should eq(note.id)
      notes.find(note.id).not_nil!.body.should eq("- [ ] buy milk")
      app.af_to_retry_frame!
      app.af_write!(10.0)
      notes.find(note.id).not_nil!.body.should start_with("- [x] ")
    end
  end
end

# Plan 285, 2026-10-07: "waiting N s" only while something is owed. A
# one-shot write refused under a held lock (ui.cr's backstop calls
# `#note_write_refused!`, e.g. for an F2 rename) is retried by nothing,
# so a footer counting from it said "waiting" about nothing -- measured
# on 7c104577 as "waiting 3 s", then "waiting 33 s", with body and tail
# clean throughout.
describe "the waiting footer with nothing owed (plan 285)" do
  it "does not count after a one-shot refusal" do
    with_open_note do |app, _, _, _|
      app.af_step("escape")
      app.af_body_dirty?.should be_false
      app.af_tail_dirty?.should be_false
      app.note_write_refused!
      [3.0, 30.0].each do |seconds|
        app.af_advance!(seconds)
        app.af_to_retry_frame!
        app.af_write!(1.0)
        app.footer_save_state.should_not start_with("waiting")
      end
    end
  end

  it "counts a later owed refusal from itself, not from the stale one" do
    with_open_note do |app, db, _, _|
      app.af_step("escape")
      app.note_write_refused!
      app.af_advance!(30.0)
      app.af_to_retry_frame!
      app.af_write!(1.0)
      app.af_step("edit-body")
      app.af_type!("typed ")
      holding_lock(db) do
        app.af_to_retry_frame!
        app.af_write!(10.0)
        app.af_advance!(2.5)
        app.footer_save_state.should eq("waiting 2 s")
      end
    end
  end
end

# The quit arm of "owed": a quit held up only by guidance (the body clean)
# is still waiting, and says so while the window loops.
describe "the waiting footer while a quit waits on guidance (plan 285)" do
  it "counts while the guidance write is refused" do
    with_open_note do |app, db, _, note|
      app.af_step("escape")
      app.af_step("edit-guidance")
      app.af_mode.should eq(Burl::UI::App::Mode::EditGuidance) # the door opened
      app.af_step("type:GUIDE")
      app.af_body_dirty?.should be_false
      app.af_tail_dirty?.should be_false
      holding_lock(db) do
        app.leave_frame_loop?(true).should be_false
        app.af_advance!(2.5)
        app.af_to_retry_frame!
        app.af_write!(1.0)
        app.footer_save_state.should eq("waiting 2 s")
      end
      app.leave_frame_loop?(false).should be_true
      Burl::Guidance.new(db.db).of(note.id).map(&.text).should eq(["GUIDE"])
    end
  end
end

# The tail arm of "owed": the body already flushed, an announced save
# refused, so only the tail is waiting -- and the footer says so.
describe "the waiting footer while only the tail is owed (plan 285)" do
  it "counts a refused announced save" do
    with_open_note do |app, db, _, _|
      app.af_type!("typed ")
      app.af_write!(10.0) # flushed, which arms the tail
      app.af_body_dirty?.should be_false
      app.af_tail_dirty?.should be_true
      holding_lock(db) do
        app.af_announce_save!
        app.af_write!(0.0)
        app.af_advance!(2.5)
        app.af_to_retry_frame!
        app.af_write!(0.0)
        app.footer_save_state.should eq("waiting 2 s")
      end
    end
  end
end

# A copy of the notebook is built from one reading of it, and the .burl
# cannot be rewritten while that reading lasts.
describe "the autosave while a copy is being read" do
  it "keeps the save owed, says nothing, and lands it afterwards" do
    with_open_note do |app, db, _, note|
      app.af_type!("typed ")
      app.af_write!(10.0) # flushed, which arms the tail
      app.af_announce_save!
      path = File.tempname("burl-copy-read", ".burl")
      Burl::Fork.on_read = ->(_note_id : Int64) do
        began_at_zero { app.af_write!(0.0) }
        nil
      end
      begin
        Burl::Fork.build_only!(db, note.id, path)
      ensure
        Burl::Fork.on_read = nil
        File.delete?(path)
      end
      app.af_refusals.should eq(1)
      app.af_tail_dirty?.should be_true
      app.footer_save_state.should_not start_with("waiting")

      app.af_to_retry_frame!
      app.af_announce_save!
      app.af_write!(0.0)
      app.af_refusals.should eq(0)
      app.af_tail_dirty?.should be_false
      db.unflushed?.should be_false
    end
  end
end
