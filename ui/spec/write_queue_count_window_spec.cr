require "./spec_helper"
require "../src/burl_ui/*"

# The footer's count while changes wait for the lock (plan 2623 slice 3,
# REVIEW 2684 item 1, frames q2-1 to q2-4, approved as drawn): nothing for
# 2 s, then "2 changes waiting for burl-mcp" in the save zone, or "another
# program" when burl cannot name the holder, gone once the last change
# lands. Helpers are prefixed `wqcw_`, since every ui spec shares one
# binary.

class Burl::UI::App
  # One frame's worth of the queue: the clock moves a probe on, then the
  # drain runs, as `#update` runs it.
  def wqcw_probe! : Nil
    @elapsed += HELD_PROBE_SECONDS
    drain_queue!
  end

  # Who holds the lock, as the window will be told, instead of
  # `Burl::LockHolder.name_of`: a spec's holder is a connection in this
  # process, whose program name is the spec binary's.
  def wqcw_holder_is(name : String?) : Nil
    @queue_holder_lookup = ->(_path : String) { name.as(String?) }
  end

  # One frame's landing budget. `wqcw_window` lifts it, so a spec about
  # what a landing does holds on a loaded machine: under load the 8 ms
  # budget split one probe's landing in two, and s34 went red on it. The
  # pacing has a spec of its own, below, with a budget of zero.
  def wqcw_budget(budget : Time::Span) : Nil
    @queue_frame_budget = budget
  end

  # Another program archives note `id` while nothing holds the lock.
  def wqcw_archive_elsewhere!(path : String, id : Int64) : Nil
    other = Burl::Database.open(path)
    begin
      Burl::Archive.archive!(Burl::Notes.new(other.db), id)
    ensure
      other.close
    end
  end

  # Another program deletes note `id` while nothing holds the lock.
  def wqcw_delete_elsewhere!(path : String, id : Int64) : Nil
    other = Burl::Database.open(path)
    begin
      Burl::Deleted.trash!(Burl::Notes.new(other.db), id)
    ensure
      other.close
    end
  end

  # A note as the notebook has it.
  def wqcw_note(id : Int64) : Burl::Note
    @notes.find(id).not_nil!
  end
end

private def wqcw_hold_lock(path : String, &)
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
private def wqcw_frame(app : Burl::UI::App, &) : Nil
  Burl::WriteTransaction.with_busy_timeout(0) { yield }
rescue ex : Burl::Queued
  app.note_queued!(ex)
end

# A notebook with notes Kept and Other, opened writable in a window of its
# own, with the window's settings and recovered folder in a scratch
# directory. Yields the window, the path and the two ids.
private def wqcw_window(&)
  previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = File.join(dir, "recovered")
    path = File.join(dir, "n.burl")
    db = Burl::Database.create(path)
    begin
      notes = Burl::Notes.new(db.db)
      kept = notes.create(nil, "Kept", "first line", format: "markdown").id
      other = notes.create(nil, "Other", "second line", format: "markdown").id
      app = Burl::UI::App.new(notes, db)
      app.wqcw_budget(1.hour)
      yield app, path, kept, other
    ensure
      db.close
      previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
      previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
    end
  end
end

# Two changes, as the goldens make them: a rename of Kept and typing in
# Other, typed in more than one save.
private def wqcw_two_changes(app : Burl::UI::App, kept : Int64, other : Int64) : Nil
  app.spec_select!(kept)
  wqcw_frame(app) { app.spec_step("rename,type:Groceries,rename-commit") }
  app.spec_select!(other)
  wqcw_frame(app) { app.spec_step("edit-body,type:more ,escape") }
  wqcw_frame(app) { app.spec_step("edit-body,type:and more ,escape") }
end

