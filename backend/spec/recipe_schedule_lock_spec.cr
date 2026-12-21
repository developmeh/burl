require "./spec_helper"

# A scheduled run and another process's write lock (plan 2623 slice 5b,
# R7): a run the lock stops part way is finished from the step it stopped
# at, each step writes once, and the record counts what was written.

# A log that hands over after it claims an occurrence, as another process
# could take the lock there.
private class LockingLog < Burl::Recipe::Schedule::TableRunLog
  property after_claim : Proc(Nil)? = nil

  def claim!(recipe_stable_id : String, scheduled_for : String, device : String,
             ran_at : String, recipe_hash : String) : Bool
    super.tap { @after_claim.try(&.call) }
  end
end

# An acceptance that hands over when it is asked, which a run being
# finished asks first.
private class AskedAcceptance < Burl::Recipe::Acceptance
  property when_asked : Proc(Nil)? = nil

  def accepted?(note_id : Int64) : Bool
    @when_asked.try(&.call)
    super
  end
end

private RSL_NOW   = Time.utc(2099, 1, 5, 7, 1)
private RSL_STEPS = %(  Make markdown note "First" under [[Lists]]\n  Make markdown note "Second" under [[Lists]])

private record Fixture, db : Burl::Database, notes : Burl::Notes, recipe : Burl::Note,
  acceptance : AskedAcceptance, log : LockingLog, lock : DB::Connection do
  def run(pass : Burl::Recipe::Schedule::Pass? = nil, now : Time = RSL_NOW) : Array(Burl::Recipe::Schedule::Done)
    Burl::WriteTransaction.with_busy_timeout(0) do
      Burl::Recipe::TodoSchedule.run_all!(notes, acceptance, log, now, "device-a", pass)
    end
  end

  def hold : Nil
    lock.exec "BEGIN IMMEDIATE"
  end

  def free : Nil
    lock.exec "ROLLBACK"
  end

  def made : Array(String)
    db.db.query_all("SELECT title FROM notes WHERE title IN ('First', 'Second') ORDER BY title", as: String)
  end

  def records : Array({String, Int32?, String?})
    log.list(recipe.stable_id).map do |row|
      detail = JSON.parse(row.detail)
      {row.outcome, detail["written"]?.try(&.as_i), detail["reason"]?.try(&.as_s?)}
    end
  end
end

# A notebook file with an accepted recipe due every day at 07:00, and a
# second connection to take the write lock with.
private def with_due(head : String = "  Schedule: every day at 07:00\n", &)
  dir = File.tempname("burl-schedule-lock")
  Dir.mkdir_p(dir)
  begin
    path = File.join(dir, "n.burl")
    db = Burl::Database.create(path)
    begin
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Lists")
      recipe = notes.create(nil, "Weekly", "Recipe: Weekly\n" + head + RSL_STEPS, format: "recipe")
      acceptance = AskedAcceptance.new(db.db, notes, "device-a")
      acceptance.accept!(recipe.id)
      DB.open("sqlite3://#{URI.encode_path(path)}") do |other|
        other.using_connection do |lock|
          yield Fixture.new(db, notes, recipe, acceptance, LockingLog.new(db.db), lock)
        end
      end
    ensure
      db.close
    end
  ensure
    FileUtils.rm_rf(dir)
  end
end

