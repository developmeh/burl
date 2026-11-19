require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 185's backlog (burl-ff, note 379): committing a remark -- and,
# since lane-annremove, removing one -- while another process holds the
# file's write lock froze the window for about 5 s: the write waited out
# `busy_timeout` inside the frame. Ruled (coordinator, 2026-10-07): those
# writes refuse at once, so the window keeps drawing and the refusal shows
# on the next frame.
#
# ## The instrument
#
# The freeze IS the frame loop blocked inside one synchronous write, so
# headless, the measure is how long that write call blocks: a call that
# returns inside a frame cannot have frozen the window. Measured on
# master's code (2dca0a85): 5005-5010 ms for each. burl-ff's note-379
# probe -- the hover tint following a moving pointer during the wait --
# is the same question asked on a real display, and is the break pass's.
#
# Every example holds the lock from a second connection's
# `BEGIN IMMEDIATE`, as another burl or the MCP holds it.
class Burl::UI::App
  def bf_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def bf_step(step : String) : Nil
    run_script(step)
  end

  def bf_type_in_body!(text : String) : Nil
    @body_editor.insert_text(text)
    @body_autosaver.edited
  end

  def bf_commit! : Bool
    commit_remark!
  end

  def bf_remark_line : String?
    @remark_line
  end

  def bf_remark_text : String
    @remark_editor.text
  end

  def bf_tail_armed? : Bool
    @tail_autosaver.dirty?
  end

  def bf_saved! : Nil
    @tail_autosaver.saved
  end

  def bf_status : String?
    link_status_text
  end
end

# A frame at 60 fps is ~16 ms; the bound leaves room for a slow machine
# and is still two orders under the 5 s it replaces.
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

private def with_remarked_note(&)
  with_app do |db, notes|
    note = notes.create(nil, "Remarked", "mine at the desk\na plain line", format: "markdown")
    line = notes.blocks.of(note.id)[0].stable_id
    remark = notes.annotate(note.id, line, "a remark", "dev", "2026-08-23T14:32:00.000Z")
    db.save
    app = Burl::UI::App.new(notes, db)
    app.bf_select!(note.id)
    app.bf_step("edit-body")
    yield app, db, notes, note, remark
  end
end

# The lock held by a second connection for the block's length.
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

private def flush_spans(&) : Int32
  collected = [] of Burl::OTel::Span
  tracer = Burl::OTel::Tracer.new(->(span : Burl::OTel::Span) { collected << span; nil })
  Burl::Trace.with_tracer(tracer) { yield }
  collected.count { |s| s.name == "burl.ui.flush_body" }
end

describe "a remark write under a held lock refuses at once (plan 185, note 379)" do
  it "refuses a removal inside a frame, and removes nothing" do
    with_remarked_note do |app, db, notes, note, remark|
      app.bf_step("remark-toggle:0")
      holding_lock(db) { began_at_zero { app.bf_step("remark-remove:0:0") } }
      app.bf_status.should eq("remark not removed: the file is busy - nothing changed")
      notes.annotations(note.id).map(&.stable_id).should eq([remark.stable_id])
    end
  end

  {false, true}.each do |dirty|
    it "refuses a commit inside a frame and keeps the text (#{dirty ? "dirty" : "clean"} body)" do
      with_remarked_note do |app, db, notes, note, _|
        app.bf_type_in_body!("x") if dirty
        app.bf_step("remark-begin:1")
        app.bf_step("type:kept words")
        result = true
        holding_lock(db) { began_at_zero { result = app.bf_commit! } }
        result.should be_false
        app.bf_status.should eq(Burl::UI::App::REMARK_BUSY)
        app.footer_file_error?.should be_true
        app.bf_remark_line.should_not be_nil
        app.bf_remark_text.should eq("kept words")
        notes.annotations(note.id).size.should eq(1)
      end
    end
  end

  # (B) The accepted cost: a lock held only briefly is refused rather than
  # waited for. The text is kept, and the second Ctrl+Enter -- once the
  # lock is free -- writes it.
  it "writes on the second commit once a brief hold has ended" do
    with_remarked_note do |app, db, notes, note, _|
      app.bf_step("remark-begin:1")
      app.bf_step("type:second try")
      holding_lock(db) { app.bf_commit!.should be_false }

      app.bf_commit!.should be_true
      notes.annotations(note.id).map(&.text).should contain("second try")
    end
  end

  # The coordinator's addition (1): an unchanged body takes no write lock
  # on a commit, as the leave path already does not. Counted as the
  # `burl.ui.flush_body` spans the commit emits; the dirty body is the
  # presence control.
  {false => 0, true => 1}.each do |dirty, spans|
    it "flushes the body on a commit #{spans} time(s) when the body is #{dirty ? "dirty" : "unchanged"}" do
      with_remarked_note do |app, _, _, _, _|
        app.bf_type_in_body!("x") if dirty
        app.bf_step("remark-begin:1")
        app.bf_step("type:words")
        flush_spans { app.bf_commit!.should be_true }.should eq(spans)
      end
    end
  end

  # Found building the gate above: nothing in the remark code arms the tail
  # save. Adding a remark armed it only through the flush it used to make
  # unconditionally, and removing one (lane-annremove, 2dca0a85) never did,
  # so the footer said "saved" over a write the file had not taken in.
  {"a commit on an unchanged body" => "commit", "a removal" => "remove"}.each do |label, act|
    it "arms the tail save after #{label}" do
      with_remarked_note do |app, _, _, _, _|
        if act == "commit"
          app.bf_step("remark-begin:1")
          app.bf_step("type:words")
          app.bf_saved!
          app.bf_commit!.should be_true
        else
          app.bf_step("remark-toggle:0")
          app.bf_saved!
          app.bf_step("remark-remove:0:0")
        end
        app.bf_tail_armed?.should be_true
      end
    end
  end
end