describe "the footer while changes wait for the lock (plan 2623 slice 3)" do
  it "says nothing for 2 s, then counts the changes and names the holder, and goes once they land" do
    wqcw_window do |app, path, kept, other|
      app.wqcw_holder_is("burl-mcp")
      wqcw_hold_lock(path) do
        wqcw_two_changes(app, kept, other)
        app.queue_waiting?.should be_true
        7.times { app.wqcw_probe! }
        # 1.75 s: q2-1, the save zone reads as for any edit.
        app.footer_save_state.should_not contain("waiting for")
        app.wqcw_probe!
        # 2 s: q2-2. Typing in Other counts once, over two saves.
        app.footer_save_state.should eq("2 changes waiting for burl-mcp")
        3.times { app.wqcw_probe! }
        app.footer_save_state.should eq("2 changes waiting for burl-mcp")
      end
      # q2-4: the lock is free, one probe lands both, and the line goes.
      app.wqcw_probe!
      app.queue_waiting?.should be_false
      # Both changes landed: the rename, and the typing, whole.
      app.wqcw_note(kept).title.should eq("Groceries")
      body = app.wqcw_note(other).body
      body.should contain("and more")
      body.scan("more").size.should eq(2)
      app.footer_save_state.should_not contain("waiting for")
    end
  end

  it "says another program when burl cannot name the holder" do
    wqcw_window do |app, path, kept, other|
      app.wqcw_holder_is(nil)
      wqcw_hold_lock(path) do
        wqcw_two_changes(app, kept, other)
        8.times { app.wqcw_probe! }
        app.footer_save_state.should eq("2 changes waiting for another program")
      end
    end
  end

  # The window's own lookup, unstubbed, in a process burl does not know
  # (this spec's): another program, read from the real lock list where
  # there is one, and never an error where there is not.
  it "says another program for a holder burl does not know, with the window's own lookup" do
    wqcw_window do |app, path, kept, other|
      wqcw_hold_lock(path) do
        wqcw_two_changes(app, kept, other)
        8.times { app.wqcw_probe! }
        app.footer_save_state.should eq("2 changes waiting for another program")
      end
    end
  end

  it "counts from the first change that waits, not from when the window opened" do
    wqcw_window do |app, path, kept, other|
      app.wqcw_holder_is("burl-mcp")
      # Time passes with nothing waiting: it starts no count.
      12.times { app.wqcw_probe! }
      wqcw_hold_lock(path) do
        wqcw_two_changes(app, kept, other)
        app.wqcw_probe!
        app.footer_save_state.should_not contain("waiting for")
      end
    end
  end
end

# The frame's budget (ADR-0074 section 3) paces a landing over several
# probes, which is what a loaded machine sees with the real 8 ms. With a
# budget of zero each probe lands one batch: the count goes down as they
# land, the span says the queue did not empty, and later probes land the
# rest without losing either change.
describe "the footer while a landing is split over several probes (plan 2623 slice 3)" do
  it "counts what still waits after a partial landing, and lands the rest on later probes" do
    collected = [] of Burl::OTel::Span
    tracer = Burl::OTel::Tracer.new(->(span : Burl::OTel::Span) { collected << span; nil })
    Burl::Trace.with_tracer(tracer) do
      wqcw_window do |app, path, kept, other|
        app.wqcw_holder_is("burl-mcp")
        wqcw_hold_lock(path) do
          wqcw_two_changes(app, kept, other)
          8.times { app.wqcw_probe! }
        end
        app.wqcw_budget(Time::Span.zero)
        app.wqcw_probe!
        # The rename landed; Other's typing waits for the next probe.
        app.queue_waiting?.should be_true
        app.wqcw_note(kept).title.should eq("Groceries")
        app.footer_save_state.should eq("1 change waiting for burl-mcp")
        first = collected.reverse_each.find! { |span| span.name == "burl.ui.queue_drain" }
        first.attributes["burl.queue.emptied"].should be_false
        first.attributes["burl.queue.landed"].should eq(1_i64)
        6.times { app.wqcw_probe! if app.queue_waiting? }
        app.queue_waiting?.should be_false
        app.wqcw_note(other).body.scan("more").size.should eq(2)
        app.footer_save_state.should_not contain("waiting for")
      end
    end
    last = collected.reverse_each.find! { |span| span.name == "burl.ui.queue_drain" }
    last.attributes["burl.queue.emptied"].should be_true
  end
end

# The drain's decision span (Work guidance): one per landing, with what
# the hand-set numbers were set against. Predicted: a drain the lock
# refuses ends in error and says the count was showing; the one after the
# lock frees lands both and empties the queue.
describe "the queue drain's span (plan 2623 slice 3)" do
  it "reports each landing: what waited, for how long, whether the count showed, and what landed" do
    collected = [] of Burl::OTel::Span
    tracer = Burl::OTel::Tracer.new(->(span : Burl::OTel::Span) { collected << span; nil })
    Burl::Trace.with_tracer(tracer) do
      wqcw_window do |app, path, kept, other|
        app.wqcw_holder_is("burl-mcp")
        wqcw_hold_lock(path) do
          wqcw_two_changes(app, kept, other)
          8.times { app.wqcw_probe! }
        end
        app.wqcw_probe!
      end
    end
    drains = collected.select { |span| span.name == "burl.ui.queue_drain" }
    drains.size.should be >= 2
    refused, landed = drains[-2], drains[-1]
    refused.status_code.should eq(Burl::OTel::StatusCode::Error)
    refused.attributes["burl.queue.changes"].should eq(2_i64)
    refused.attributes["burl.queue.count_shown"].should be_true
    refused.attributes["burl.queue.holder"].should eq("burl-mcp")
    # `landed` counts changes as the footer does (`#changes_waiting`): the
    # rename and Other's typing are two, whatever entries carried them.
    # Slice 3 reported entries applied, which read 1 here and undercounted
    # (REVIEW 2754's unit, burl-coordinator).
    landed.attributes["burl.queue.landed"].should eq(2_i64)
    landed.attributes["burl.queue.set_aside"].should eq(0_i64)
    landed.attributes["burl.queue.emptied"].should be_true
    (landed.attributes["burl.queue.waited_s"].as(Float64) >= 2.0).should be_true
  end
