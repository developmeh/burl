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

  def accepted_as_read?(note : Burl::Note, hash : String, vocabulary : Burl::Recipe::Vocabulary, verbs : Hash(Int64, Burl::Note)) : Bool
    @when_asked.try(&.call)
    super
  end
end

# A notebook that hands over around each step: before its write, and once it
# has landed.
private class SteppedNotes < Burl::Notes
  property after_step : Proc(Nil)? = nil
  # Before a window begins, where another process could take the lock.
  property before_step : Proc(Nil)? = nil

  @writes = 0

  # A step's own write may be inside the one that counts it, as Make note's
  # is: only the outer one is the step's.
  def atomically(&)
    @before_step.try(&.call) if @writes.zero?
    @writes += 1
    begin
      result = super { |conn| yield conn }
    ensure
      @writes -= 1
    end
    @after_step.try(&.call) if @writes.zero?
    result
  end
end

private RSL_NOW   = Time.utc(2099, 1, 5, 7, 1)
private RSL_STEPS = %(  Make markdown note "First" under [[Lists]]\n  Make markdown note "Second" under [[Lists]])

# A verb note of two steps, and one that archives each note of a list.
private RSL_VERB = %(Verb: Make both under {n: note}\n  Doc: Makes two notes.\n  n: where they go\n  Make markdown note "First" under n\n  Make markdown note "Second" under n)
private RSL_EACH = "Verb: Archive each of {p: note}\n  Doc: Archives one.\n  p: the project\n  Archive p\n\n" \
                   "Verb: Archive each of {ps: notes}\n  Doc: Archives the first, then the rest.\n  ps: the ones left\n" \
                   "  Decompose ps as p and others\n  Archive each of p\n  Archive each of others\n\n" \
                   "Verb: Archive each of {ps: no notes}\n  Doc: None is left.\n  ps: the empty list"

