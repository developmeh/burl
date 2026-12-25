require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"
require "./support/due_frames"

# The due-check while changes wait for the write lock, or another process
# holds it (plan 2623 slice 5b, R7): it waits, says nothing, puts none of a
# run's steps in the queue, and runs once when the lock frees. The backend
# half is `backend/spec/recipe_schedule_lock_spec.cr`.

class Burl::Recipe::Schedule::TableRunLog
  # How many claims were tried, those refused included.
  class_property rdue_claims_tried = 0

  # Called after a claim, where another process could take the lock.
  class_property rdue_after_claim : Proc(Nil)? = nil

  def claim!(recipe_stable_id : String, scheduled_for : String, device : String,
             ran_at : String, recipe_hash : String) : Bool
    TableRunLog.rdue_claims_tried += 1
    previous_def.tap { TableRunLog.rdue_after_claim.try(&.call) }
  end
end

class Burl::Recipe::Run::VerbsHost
  # Called after each step a run has written, the step's write closed.
  class_property rdue_after_step : Proc(Nil)? = nil

  def run(verb : String, args : JSON::Any) : BurlRecipe::Done
    previous_def.tap { VerbsHost.rdue_after_step.try(&.call) }
  end
end

class Burl::UI::App
  @rdue_now : Time? = nil

  # The due-check's clock, pinned by `rdue_at` for one app.
  def schedule_now : Time
    @rdue_now || previous_def
  end

  def rdue_at(now : Time) : Nil
    @rdue_now = now
  end

  # What one frame may spend landing, past what a slow machine needs unless
  # an example says zero, which lands one change a probe.
  def rdue_budget(budget : Time::Span) : Nil
    @queue_frame_budget = budget
  end

  # The part of a frame this is about, past the probes' cadence: the drain,
  # then the due-check, as `#update_in_frame` orders them.
  def rdue_frame! : Nil
    @elapsed += HELD_PROBE_SECONDS
    @frame += 1
    Burl::WriteTransaction.with_busy_timeout(0) do
      drain_queue!
      due_frames!
    end
  end

  # Opens the recipe, and answers its bar's schedule words and its history.
  def rdue_shown(recipe : Int64) : {String?, Array(String)}
    @tree.select_item(recipe)
    reload_body_from_tree!
    {recipe_schedule_status, recipe_history_rows.map { |row| "#{row.outcome}, #{row.note}" }}
  end

  # The changes not landed yet: the file keeps landed ones until it is empty.
  def rdue_changes_waiting : Int32
    @write_queue.try(&.changes_waiting) || 0
  end

  def rdue_said : String?
    @link_status
  end
end

private RDUE_NOW   = Time.utc(2099, 1, 5, 7, 1)
private RDUE_STEPS = %(  Make markdown note "First" under [[Lists]]\n  Make markdown note "Second" under [[Lists]])

private record RdueWindow, app : Burl::UI::App, path : String, db : Burl::Database, recipe : String, lock : DB::Connection do
  def hold : Nil
    lock.exec "BEGIN IMMEDIATE"
  end

  def free : Nil
    lock.exec "ROLLBACK"
  end

  # The kinds of the entries that wait.
  def queued : Array(String)
    file = Burl::WriteQueue.path_for(path)
    File.exists?(file) ? Burl::WriteQueue.read(file).lines.map(&.kind) : [] of String
  end

  def made : Array(String)
    db.db.query_all("SELECT title FROM notes WHERE title IN ('First', 'Second') ORDER BY title", as: String)
  end

  # Which of `titles` the notebook has now, in order.
  def has(*titles : String) : Array(String)
    titles.to_a.select { |title| db.db.query_one("SELECT COUNT(*) FROM notes WHERE title = ?", title, as: Int64) > 0 }
  end

  # What the recipe's bar and history say.
  def shown : {String?, Array(String)}
    app.rdue_shown(db.db.query_one("SELECT id FROM notes WHERE stable_id = ?", recipe, as: Int64))
  end

  # Each record's outcome, and how many changes it says were written.
  def records : Array({String, Int32?})
    Burl::Recipe::Schedule::TableRunLog.new(db.db).list(recipe).map do |row|
      {row.outcome, JSON.parse(row.detail)["written"]?.try(&.as_i)}
    end
  end

  # A rename that waits for the lock: of the note Kept, or of `title`.
  def rename_kept!(title : String = "Kept", to : String = "Groceries") : Nil
    app.spec_select!(db.db.query_one("SELECT id FROM notes WHERE title = ?", title, as: Int64))
    begin
      Burl::WriteTransaction.with_busy_timeout(0) { app.spec_step("rename,type:#{to},rename-commit") }
    rescue ex : Burl::Queued
      app.note_queued!(ex)
    end
    app.queue_waiting?.should be_true
  end