end

# A change set aside left the queue but did not land: the span counts it
# apart, so `landed` never claims it. Predicted: Other renamed, and a new
# note made under Kept, which the other program archives meanwhile; the
# rename lands, and the new note, which an archived note does not take,
# is set aside. (A move into an archived note is no longer set aside but
# not made: REVIEW 2768, below.)
describe "the queue drain's span, when a change is set aside" do
  it "counts the change set aside apart from the ones that landed" do
    collected = [] of Burl::OTel::Span
    tracer = Burl::OTel::Tracer.new(->(span : Burl::OTel::Span) { collected << span; nil })
    Burl::Trace.with_tracer(tracer) do
      wqcw_window do |app, path, kept, other|
        wqcw_hold_lock(path) do
          app.spec_select!(other)
          wqcw_frame(app) { app.spec_step("rename,type:Shopping,rename-commit") }
          app.spec_select!(kept)
          wqcw_frame(app) { app.spec_step("create-child,escape") }
          app.wqcw_probe!
        end
        app.wqcw_archive_elsewhere!(path, kept)
        app.wqcw_probe!
        app.wqcw_note(other).title.should eq("Shopping")
      end
    end
    drain = collected.reverse_each.find! { |span| span.name == "burl.ui.queue_drain" }
    drain.attributes["burl.queue.landed"].should eq(1_i64)
    drain.attributes["burl.queue.set_aside"].should eq(1_i64)
  end
end

# A waiting move the notebook does not take is not made, and the save
# zone says why until the next change (plan 2623, REVIEW 2768, Paul's
# answers: items 1 and 2 as drawn). Other is indented under Kept while the
# lock is held, and the other program changes Kept meanwhile.
describe "the footer when a waiting move does not land (REVIEW 2768)" do
  # Frame w4-parent-archived: no longer set aside, so nothing goes to the
  # recovered folder.
  it "says the note was not moved because its new parent was archived, and keeps nothing aside" do
    collected = [] of Burl::OTel::Span
    tracer = Burl::OTel::Tracer.new(->(span : Burl::OTel::Span) { collected << span; nil })
    Burl::Trace.with_tracer(tracer) do
      wqcw_window do |app, path, kept, other|
        wqcw_hold_lock(path) do
          app.spec_select!(other)
          wqcw_frame(app) { app.spec_step("indent") }
          app.wqcw_probe!
        end
        app.wqcw_archive_elsewhere!(path, kept)
        app.wqcw_probe!
        app.queue_waiting?.should be_false
        app.footer_save_state.should eq("Other was not moved: Kept was archived meanwhile")
        app.wqcw_note(other).parent_id.should be_nil
        Dir.exists?(ENV[Burl::UI::Recovered::DIR_ENV]).should be_false
        # Until the next change: typing leaves the body unsaved, and the
        # next frame's drain clears the line, as it does q7-2's.
        app.spec_select!(other)
        wqcw_frame(app) { app.spec_step("edit-body,type: more") }
        app.wqcw_probe!
        app.footer_save_state.should_not contain("was not moved")
      end
    end
    # The span counts it apart: not landed, and not set aside.
    drain = collected.reverse_each.find! { |span| span.name == "burl.ui.queue_drain" && span.attributes["burl.queue.not_moved"]? }
    drain.attributes["burl.queue.not_moved"].should eq(1_i64)
    drain.attributes["burl.queue.landed"].should eq(0_i64)
    drain.attributes["burl.queue.set_aside"].should eq(0_i64)
  end

  # The real window's order (burl-coordinator, 2026-12-21): typing spans
  # frames, so a drain runs between the typing and the Escape that saves
  # it. Type-then-Escape is a change, and the line is gone after it.
  it "clears the line when a person types and then presses Escape" do
    wqcw_window do |app, path, kept, other|
      wqcw_hold_lock(path) do
        app.spec_select!(other)
        wqcw_frame(app) { app.spec_step("indent") }
        app.wqcw_probe!
      end
      app.wqcw_archive_elsewhere!(path, kept)
      app.wqcw_probe!
      app.footer_save_state.should eq("Other was not moved: Kept was archived meanwhile")
      app.spec_select!(other)
      wqcw_frame(app) { app.spec_step("edit-body,type: more") }
      app.wqcw_probe!
      wqcw_frame(app) { app.spec_step("escape") }
      app.footer_save_state.should_not contain("was not moved")
      app.wqcw_note(other).body.should contain("more")
    end
  end

  # Item 2, frame w3b-parent-deleted-not-moved: where the notebook has it,
  # not the top of the tree.
  it "says the note was not moved because its new parent was deleted, and leaves it where it was" do
    wqcw_window do |app, path, kept, other|
      wqcw_hold_lock(path) do
        app.spec_select!(other)
        wqcw_frame(app) { app.spec_step("indent") }
        app.wqcw_probe!
      end
      app.wqcw_delete_elsewhere!(path, kept)
      app.wqcw_probe!
      app.footer_save_state.should eq("Other was not moved: Kept was deleted meanwhile")
      app.wqcw_note(other).parent_id.should be_nil
    end
  end