private record Fixture, path : String, db : Burl::Database, notes : SteppedNotes, recipe : Burl::Note,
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
private def with_due(head : String = "  Schedule: every day at 07:00\n", steps : String = RSL_STEPS, verb : String? = nil,
                     writer : Burl::Attribution::Writer? = nil, &)
  dir = File.tempname("burl-schedule-lock")
  Dir.mkdir_p(dir)
  begin
    path = File.join(dir, "n.burl")
    db = Burl::Database.create(path)
    begin
      notes = SteppedNotes.new(db.db, writer: writer)
      notes.create(nil, "Lists")
      projects = notes.create(nil, "Projects")
      {"Alpha", "Beta"}.each { |title| notes.create(projects.id, title) }
      verb.try { |body| notes.create(nil, "Verbs", body, format: "recipe") }
      recipe = notes.create(nil, "Weekly", "Recipe: Weekly\n" + head + steps, format: "recipe")
      acceptance = AskedAcceptance.new(db.db, notes, "device-a")
      acceptance.accept!(recipe.id)
      DB.open("sqlite3://#{URI.encode_path(path)}") do |other|
        other.using_connection do |lock|
          yield Fixture.new(path, db, notes, recipe, acceptance, LockingLog.new(db.db), lock)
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

  # Predicted (epic RECIPES 2): the call that goes on with it is not the one
  # that started it, and what it writes is the recipe's all the same, not
  # the person's whose window it is.
  it "is recorded as the recipe's writes when a later call goes on with it" do
    person = Burl::Attribution::Writer.new("paul", "ui", Burl::Attribution.host)
    with_due(steps: %(  Add text "swept" to [[Lists]]), writer: person) do |due|
      before = Burl::Attribution.last_write(due.db.db)
      pass = Burl::Recipe::Schedule::Pass.new
      due.log.after_claim = -> { due.hold }
      expect_raises(Burl::WriteRefused) { due.run(pass) }
      due.log.after_claim = nil
      due.free
      due.run(pass, RSL_NOW + 1.minute).map(&.outcome).should eq(["ran"])
      due.notes.all.find!(&.title.== "Lists").body.should contain("swept")
      due.db.db.query_all("SELECT author, client FROM attribution_writes WHERE rowid > ?", before, as: {String, String}).should eq([{"recipe Weekly", "mcp"}])
      due.notes.writer.should eq(person)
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
  # by hand does not. Nothing was written, so it is skipped, saying why.
  it "does not go on when the recipe was edited while it waited" do
    with_due do |due|
      pass = Burl::Recipe::Schedule::Pass.new
      due.log.after_claim = -> { due.hold }
      expect_raises(Burl::WriteRefused) { due.run(pass) }
      due.log.after_claim = nil
      due.free
      due.notes.set_body(due.recipe.id, "Recipe: Weekly\n  Schedule: every day at 07:00\n  Archive [[Lists]]")
      due.run(pass).map { |d| {d.outcome, d.written, d.reason} }.should eq([{"skipped", 0, "Weekly is not accepted on this machine"}])
      due.made.should be_empty
      due.records.should eq([{"skipped", nil, "Weekly is not accepted on this machine"}])
    end
  end

  # Predicted: the same for one put away, whose text is as it was accepted.
  it "does not go on when the recipe was put away while it waited" do
    with_due do |due|
      pass = Burl::Recipe::Schedule::Pass.new
      due.log.after_claim = -> { due.hold }
      expect_raises(Burl::WriteRefused) { due.run(pass) }
      due.log.after_claim = nil
      due.free
      due.notes.set_archived(due.recipe.id, true)
      due.run(pass).map { |d| {d.outcome, d.written, d.reason} }.should eq([{"skipped", 0, "Weekly is archived"}])
      due.made.should be_empty
      due.records.should eq([{"skipped", nil, "Weekly is archived"}])
      due.run(pass).should be_empty
    end
  end

  # Predicted: changed and accepted again, the new text is not what the run
  # started with, whether the recipe's own or its verb note's. After one
  # step has landed the rest do not run, from either text.
  it "does not go on from a text accepted while it waited" do
    {true, false}.each do |own|
      with_due(steps: "  Make both under [[Lists]]", verb: RSL_VERB) do |due|
        pass = Burl::Recipe::Schedule::Pass.new
        due.notes.after_step = -> { due.notes.after_step = nil; due.hold }
        expect_raises(Burl::WriteRefused) { due.run(pass) }
        due.free
        if own
          due.notes.set_body(due.recipe.id, "Recipe: Weekly\n  Schedule: every day at 07:00\n  Archive [[Lists]]")
        else
          verb = due.notes.all.find! { |note| note.title == "Verbs" }
          due.notes.set_body(verb.id, RSL_VERB.sub("Second", "Third"))
        end
        due.acceptance.accept!(due.recipe.id)
        due.run(pass).map { |d| {d.outcome, d.written, d.reason} }.should eq([{"failed", 1, "stopped part way"}])
        due.made.should eq(["First"])
        due.notes.all.any? { |note| note.title == "Third" || (note.title == "Lists" && note.archived?) }.should be_false
        due.records.should eq([{"failed", 1, "stopped part way"}])
      end
    end
  end

  # Predicted: every step has run and only the record was refused, so a
  # change made since stops nothing: it is recorded as it ran.
  it "records a run that had ended, whatever changed since" do
    with_due do |due|
      pass = Burl::Recipe::Schedule::Pass.new
      due.notes.after_step = -> { due.hold if due.made.size == 2 }
      expect_raises(Burl::WriteRefused) { due.run(pass) }
      due.notes.after_step = nil
      due.free
      due.notes.set_archived(due.recipe.id, true)
      due.run(pass).map { |d| {d.outcome, d.written, d.reason} }.should eq([{"ran", 2, nil}])
      due.records.should eq([{"ran", 2, nil}])
    end
  end

  # Predicted: the same for a run its own condition had stopped, which
  # wrote nothing: the reason is what it found, not what changed since.
  it "records a run its condition had stopped, whatever changed since" do
    with_due("  Schedule: every day at 07:00\n  Skip if [[Lists]] exists\n") do |due|
      pass = Burl::Recipe::Schedule::Pass.new
      due.log.after_claim = -> { due.hold }
      expect_raises(Burl::WriteRefused) { due.run(pass) }
      due.log.after_claim = nil
      due.free
      due.notes.set_archived(due.recipe.id, true)
      told = due.run(pass).map { |d| {d.outcome, d.written, d.reason} }
      told.should eq([{"skipped", 0, "Lists existed"}])
      due.records.should eq([{"skipped", nil, "Lists existed"}])
    end
  end

  # Predicted: a recipe that may not run is recorded in one write, so a
  # lock there leaves no claim, and the reason is recorded once it frees.
  it "leaves no claim when the lock refuses the record of a skipped one" do
    with_due do |due|
      due.notes.set_archived(due.recipe.id, true)
      pass = Burl::Recipe::Schedule::Pass.new
      tell = -> do
        Burl::WriteTransaction.with_busy_timeout(0) do
          Burl::Recipe::Schedule.run_occurrence(due.notes, due.acceptance, due.log, due.recipe, "2099-01-05T07:00",
            "2099-01-05T07:01", "device-a", false, pass: pass)
        end
      end
      due.hold
      expect_raises(Burl::WriteRefused) { tell.call }
      due.free
      pass.done.should be_empty
      due.records.should be_empty
      tell.call.try(&.reason).should eq("Weekly is archived")
      pass.done.map(&.reason).should eq(["Weekly is archived"])
      due.records.should eq([{"skipped", nil, "Weekly is archived"}])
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
      spec_typed!(due.notes, due.acceptance, todo.id)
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

  # Predicted: a line whose run waited is told as run, once, and as nothing
  # else: not as changed, and not while it waits.
  it "is told as run, and not as changed, after it waited" do
    with_due(head: "") do |due|
      todo = due.notes.create(nil, "Chores", "[[Weekly]] due:2099-01-05", format: "todotxt")
      spec_typed!(due.notes, due.acceptance, todo.id)
      pass = Burl::Recipe::Schedule::Pass.new
      due.notes.after_step = -> { due.notes.after_step = nil; due.hold }
      2.times { expect_raises(Burl::WriteRefused) { due.run(pass) } }
      pass.done.should be_empty
      due.free
      due.run(pass).map { |d| {d.title, d.outcome, d.written, d.reason} }.should eq([{"Weekly", "ran", 2, nil}])
      due.run(pass).should be_empty
    end
  end

  # Predicted: its occurrence was claimed before the lock came, so it is
  # recorded, and the line is ticked and not run once the recipe is
  # accepted again. A line never claimed leaves no record
  # (recipe_due_read_spec).
  it "is recorded as skipped when its recipe changed while it waited" do
    with_due(head: "") do |due|
      todo = due.notes.create(nil, "Chores", "[[Weekly]] due:2099-01-05", format: "todotxt")
      spec_typed!(due.notes, due.acceptance, todo.id)
      pass = Burl::Recipe::Schedule::Pass.new
      due.log.after_claim = -> { due.hold }
      expect_raises(Burl::WriteRefused) { due.run(pass) }
      due.log.after_claim = nil
      due.free
      due.notes.set_body(due.recipe.id, "Recipe: Weekly\n  Archive [[Lists]]")
      due.run(pass).map { |d| {d.outcome, d.reason} }.should eq([{"skipped", "Weekly is not accepted on this machine"}])
      due.notes.find(todo.id).not_nil!.body.should_not start_with("x ")
      due.acceptance.accept!(due.recipe.id)
      due.run(pass).should be_empty
      due.notes.find(todo.id).not_nil!.body.should start_with("x ")
      due.notes.all.find! { |note| note.title == "Lists" }.archived?.should be_false
    end
  end

  # Predicted: a line that cannot be updated is told in place of its run
  # that waited, and once.
  it "is told once when its run waited and its line could not be updated" do
    with_due(head: "") do |due|
      todo = due.notes.create(nil, "Chores", "[[Weekly]] due:2099-01-05", format: "todotxt")
      spec_typed!(due.notes, due.acceptance, todo.id)
      pass = Burl::Recipe::Schedule::Pass.new
      due.notes.after_step = -> { due.notes.after_step = nil; due.hold }
      expect_raises(Burl::WriteRefused) { due.run(pass) }
      due.free
      due.notes.before_step = -> { raise "a fault in the example" if due.made.size == 2 }
      due.run(pass).map { |d| {d.outcome, d.reason} }.should eq([{"failed", "the line could not be updated: a fault in the example"}])
      due.run(pass).should be_empty
      due.notes.before_step = nil
      due.run(pass).should be_empty
      due.notes.find(todo.id).not_nil!.body.should start_with("x ")
      due.records.should eq([{"ran", 2, nil}])
    end
  end

  # Predicted: the tick and the next line are one write, so no lock can
  # come between them. With the run already recorded, a call begins one.
  it "ticks its line and writes the next in one write" do
    with_due(head: "") do |due|
      todo = due.notes.create(nil, "Chores", "[[Weekly]] due:2099-01-05 rec:+7d", format: "todotxt")
      spec_typed!(due.notes, due.acceptance, todo.id)
      due.log.claim!(due.recipe.stable_id, "2099-01-05T00:00", "device-b", "2099-01-05T07:00", due.acceptance.hash_of(due.recipe.body)).should be_true
      before = Burl::WriteTransaction.windows_begun
      due.run
      (Burl::WriteTransaction.windows_begun - before).should eq(1)
      due.db.db.query_one("SELECT body FROM notes WHERE title = 'Chores'", as: String).should contain("due:2099-01-12")
    end
  end
