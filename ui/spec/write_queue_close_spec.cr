require "./spec_helper"
require "../src/burl_ui/*"
require "./support/key_input_stub"

# Closing with changes waiting, and the next open (plan 2623 slice 4;
# REVIEW 2684 item 2, frames q4-1 to q4-3, approved as drawn).
#
# Ctrl+Q, or the window's X, with changes waiting for the lock keeps the
# window up for up to 5 s while the drain runs, and says so at once:
# "closing - 2 changes waiting for burl-mcp - Ctrl+Q again closes now".
# If they land, it closes then. If the lock is still held at 5 s, it says
# "2 changes kept in n.burl-queue - added when you next open n.burl" for
# 2 s, then closes. Ctrl+Q or X again closes at once. The next open adds
# the changes on its first frame, before that frame is drawn, and the file
# zone says "n.burl - 2 changes from last time added"; when the lock is
# held then too, it says so whenever they land.
#
# Before this slice a close did not wait: the changes stayed in the queue
# file and the next open added them without a word. Every wait here runs
# on the window's own clock, `#elapsed`, which `wqcl_frame!` moves one
# probe at a time: no spec sleeps. Helpers are prefixed `wqcl_`, since
# every ui spec shares one binary.

class Burl::UI::App
  # One pass of the frame loop: asks whether to leave, as `ui.cr` asks
  # before each frame, then applies what finished off the frame, asks
  # whether a file held at open has freed, and runs the drain one probe
  # on, as `#update` does. Answers the question.
  def wqcl_frame!(close_pressed : Bool = false) : Bool
    leave = leave_frame_loop?(close_pressed)
    @jobs.apply_finished
    @elapsed += HELD_PROBE_SECONDS
    @frame += 1
    poll_held_elsewhere!
    drain_queue!
    leave
  end

  # Who holds the lock, as the window will be told (`wqcw_holder_is`).
  def wqcl_holder_is(name : String?) : Nil
    @queue_holder_lookup = ->(_path : String) { name.as(String?) }
  end

  # A landing is not split by the frame's budget (`wqcw_budget`).
  def wqcl_lift_budget! : Nil
    @queue_frame_budget = 1.hour
  end

  def wqcl_note(id : Int64) : Burl::Note
    @notes.find(id).not_nil!
  end

  # Ctrl+Q as a frame reads it: the `Everywhere` rows, run ahead of any
  # mode's own keys.
  def wqcl_ctrl_q! : Nil
    keys, held = km_chord("accel+Q")
    @key_input = KmStubInput.new(keys, held)
    dispatch_keys(Keys::Chain::Everywhere) { |row| fire!(row); true }
  end

  def wqcl_mode : Mode
    @mode
  end

  def wqcl_file_menu_open? : Bool
    @file_menu.open?
  end
end

private def wqcl_hold_lock(path : String, &)
  DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |holder|
    holder.using_connection do |conn|
      conn.exec "BEGIN IMMEDIATE"
      begin
        yield
      ensure
        conn.exec "ROLLBACK"
      end
    end
  end
end

# As ui.cr's frame loop runs a gesture, with its `Burl::Queued` arm.
private def wqcl_gesture(app : Burl::UI::App, &) : Nil
  Burl::WriteTransaction.with_busy_timeout(0) { yield }
rescue ex : Burl::Queued
  app.note_queued!(ex)
end

# The window's settings and recovered folder in a scratch directory, and
# a notebook there with notes Kept and Other. Yields the directory, the
# path and the two ids.
private def wqcl_notebook(&)
  previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = File.join(dir, "recovered")
    path = File.join(dir, "n.burl")
    db = Burl::Database.create(path)
    kept = other = 0_i64
    begin
      notes = Burl::Notes.new(db.db)
      kept = notes.create(nil, "Kept", "first line", format: "markdown").id
      other = notes.create(nil, "Other", "second line", format: "markdown").id
    ensure
      db.close
    end
    yield dir, path, kept, other
  ensure
    previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
    previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
  end