end

# A window at 07:01 on a notebook whose accepted recipe is due at 07:00, and
# a second connection to take the write lock with.
private def rdue_window(&)
  previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = File.join(dir, "recovered")
    path = File.join(dir, "n.burl")
    db = Burl::Database.create(path)
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Lists")
    notes.create(nil, "Kept")
    notes.create(nil, "Plans")
    recipe = notes.create(nil, "Weekly lists", "Recipe: Weekly lists\n  Schedule: every day at 07:00\n" + RDUE_STEPS, format: "recipe")
    Burl::Recipe::Acceptance.new(db.db, notes).accept!(recipe.id)
    db.save
    app = Burl::UI::App.new(notes, db)
    begin
      app.rdue_budget(1.hour)
      Burl::Recipe::Schedule::TableRunLog.rdue_claims_tried = 0
      app.rdue_at(RDUE_NOW)
      DB.open("sqlite3://#{URI.encode_path(path)}") do |other|
        other.using_connection { |lock| yield RdueWindow.new(app, path, db, recipe.stable_id, lock) }
      end
    ensure
      Burl::Recipe::Schedule::TableRunLog.rdue_after_claim = nil
      Burl::Recipe::Run::VerbsHost.rdue_after_step = nil
      app.close_database!
    end
  ensure
    previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
    previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
  end
end