end

describe "the record of a scheduled run that never finishes (plan 2623, 5b R7)" do
  # Predicted: each step's write carries the count with it, so the claim
  # says 1 while the second step waits, whatever becomes of the run after:
  # here the timer's tries run out.
  it "counts the step that landed before every try was refused" do
    with_due do |due|
      due.notes.after_step = -> { due.notes.after_step = nil; due.hold }
      expect_raises(Burl::WriteRefused) { due.run }
      due.made.should eq(["First"])
      due.records.should eq([{"failed", 1, "stopped part way"}])
      due.free
      Burl::Recipe::Schedule.history(due.log, due.recipe.stable_id, "device-a").map(&.note).should eq(["1 change kept"])
    end
  end

  # Predicted: an error that is this run's own ends it, recorded with what
  # it met and the count kept, and nothing is left to finish.
  it "counts it when another error ends the run" do
    with_due do |due|
      pass = Burl::Recipe::Schedule::Pass.new
      due.notes.after_step = -> { raise "after the first step" }
      due.run(pass).map { |d| {d.outcome, d.written, d.reason} }.should eq([{"failed", 1, "stopped by an error: after the first step"}])
      pass.started.should be_nil
      due.made.should eq(["First"])
      due.records.should eq([{"failed", 1, "stopped by an error: after the first step"}])
    end
  end

  # Predicted: the lock then refuses that record too. The run goes on to
  # no step, the recipe changed meanwhile or not, and once the lock frees
  # the record says what the step met.
  it "runs no step again when the lock refuses the record of an error" do
    {false, true}.each do |edited|
      with_due do |due|
        pass = Burl::Recipe::Schedule::Pass.new
        due.notes.after_step = -> { due.notes.after_step = nil; due.hold; raise "after the first step" }
        2.times { expect_raises(Burl::WriteRefused) { due.run(pass) } }
        due.free
        due.notes.set_body(due.recipe.id, "Recipe: Weekly\n  Archive [[Lists]]") if edited
        due.run(pass).map { |d| {d.outcome, d.written, d.reason} }.should eq([{"failed", 1, "stopped by an error: after the first step"}])
        due.made.should eq(["First"])
        due.records.should eq([{"failed", 1, "stopped by an error: after the first step"}])
        due.run(pass).should be_empty
      end
    end
  end

  # Predicted: an error of the notebook's own is raised, with the count
  # kept in the claim, and nothing is left to finish.
  it "counts it when an error of the notebook's ends the run" do
    with_due do |due|
      pass = Burl::Recipe::Schedule::Pass.new
      due.notes.after_step = -> { raise DB::Error.new("the notebook's") }
      expect_raises(DB::Error, "the notebook's") { due.run(pass) }
      pass.started.should be_nil
      due.records.should eq([{"failed", 1, "stopped part way"}])
    end
  end

  # Predicted: stopped inside a verb note, whose first step landed: the one
  # recipe step counts as written, and the run finishes from the second.
  it "counts a verb note's step that stopped part way, and finishes it" do
    with_due(steps: "  Make both under [[Lists]]", verb: RSL_VERB) do |due|
      pass = Burl::Recipe::Schedule::Pass.new
      due.notes.after_step = -> { due.notes.after_step = nil; due.hold }
      expect_raises(Burl::WriteRefused) { due.run(pass) }
      due.made.should eq(["First"])
      due.records.should eq([{"failed", 1, "stopped part way"}])
      due.free
      due.run(pass).map { |d| {d.outcome, d.written} }.should eq([{"ran", 1}])
      due.made.should eq(["First", "Second"])
      due.records.should eq([{"ran", 1, nil}])
    end
  end

  # Predicted: refused at a list call, which writes all of its items or
  # none: one step landed, no project archived, and the run finishes with
  # the whole list.
  it "counts what landed before a list call, and then runs the whole list" do
    steps = %(  Make markdown note "First" under [[Lists]]\n  Notes of [[Projects]] as got\n  Archive each of got)
    with_due(steps: steps, verb: RSL_EACH) do |due|
      pass = Burl::Recipe::Schedule::Pass.new
      archived = -> { due.notes.all.count { |note| note.archived? && note.title.in?("Alpha", "Beta") } }
      due.notes.after_step = -> { due.notes.after_step = nil; due.hold }
      expect_raises(Burl::WriteRefused) { due.run(pass) }
      due.records.should eq([{"failed", 1, "stopped part way"}])
      archived.call.should eq(0)
      due.free
      due.run(pass).map { |d| {d.outcome, d.written} }.should eq([{"ran", 2}])
      archived.call.should eq(2)
      due.records.should eq([{"ran", 2, nil}])
    end
  end

  # Predicted: stopped by the edit after one step landed, the run's own
  # record says 1, as the claim did.
  it "records what landed when the recipe was edited while it waited" do
    with_due do |due|
      pass = Burl::Recipe::Schedule::Pass.new
      due.notes.after_step = -> { due.notes.after_step = nil; due.hold }
      expect_raises(Burl::WriteRefused) { due.run(pass) }
      due.free
      due.notes.set_body(due.recipe.id, "Recipe: Weekly\n  Schedule: every day at 07:00\n  Archive [[Lists]]")
      due.run(pass).map { |d| {d.outcome, d.written, d.reason} }.should eq([{"failed", 1, "stopped part way"}])
      due.records.should eq([{"failed", 1, "stopped part way"}])
    end
  end