end

# A window on `path`, with burl-mcp holding the lock as far as it is
# told and the budget lifted. Closed through the window
# (`App#close_database!`, as `ui.cr` closes it), or, with `killed`, left
# as a kill leaves it.
private def wqcl_window(path : String, killed : Bool = false, &) : Nil
  # As `ui.cr` opens it: held, and editable, when the lock is taken.
  db = Burl::Database.open_or_hold(path)
  app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
  app.wqcl_holder_is("burl-mcp")
  app.wqcl_lift_budget!
  yield app
  if killed
    # What a kill leaves: the queue file as it is, its `flock` gone with
    # the process, and no sync or close of the window's own.
    Burl::WriteQueue.detach(db.db)
    db.close
  else
    app.close_database!
  end
end

# Two changes, as the goldens make them: a rename of Kept and typing in
# Other.
private def wqcl_two_changes(app : Burl::UI::App, kept : Int64, other : Int64) : Nil
  app.spec_select!(kept)
  wqcl_gesture(app) { app.spec_step("rename,type:Groceries,rename-commit") }
  app.spec_select!(other)
  wqcl_gesture(app) { app.spec_step("edit-body,type:more ,escape") }
end

private def wqcl_quit(app : Burl::UI::App) : Nil
  wqcl_gesture(app) { app.spec_step("quit") }
end

private def wqcl_on_disk(path : String, id : Int64) : Burl::Note
  db = Burl::Database.open(path)
  begin
    Burl::Notes.new(db.db).find(id).not_nil!
  ensure
    db.close
  end
end

WQCL_CLOSING_TWO = "closing - 2 changes waiting for burl-mcp - Ctrl+Q again closes now"
WQCL_KEPT_TWO    = "2 changes kept in n.burl-queue - added when you next open n.burl"