end

# Why a waiting move was not made, as the backend says it.
alias WqcwWhy = Burl::WriteQueue::NotMoved::Why

describe "Burl::UI::Footer.not_moved" do
  it "says why one note was not moved, for each reason" do
    line = ->(nm : Burl::WriteQueue::NotMoved) { Burl::UI::Footer.not_moved([nm]) }
    line.call(Burl::WriteQueue::NotMoved.new("n", WqcwWhy::Archived, title: "Second root note"))
      .should eq("Second root note was not moved: it was archived meanwhile")
    line.call(Burl::WriteQueue::NotMoved.new("n", WqcwWhy::Deleted, title: "Second root note"))
      .should eq("Second root note was not moved: it was deleted meanwhile")
    line.call(Burl::WriteQueue::NotMoved.new("n", WqcwWhy::Gone, title: "Second root note"))
      .should eq("Second root note was not moved: it is gone")
    line.call(Burl::WriteQueue::NotMoved.new("n", WqcwWhy::ParentArchived, "p", "Second root note", "Welcome"))
      .should eq("Second root note was not moved: Welcome was archived meanwhile")
    line.call(Burl::WriteQueue::NotMoved.new("n", WqcwWhy::ParentDeleted, "p", "A nested note", "Second root note"))
      .should eq("A nested note was not moved: Second root note was deleted meanwhile")
    line.call(Burl::WriteQueue::NotMoved.new("n", WqcwWhy::ParentGone, "p", "A nested note", "Second root note"))
      .should eq("A nested note was not moved: Second root note is gone")
    line.call(Burl::WriteQueue::NotMoved.new("n", WqcwWhy::ParentUnder, "p", "Examples", "Welcome"))
      .should eq("Examples was not moved: Welcome is now under it")
  end

  # A window reopened after a crash never saw the titles of notes gone
  # before it landed.
  it "says a note, or the note it was moved under, when a title is not known" do
    Burl::UI::Footer.not_moved([Burl::WriteQueue::NotMoved.new("n", WqcwWhy::Gone)])
      .should eq("A note was not moved: it is gone")
    Burl::UI::Footer.not_moved([Burl::WriteQueue::NotMoved.new("n", WqcwWhy::ParentGone, "p", "Other")])
      .should eq("Other was not moved: the note it was moved under is gone")
  end

  # Item 1: several in one landing, one counted line.
  it "counts several in one line" do
    moves = %w[a b c].map { |sid| Burl::WriteQueue::NotMoved.new(sid, WqcwWhy::Archived, title: sid) }
    Burl::UI::Footer.not_moved(moves).should eq("3 moves did not land: the notes changed meanwhile")
  end
end

describe "Burl::UI::Footer.changes_waiting" do
  it "counts one change or several, and names the holder or another program" do
    Burl::UI::Footer.changes_waiting(2, "burl-mcp").should eq("2 changes waiting for burl-mcp")
    Burl::UI::Footer.changes_waiting(1, "the router").should eq("1 change waiting for the router")
    Burl::UI::Footer.changes_waiting(3, nil).should eq("3 changes waiting for another program")
  end
end