end

# Clear all marks what it clears in a write of its own, so its count is a
# write after it (burl-coordinator, 2026-12-21).
describe "a scheduled Clear all (plan 2623, 5b R7)" do
  steps = %(  Clear all "changes"\n  Make markdown note "First" under [[Lists]])

  # Predicted: counted before the next step begins, which is refused.
  it "is counted once it has cleared" do
    with_due(steps: steps) do |due|
      seen = Burl::Seen.new(due.db.db, due.notes)
      seen.enable!
      fresh = due.notes.create(nil, "Fresh", "a line")
      seen.unseen_ids.should eq([fresh.id])
      due.notes.after_step = -> { due.notes.after_step = nil; due.hold }
      expect_raises(Burl::WriteRefused) { due.run }
      seen.unseen_ids.should be_empty
      due.records.should eq([{"failed", 1, "stopped part way"}])
      due.free
    end
  end

  # Predicted: the lock comes between the clear and its count. The claim
  # is one short while the run waits, the clear is not run again, so a
  # note made since stays new, and the finished record has both.
  it "does not run again when the lock refuses its count" do
    with_due(steps: steps) do |due|
      seen = Burl::Seen.new(due.db.db, due.notes)
      seen.enable!
      fresh = due.notes.create(nil, "Fresh", "a line")
      seen.unseen_ids.should eq([fresh.id])
      pass = Burl::Recipe::Schedule::Pass.new
      due.notes.before_step = -> { due.notes.before_step = nil; due.hold }
      expect_raises(Burl::WriteRefused) { due.run(pass) }
      seen.unseen_ids.should be_empty
      due.made.should be_empty
      due.free
      due.records.should eq([{"failed", 0, "stopped part way"}])
      later = due.notes.create(nil, "Later", "a line")
      due.run(pass).map { |d| {d.outcome, d.written} }.should eq([{"ran", 2}])
      due.made.should eq(["First"])
      seen.unseen_ids.should contain(later.id)
      due.records.should eq([{"ran", 2, nil}])
    end
  end