describe "closing with changes waiting (plan 2623 slice 4, frames q4-1 and q4-2)" do
  it "says at once that it is closing, with no 2 s delay, and does not leave" do
    wqcl_notebook do |_dir, path, kept, other|
      wqcl_window(path) do |app|
        wqcl_hold_lock(path) do
          wqcl_two_changes(app, kept, other)
          wqcl_quit(app)
          app.wqcl_frame!.should be_false
          app.footer_save_state.should eq(WQCL_CLOSING_TWO)
        end
      end
    end
  end

  it "closes once the changes land, with them in the notebook and the queue file gone" do
    wqcl_notebook do |_dir, path, kept, other|
      wqcl_window(path) do |app|
        wqcl_hold_lock(path) do
          wqcl_two_changes(app, kept, other)
          wqcl_quit(app)
          # 3 s of the wait, the lock held throughout.
          12.times { app.wqcl_frame!.should be_false }
          app.footer_save_state.should eq(WQCL_CLOSING_TWO)
        end
        left = (1..3).find { app.wqcl_frame! }
        left.should_not be_nil
        app.wqcl_note(kept).title.should eq("Groceries")
        app.wqcl_note(other).body.should contain("more")
        File.exists?(Burl::WriteQueue.path_for(path)).should be_false
      end
    end
  end

  it "keeps the changes for the next open when the lock is still held at 5 s, says so for 2 s, then closes" do
    wqcl_notebook do |_dir, path, kept, other|
      wqcl_window(path) do |app|
        wqcl_hold_lock(path) do
          wqcl_two_changes(app, kept, other)
          wqcl_quit(app)
          kept_at = nil
          left_at = nil
          40.times do |i|
            left = app.wqcl_frame!
            kept_at ||= i if app.footer_save_state == WQCL_KEPT_TWO
            app.footer_save_state.should eq(WQCL_CLOSING_TWO) unless kept_at
            if left
              left_at = i
              break
            end
          end
          # Frame 0 starts the wait; each frame is one probe, 0.25 s.
          shown = kept_at.should_not be_nil
          gone = left_at.should_not be_nil
          (shown * Burl::UI::App::HELD_PROBE_SECONDS).should be_close(5.0, 0.26)
          ((gone - shown) * Burl::UI::App::HELD_PROBE_SECONDS).should be_close(2.0, 0.26)
          app.queue_waiting?.should be_true
        end
      end
      File.exists?(Burl::WriteQueue.path_for(path)).should be_true
      wqcl_on_disk(path, kept).title.should eq("Kept")
    end
  end

  it "closes at once on Ctrl+Q again, keeping the changes for the next open" do
    wqcl_notebook do |_dir, path, kept, other|
      wqcl_window(path) do |app|
        wqcl_hold_lock(path) do
          wqcl_two_changes(app, kept, other)
          wqcl_quit(app)
          app.wqcl_frame!.should be_false
          app.wqcl_frame!.should be_false
          wqcl_quit(app)
          app.wqcl_frame!.should be_true
        end
      end
      File.exists?(Burl::WriteQueue.path_for(path)).should be_true
    end
  end

  # Predicted: the export kept beside them is run or named, never added, so
  # the kept line leaves it out (burl-coordinator, 2026-12-21).
  it "counts only the changes the next open adds in the kept line" do
    wqcl_notebook do |_dir, path, kept, other|
      wqcl_window(path) do |app|
        wqcl_hold_lock(path) do
          wqcl_two_changes(app, kept, other)
          Burl::WriteQueue.for(app.db.db).not_nil!.append!("action", "", nil, %({"action":"export-markdown","path":"book","absolute":false}))
          wqcl_quit(app)
          shown = [] of String
          40.times do
            left = app.wqcl_frame!
            shown << app.footer_save_state
            break if left
          end
          shown.should contain(WQCL_KEPT_TWO)
        end
      end
    end
  end

  # Predicted: with only an export waiting it closes at 5 s, no line up.
  it "closes at 5 s with no kept line when only actions wait" do
    wqcl_notebook do |_dir, path, _kept, _other|
      wqcl_window(path) do |app|
        wqcl_hold_lock(path) do
          app.wqcl_frame!
          Burl::WriteQueue.for(app.db.db).not_nil!.append!("action", "", nil, %({"action":"export-markdown","path":"book","absolute":false}))
          wqcl_quit(app)
          left_at = nil
          40.times do |i|
            left = app.wqcl_frame!
            app.footer_save_state.should_not contain("kept in")
            if left
              left_at = i
              break
            end
          end
          (left_at.should_not(be_nil) * Burl::UI::App::HELD_PROBE_SECONDS).should be_close(5.0, 0.26)
        end
      end
    end
  end

  it "counts a note's typing not yet saved when Ctrl+Q is pressed" do
    wqcl_notebook do |_dir, path, kept, other|
      wqcl_window(path) do |app|
        wqcl_hold_lock(path) do
          app.spec_select!(kept)
          wqcl_gesture(app) { app.spec_step("rename,type:Groceries,rename-commit") }
          app.spec_select!(other)
          # Typed, and still in the editor: no save has run.
          wqcl_gesture(app) { app.spec_step("edit-body,type:more ") }
          wqcl_quit(app)
          app.wqcl_frame!.should be_false
          app.footer_save_state.should eq(WQCL_CLOSING_TWO)
        end
      end
    end
  end

  it "closes on the first frame when nothing waits, as before" do
    wqcl_notebook do |_dir, path, kept, _other|
      wqcl_window(path) do |app|
        app.spec_select!(kept)
        wqcl_gesture(app) { app.spec_step("rename,type:Groceries,rename-commit") }
        app.queue_waiting?.should be_false
        wqcl_quit(app)
        app.wqcl_frame!.should be_true
      end
    end
  end

  it "takes the window's X as Ctrl+Q: the first starts the wait, a second closes at once" do
    wqcl_notebook do |_dir, path, kept, other|
      wqcl_window(path) do |app|
        wqcl_hold_lock(path) do
          wqcl_two_changes(app, kept, other)
          app.wqcl_frame!(close_pressed: true).should be_false
          app.footer_save_state.should eq(WQCL_CLOSING_TWO)
          app.wqcl_frame!.should be_false
          app.wqcl_frame!(close_pressed: true).should be_true
        end
      end
    end
  end

  it "closes at once on Ctrl+Q after the window's X started the wait" do
    wqcl_notebook do |_dir, path, kept, other|
      wqcl_window(path) do |app|
        wqcl_hold_lock(path) do
          wqcl_two_changes(app, kept, other)
          app.wqcl_frame!(close_pressed: true).should be_false
          wqcl_quit(app)
          app.wqcl_frame!.should be_true
        end
      end
    end
  end

  # Ctrl+Q runs the "quit" action without the File menu's own dispatch,
  # which is what gives the keys back to the tree after a row. The window
  # stays up while the close waits, so a mode left at `FileMenu` sent the
  # arrows to a menu no longer drawn.
  it "gives the keys back to the tree when Ctrl+Q closes an open File menu and the close waits" do
    wqcl_notebook do |_dir, path, kept, other|
      wqcl_window(path) do |app|
        wqcl_hold_lock(path) do
          wqcl_two_changes(app, kept, other)
          app.spec_step("file-menu")
          app.wqcl_mode.should eq(Burl::UI::App::Mode::FileMenu)
          app.wqcl_file_menu_open?.should be_true
          wqcl_gesture(app) { app.wqcl_ctrl_q! }
          app.wqcl_frame!.should be_false
          app.footer_save_state.should eq(WQCL_CLOSING_TWO)
          app.wqcl_file_menu_open?.should be_false
          app.wqcl_mode.should eq(Burl::UI::App::Mode::Tree)
        end
      end
    end
  end

  # Only the menu's mode is given up: a person still typing when the close
  # waits goes on typing.
  it "leaves the note's editor open when Ctrl+Q is pressed in it and the close waits" do
    wqcl_notebook do |_dir, path, kept, other|
      wqcl_window(path) do |app|
        wqcl_hold_lock(path) do
          wqcl_two_changes(app, kept, other)
          wqcl_gesture(app) { app.spec_step("edit-body") }
          wqcl_gesture(app) { app.wqcl_ctrl_q! }
          app.wqcl_frame!.should be_false
          app.wqcl_mode.should eq(Burl::UI::App::Mode::EditBody)
        end
      end
    end
  end

  it "reports the wait: how long, whether the changes landed, how many were kept, and a second key" do
    collected = [] of Burl::OTel::Span
    tracer = Burl::OTel::Tracer.new(->(span : Burl::OTel::Span) { collected << span; nil })
    Burl::Trace.with_tracer(tracer) do
      wqcl_notebook do |_dir, path, kept, other|
        wqcl_window(path) do |app|
          wqcl_hold_lock(path) do
            wqcl_two_changes(app, kept, other)
            wqcl_quit(app)
            4.times { app.wqcl_frame! }
            wqcl_quit(app)
            app.wqcl_frame!.should be_true
          end
        end
      end
    end
    span = collected.find! { |s| s.name == "burl.ui.queue_close" }
    span.attributes["burl.queue.close.waited_ms"].as(Float64).should be_close(1000.0, 1.0)
    span.attributes["burl.queue.close.landed"].should be_false
    span.attributes["burl.queue.close.kept"].should eq(2_i64)
    span.attributes["burl.queue.close.second_key"].should be_true
  end