describe "a recipe that falls due while the write lock is held (plan 2623, 5b R7)" do
  it "runs at once with no lock held, and says so" do
    rdue_window do |win|
      win.app.rdue_frame!
      win.made.should eq(["First", "Second"])
      win.records.should eq([{"ran", 2}])
      win.app.rdue_said.should eq("Ran Weekly lists (07:00)")
    end
  end

  # Predicted: refused at the claim, said nowhere, and run by the next
  # probe in the same minute, not a minute on.
  it "waits without a word, and runs in the same minute once the lock frees" do
    rdue_window do |win|
      win.hold
      2.times { win.app.rdue_frame! }
      win.app.rdue_said.should be_nil
      win.records.should be_empty
      win.queued.should be_empty
      win.free
      win.app.rdue_frame!
      win.made.should eq(["First", "Second"])
      win.records.should eq([{"ran", 2}])
    end
  end

  # Predicted: no error leaves the frame, where `QueueAhead` used to, and
  # the run comes after the rename has landed.
  it "waits while a change waits, and runs once it has landed" do
    rdue_window do |win|
      win.hold
      win.rename_kept!
      2.times { win.app.rdue_frame! }
      win.app.rdue_said.should be_nil
      win.queued.should eq(["rename"])
      win.records.should be_empty
      win.free
      2.times { win.app.rdue_frame! }
      win.queued.should be_empty
      win.made.should eq(["First", "Second"])
      win.records.should eq([{"ran", 2}])
    end
  end

  # The run finds what the person changed, all of it. With no time in a
  # frame for more than one landing, the lock is free for a whole probe
  # while the second rename still waits, and the run must not start then.
  # Two things hold the run there: the window does not look at what is due,
  # and `WriteTransaction.open` refuses a write while changes wait. This
  # fails with both gone.
  it "starts after every waiting change has landed, and finds what they changed" do
    rdue_window do |win|
      found = [] of String
      Burl::Recipe::Schedule::TableRunLog.rdue_after_claim = -> { found = win.has("Groceries", "Trips"); nil }
      win.hold
      win.rename_kept!
      win.rename_kept!("Plans", to: "Trips")
      win.app.rdue_frame!
      win.app.rdue_budget(Time::Span.zero)
      win.free
      win.app.rdue_frame!
      win.app.rdue_changes_waiting.should eq(1)
      win.has("Groceries", "Trips").should eq(["Groceries"])
      win.records.should be_empty
      win.app.rdue_frame!
      win.queued.should be_empty
      found.should eq(["Groceries", "Trips"])
      win.records.should eq([{"ran", 2}])
    end
  end

  # Looking at what is due reads every note, so the window does not, on any
  # frame while a change waits. `WriteTransaction.open` would refuse the
  # claim, and nothing would show it but the time each frame took.
  it "does not look at what is due while a change waits" do
    rdue_window do |win|
      win.hold
      win.rename_kept!
      3.times { win.app.rdue_frame! }
      Burl::Recipe::Schedule::TableRunLog.rdue_claims_tried.should eq(0)
      win.free
      2.times { win.app.rdue_frame! }
      Burl::Recipe::Schedule::TableRunLog.rdue_claims_tried.should eq(1)
      win.records.should eq([{"ran", 2}])
    end
  end

  # Predicted: the first step is refused and not queued, the occurrence is
  # held, and once the lock frees both steps write, once, recorded as 2.
  it "finishes a run whose lock was taken after its claim" do
    rdue_window do |win|
      Burl::Recipe::Schedule::TableRunLog.rdue_after_claim = -> { win.hold }
      2.times { win.app.rdue_frame! }
      Burl::Recipe::Schedule::TableRunLog.rdue_after_claim = nil
      win.queued.should be_empty
      win.made.should be_empty
      win.app.rdue_said.should be_nil
      win.free
      2.times { win.app.rdue_frame! }
      win.made.should eq(["First", "Second"])
      win.records.should eq([{"ran", 2}])
      win.app.rdue_said.should eq("Ran Weekly lists (07:00)")
    end
  end

  # Predicted: the first step is written and counted, the second is refused
  # and is not in the queue, and once the lock frees it alone is written.
  # Two things keep it out of the queue: a step writes inside a write the
  # run opened (`VerbsHost#run`), and `WriteQueue#refusing`. This fails with
  # both gone.
  it "stops between two steps when the lock is taken there, and goes on from the second" do
    rdue_window do |win|
      Burl::Recipe::Run::VerbsHost.rdue_after_step = -> do
        Burl::Recipe::Run::VerbsHost.rdue_after_step = nil
        win.hold
      end
      2.times { win.app.rdue_frame! }
      win.queued.should be_empty
      win.made.should eq(["First"])
      win.records.should eq([{"failed", 1}])
      win.app.rdue_said.should be_nil
      win.free
      2.times { win.app.rdue_frame! }
      win.queued.should be_empty
      win.made.should eq(["First", "Second"])
      win.records.should eq([{"ran", 2}])
    end
  end

  # A verb can write in a window of its own, as Clear all does, outside the
  # one a step is given. No verb writes a note so today; one that did would
  # be refused under the lock like any step, and not queued as a person's
  # change is. Here the hook writes in its place, inside the run.
  it "refuses a note a run writes outside a step's own write, and does not queue it" do
    rdue_window do |win|
      refused = nil
      Burl::Recipe::Schedule::TableRunLog.rdue_after_claim = -> do
        win.hold
        begin
          Burl::Notes.new(win.db.db).create(nil, "Outside")
        rescue ex : SQLite3::Exception
          refused = ex.class
        end
        nil
      end
      win.app.rdue_frame!
      Burl::Recipe::Schedule::TableRunLog.rdue_after_claim = nil
      refused.should eq(Burl::WriteRefused)
      win.queued.should be_empty
      win.free
      2.times { win.app.rdue_frame! }
      win.made.should eq(["First", "Second"])
      win.records.should eq([{"ran", 2}])
    end
  end

  # Predicted: with nothing written yet, the bar and history read as they
  # do before the run, and not "failed"; then as it ran. A claim that is
  # not this window's own reads as it always has.
  it "reads as not run yet while it waits with nothing written" do
    rdue_window do |win|
      before = win.shown
      before.should eq({"due 07:00 - not run yet", [] of String})
      Burl::Recipe::Schedule::TableRunLog.rdue_after_claim = -> { win.hold }
      2.times { win.app.rdue_frame! }
      Burl::Recipe::Schedule::TableRunLog.rdue_after_claim = nil
      win.records.should eq([{"failed", 0}])
      win.shown.should eq(before)
      win.free
      2.times { win.app.rdue_frame! }
      win.shown[1].should eq(["ran 07:01, wrote 2 changes"])
    end
  end

  it "reads another program's claim as it did" do
    rdue_window do |win|
      Burl::Recipe::Schedule::TableRunLog.new(win.db.db).claim!(win.recipe, "2099-01-05T07:00", Burl::DeviceId.current, "2099-01-05T07:00", "ab" * 32).should be_true
      win.shown.should eq({"failed 07:00 - see history", ["failed, nothing written"]})
    end
  end

  # Predicted: every refusal `WriteQueue.lock?` names is waited out, not
  # only the held lock's own.
  it "waits without a word on a refusal that is the queue's" do
    rdue_window do |win|
      refused = 0
      Burl::Recipe::Schedule::TableRunLog.rdue_after_claim = -> { refused += 1; raise Burl::QueueAhead.new }
      win.app.rdue_frame!
      refused.should eq(1)
      win.app.rdue_said.should be_nil
    end
  end
end