end

describe "another runner's claim (plan 2623, 5b R7)" do
  # Predicted: a second runner that finds the occurrence, and cannot plan
  # the recipe, leaves the first one's claim as it is, and the first
  # records its own end.
  it "is not overwritten by a plan that fails" do
    with_due do |due|
      due.log.claim!(due.recipe.stable_id, "2099-01-05T07:00", "device-a", "2099-01-05T07:00", due.acceptance.hash_of(due.recipe.body)).should be_true
      due.notes.set_body(due.recipe.id, "Recipe: Weekly\n  Schedule: every day at 07:00\n  Fly to the moon")
      note = due.notes.find(due.recipe.id).not_nil!
      Burl::Recipe::Schedule.run_occurrence(due.notes, due.acceptance, due.log, note, "2099-01-05T07:00",
        "2099-01-05T07:01", "device-a", false).should be_nil
      due.records.should eq([{"failed", 0, "stopped part way"}])
      due.log.record!(Burl::Recipe::Schedule::RunRecord.new(due.recipe.stable_id, "2099-01-05T07:00", "device-a", "ran",
        "2099-01-05T07:00", %({"written": 2, "reason": null})), "").should be_true
      due.records.should eq([{"ran", 2, nil}])
    end
  end
end

describe "WriteQueue#refusing (plan 2623, 5b R7)" do
  # Predicted: another fiber's write, as the serve host's, is not refused
  # because this one's is.
  it "is the fiber's that asked for it" do
    with_due do |due|
      queue = Burl::WriteQueue.attach(due.db.db, due.path)
      begin
        seen = Channel(Bool).new(1)
        queue.refusing do
          queue.refusing?.should be_true
          spawn { seen.send(queue.refusing?) }
          seen.receive.should be_false
        end
        queue.refusing?.should be_false
      ensure
        Burl::WriteQueue.detach(due.db.db)
      end
    end
  end
end