end

describe "the next open after a close kept changes (plan 2623 slice 4, frame q4-3)" do
  it "adds them on its first frame, before that frame is drawn, and the file zone says so" do
    wqcl_notebook do |_dir, path, kept, other|
      wqcl_window(path) do |app|
        wqcl_hold_lock(path) do
          wqcl_two_changes(app, kept, other)
          wqcl_quit(app)
          app.wqcl_frame!.should be_false
          wqcl_quit(app)
          app.wqcl_frame!.should be_true
        end
      end
      wqcl_window(path) do |app|
        # Opened: nothing has landed yet, and no frame has run.
        app.queue_waiting?.should be_true
        app.wqcl_frame!.should be_false
        # The first frame's update landed them, before its draw.
        app.queue_waiting?.should be_false
        app.wqcl_note(kept).title.should eq("Groceries")
        app.wqcl_note(other).body.should contain("more")
        app.footer_file_details.should eq("n.burl - 2 changes from last time added")
        File.exists?(Burl::WriteQueue.path_for(path)).should be_false
        # For as long as the file zone's other passing lines last.
        Burl::UI::App::LINK_STATUS_FRAMES.times { app.wqcl_frame! }
        app.footer_file_details.should_not contain("from last time")
      end
    end
  end

  it "says so when they land later, if the lock is held at the open too" do
    wqcl_notebook do |_dir, path, kept, other|
      wqcl_window(path) do |app|
        wqcl_hold_lock(path) do
          wqcl_two_changes(app, kept, other)
          wqcl_quit(app)
          app.wqcl_frame!.should be_false
          wqcl_quit(app)
          app.wqcl_frame!.should be_true
        end
      end
      wqcl_window(path) do |app|
        wqcl_hold_lock(path) do
          3.times { app.wqcl_frame! }
          app.queue_waiting?.should be_true
          app.footer_file_details.should_not contain("from last time")
        end
        2.times { app.wqcl_frame! }
        app.queue_waiting?.should be_false
        app.wqcl_note(kept).title.should eq("Groceries")
        app.footer_file_details.should eq("n.burl - 2 changes from last time added")
      end
    end
  end

  it "says in the drain's span that the first landing after the open was unpaced, with how many entries and how long" do
    collected = [] of Burl::OTel::Span
    tracer = Burl::OTel::Tracer.new(->(span : Burl::OTel::Span) { collected << span; nil })
    wqcl_notebook do |_dir, path, kept, other|
      wqcl_window(path) do |app|
        wqcl_hold_lock(path) do
          wqcl_two_changes(app, kept, other)
          wqcl_quit(app)
          app.wqcl_frame!.should be_false
          wqcl_quit(app)
          app.wqcl_frame!.should be_true
        end
      end
      Burl::Trace.with_tracer(tracer) do
        wqcl_window(path) do |app|
          app.wqcl_frame!
          # A change of this session lands paced, as any other.
          wqcl_hold_lock(path) do
            app.spec_select!(kept)
            wqcl_gesture(app) { app.spec_step("rename,type:Errands,rename-commit") }
          end
          2.times { app.wqcl_frame! }
          app.wqcl_note(kept).title.should eq("Errands")
        end
      end
    end
    drains = collected.select { |span| span.name == "burl.ui.queue_drain" }
    first = drains.first
    first.attributes["burl.queue.unpaced"].should be_true
    first.attributes["burl.queue.entries"].as(Int64).should be >= 2
    first.attributes["burl.queue.land_ms"].as(Float64).should be >= 0.0
    drains.last.attributes["burl.queue.unpaced"].should be_false
  end

  it "adds them after burl was killed while it waited to close" do
    wqcl_notebook do |_dir, path, kept, other|
      wqcl_window(path, killed: true) do |app|
        wqcl_hold_lock(path) do
          wqcl_two_changes(app, kept, other)
          wqcl_quit(app)
          3.times { app.wqcl_frame!.should be_false }
        end
      end
      wqcl_window(path) do |app|
        app.wqcl_frame!
        app.wqcl_note(kept).title.should eq("Groceries")
        app.wqcl_note(other).body.should contain("more")
        app.footer_file_details.should eq("n.burl - 2 changes from last time added")
      end
    end
  end
end