describe "a scheduled run whose write lock is taken after its claim" do
  # Predicted: the refusal leaves with the run kept and nothing written. The
  # next call, a minute on, writes both notes and records 2 written for the
  # 07:00 occurrence, once.
  it "is finished by the next call with the same pass, each step once" do
    with_due do |due|
      pass = Burl::Recipe::Schedule::Pass.new
      due.log.after_claim = -> { due.hold }
      expect_raises(Burl::WriteRefused) { due.run(pass) }
      due.made.should be_empty
      due.log.after_claim = nil
      due.free
      due.run(pass, RSL_NOW + 1.minute).map { |d| {d.scheduled_for, d.outcome, d.written} }.should eq([{"2099-01-05T07:00", "ran", 2}])
      due.made.should eq(["First", "Second"])
      due.records.should eq([{"ran", 2, nil}])
      due.run(pass, RSL_NOW + 2.minutes).should be_empty
      due.made.should eq(["First", "Second"])
    end
  end

  # Predicted: the timer and `recipes run-due` pass none, so the call itself
  # goes back to the run, and answers it as run.
  it "is finished inside the call when no pass is given" do
    with_due do |due|
      due.log.after_claim = -> do
        due.hold
        due.acceptance.when_asked = -> { due.acceptance.when_asked = nil; due.free }
      end
      due.run.map { |d| {d.outcome, d.written} }.should eq([{"ran", 2}])
      due.records.should eq([{"ran", 2, nil}])
    end
  end

  # Predicted: edited while it waited, it does not go on, as a paused run
  # by hand does not. Nothing was written, and the record says so.
  it "does not go on when the recipe was edited while it waited" do
    with_due do |due|
      pass = Burl::Recipe::Schedule::Pass.new
      due.log.after_claim = -> { due.hold }
      expect_raises(Burl::WriteRefused) { due.run(pass) }
      due.log.after_claim = nil
      due.free
      due.notes.set_body(due.recipe.id, "Recipe: Weekly\n  Schedule: every day at 07:00\n  Archive [[Lists]]")
      due.run(pass).map { |d| {d.outcome, d.written, d.reason} }.should eq([{"failed", 0, "stopped part way"}])
      due.made.should be_empty
      due.records.should eq([{"failed", 0, "stopped part way"}])
    end
  end

  # Predicted: a lock held before the claim refuses the call, and no
  # occurrence is recorded.
  it "claims nothing when the lock is held first" do
    with_due do |due|
      pass = Burl::Recipe::Schedule::Pass.new
      due.hold
      expect_raises(Burl::WriteRefused) { due.run(pass) }
      pass.started.should be_nil
      due.free
      due.records.should be_empty
      due.run(pass).map(&.outcome).should eq(["ran"])
    end
  end
end

describe "a todo.txt line that runs a recipe, and the write lock" do
  # Predicted: the run is finished by the second call, which then ticks the
  # line and writes next week's, once each.
  it "ticks its line and writes the next once the run is finished" do
    with_due(head: "") do |due|
      todo = due.notes.create(nil, "Chores", "[[Weekly]] due:2099-01-05 rec:+7d", format: "todotxt")
      pass = Burl::Recipe::Schedule::Pass.new
      due.log.after_claim = -> { due.hold }
      expect_raises(Burl::WriteRefused) { due.run(pass) }
      due.log.after_claim = nil
      due.free
      2.times { due.run(pass) }
      due.made.should eq(["First", "Second"])
      lines = due.notes.find(todo.id).not_nil!.body.split('\n').reject(&.empty?)
      lines.count(&.starts_with?("x ")).should eq(1)
      lines.count(&.includes?("due:2099-01-12")).should eq(1)
      lines.size.should eq(2)
    end
  end

  # Predicted: the tick and the next line are one write, so no lock can
  # come between them. With the run already recorded, a call begins one.
  it "ticks its line and writes the next in one write" do
    with_due(head: "") do |due|
      due.notes.create(nil, "Chores", "[[Weekly]] due:2099-01-05 rec:+7d", format: "todotxt")
      due.log.claim!(due.recipe.stable_id, "2099-01-05T00:00", "device-b", "2099-01-05T07:00", "").should be_true
      before = Burl::WriteTransaction.windows_begun
      due.run
      (Burl::WriteTransaction.windows_begun - before).should eq(1)
      due.db.db.query_one("SELECT body FROM notes WHERE title = 'Chores'", as: String).should contain("due:2099-01-12")
    end
  end
end
