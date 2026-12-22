require "./spec_helper"
require "../src/burl/cli"

# Plan 430, slice DUEDATE: what a due-check does with a todo.txt line whose
# date does not exist or whose rec: count is out of range, and with a run
# that raises. Each example says what was predicted.

private DD_NOW = Time.utc(2099, 1, 5, 9, 0)

# A run log that raises once: where `at`'s recipe has its row written as the
# outcome named, or, for "claimed", where the recipe is claimed.
private class RaisingLog < Burl::Recipe::Schedule::TableRunLog
  property at : {String, String}? = nil
  property error : Exception = Exception.new("a fault in the example")

  def claim!(recipe_stable_id : String, scheduled_for : String, device : String, ran_at : String, recipe_hash : String) : Bool
    if @at == {recipe_stable_id, "claimed"}
      @at = nil
      raise error
    end
    super
  end

  def record!(record : Burl::Recipe::Schedule::RunRecord, recipe_hash : String, finish : Bool = true) : Bool
    if @at == {record.recipe_stable_id, record.outcome}
      @at = nil
      raise error
    end
    super
  end
end

# Notes whose line writes raise while `stuck` is set.
private class StuckNotes < Burl::Notes
  property? stuck : Bool = false

  def merge_body(id : Int64, body : String, base : Array(Burl::Blocks::Block)) : Burl::Blocks::BufferMerge
    raise "a fault in the example" if stuck?
    super
  end
end

private class DueDates
  getter notes : StuckNotes
  getter log : RaisingLog
  getter first : Burl::Note
  getter second : Burl::Note

  def initialize(db : Burl::Database, schedule : String = "")
    @notes = StuckNotes.new(db.db)
    @log = RaisingLog.new(db.db)
    @acceptance = Burl::Recipe::Acceptance.new(db.db, @notes, "device-a")
    @notes.create(nil, "One")
    @notes.create(nil, "Two")
    @first = @notes.create(nil, "First", format: "recipe", body: "Recipe: First#{schedule}\n  Archive [[One]]")
    @second = @notes.create(nil, "Second", format: "recipe", body: "Recipe: Second#{schedule}\n  Archive [[Two]]")
    {@first, @second}.each { |note| @acceptance.accept!(note.id) }
  end

  def todo(*lines : String) : Int64
    id = @notes.create(nil, "Todo", format: "todotxt", body: lines.join('\n')).id
    spec_typed!(@notes, @acceptance, id)
    id
  end

  def lines(id : Int64) : Array(String)
    @notes.find(id).not_nil!.body.split('\n')
  end

  # Given a `pass`, as the window gives one, a refusal by the lock is raised
  # at once and the run is kept there.
  def check(pass : Burl::Recipe::Schedule::Pass? = nil) : Array({String, String, String?})
    Burl::Recipe::TodoSchedule.run_all!(@notes, @acceptance, @log, DD_NOW, "device-a", pass)
      .map { |done| {done.title, done.outcome, done.reason} }
  end

  def due : String
    Burl::Recipe::TodoSchedule.render_due(@notes, @acceptance, @log, "2099-01-05")
  end

  def archived?(title : String) : Bool
    @notes.all.find! { |note| note.title == title }.archived?
  end
end

# Lines that name no day a recipe can run on, each a valid shape.
private DD_BAD = [
  "due:2026-02-30",
  "due:2026-02-30 rec:1d",
  "due:2026-02-30 rec:+1d",
  "due:2026-00-00",
  "due:2026-13-01",
  "due:0000-01-05",
  "due:2099-01-05 rec:99999999999d",
  "due:2099-01-05 rec:999999999y",
  "due:2099-01-05 rec:+999999999m",
  "due:2099-01-05 rec:2000000000b",
  "due:2099-01-05 rec:9999y",
]

describe "a todo.txt line whose date does not exist" do
  # Predicted: not due, nothing run or recorded, the line as written, at
  # this check and the next, and the line after it runs.
  DD_BAD.each do |date|
    it "runs nothing for #{date}, and the next line runs" do
      with_test_db do |db|
        dates = DueDates.new(db)
        id = dates.todo("Run [[First]] #{date}", "Run [[Second]] due:2099-01-05")
        dates.check.should eq [{"Second", "ran", nil}]
        dates.check.should be_empty
        dates.archived?("One").should be_false
        dates.archived?("Two").should be_true
        dates.log.list(dates.first.stable_id).should be_empty
        dates.lines(id)[0].should start_with "Run [[First"
        dates.lines(id)[0].should end_with date
      end
    end
  end

  # Predicted: the due list has the other line alone.
  DD_BAD.each do |date|
    it "is not listed as due with #{date}" do
      with_test_db do |db|
        dates = DueDates.new(db)
        dates.todo("Run [[First]] #{date}", "Run [[Second]] due:2099-01-05")
        dates.due.should eq "2099-01-05T00:00  run    todo.txt  Second\n"
      end
    end
  end

  # Predicted: a count in range still writes its next line, the largest too.
  it "still reads a rec: count of up to four digits" do
    Burl::Recipe::TodoSchedule.next_due("t rec:9999d", "2099-01-05", "2099-01-05").should eq "2126-05-23"
    Burl::Recipe::TodoSchedule.next_due("t rec:+3m", "2099-01-05", "2099-01-05").should eq "2099-04-05"
    Burl::Recipe::TodoSchedule.next_due("t rec:10000d", "2099-01-05", "2099-01-05").should be_nil
  end

  # Predicted: the next line of an occurrence before 1970 has a line id of
  # the usual shape.
  it "gives the next line of an old date a well-formed id" do
    with_test_db do |db|
      dates = DueDates.new(db)
      Burl::Recipe::TodoSchedule.next_line_id(dates.first, "1960-01-05", "x").should match(/\A[0-9a-f]{32}\z/)
    end
  end

  # Predicted: `due_before` leaves the line out, and keeps the other.
  it "is left out of a due filter" do
    rows = Burl::Tasks.of_body(1_i64, "Todo", "A due:2026-02-30\nB due:2026-02-20", "todotxt",
      due_before: Time.utc(2027, 1, 1))
    rows.map(&.text).should eq ["B due:2026-02-20"]
  end
end

describe "a scheduled run that raises" do
  # Predicted: the one that raised is recorded as failed with the reason,
  # the next runs, and the next check has nothing to do. The same for a
  # Schedule: line and for a todo.txt line.
  {"\n  Schedule: every day at 07:00" => "", "" => "Run [[First]] due:2099-01-05\nRun [[Second]] due:2099-01-05"}.each do |schedule, list|
    it "is recorded as failed, and the rest run (#{list.empty? ? "Schedule:" : "todo.txt"})" do
      with_test_db do |db|
        dates = DueDates.new(db, schedule)
        dates.todo(list) unless list.empty?
        dates.log.at = {dates.first.stable_id, "ran"}
        dates.check.should eq [{"First", "failed", "stopped by an error: a fault in the example"}, {"Second", "ran", nil}]
        row = dates.log.list(dates.first.stable_id)[0]
        row.outcome.should eq "failed"
        JSON.parse(row.detail).should eq JSON.parse(%({"reason": "stopped by an error: a fault in the example", "written": 1}))
        dates.archived?("Two").should be_true
        dates.check.should be_empty
      end
    end
  end

  # Predicted: the same for one that raises before its first step, with
  # nothing written.
  it "is recorded as failed when it raises before it starts" do
    with_test_db do |db|
      dates = DueDates.new(db, "\n  Schedule: every day at 07:00")
      dates.log.at = {dates.first.stable_id, "claimed"}
      dates.check.should eq [{"First", "failed", "stopped by an error: a fault in the example"}, {"Second", "ran", nil}]
      JSON.parse(dates.log.list(dates.first.stable_id)[0].detail)["written"].should eq 0
      dates.archived?("One").should be_false
      dates.check.should be_empty
    end
  end

  # Predicted: a note that may not be written is that run's own, not the
  # notebook's: recorded, and the rest run.
  it "is recorded as failed for a read-only note" do
    with_test_db do |db|
      dates = DueDates.new(db, "\n  Schedule: every day at 07:00")
      dates.log.at = {dates.first.stable_id, "ran"}
      error = dates.log.error = Burl::ReadOnly::Refused.new(1_i64, "One", Burl::ReadOnly::Write::Body)
      dates.check.should eq [{"First", "failed", "stopped by an error: #{error.message}"}, {"Second", "ran", nil}]
    end
  end

  # Predicted: a line that cannot be ticked is told once, in the check that
  # ran its recipe. Later checks try the tick again and say nothing, and the
  # recipe does not run again.
  it "tells once that a line could not be updated, not at every check" do
    with_test_db do |db|
      dates = DueDates.new(db)
      id = dates.todo("Run [[First]] due:2099-01-05")
      dates.notes.stuck = true
      dates.check.should eq [{"First", "failed", "the line could not be updated: a fault in the example"}]
      2.times { dates.check.should be_empty }
      dates.log.list(dates.first.stable_id).map(&.outcome).should eq ["ran"]
      dates.notes.stuck = false
      dates.check.should be_empty
      dates.lines(id)[0].should start_with "x 2099-01-05 "
    end
  end

  # Predicted: a refusal about the notebook is not one run's: it reaches
  # the caller, which answers it. The window's next check records the run,
  # whose steps are not run again.
  it "passes a refused write on to the caller" do
    with_test_db do |db|
      dates = DueDates.new(db, "\n  Schedule: every day at 07:00")
      dates.log.at = {dates.first.stable_id, "ran"}
      dates.log.error = Burl::HeldElsewhereRefused.new
      pass = Burl::Recipe::Schedule::Pass.new
      expect_raises(Burl::HeldElsewhereRefused) { dates.check(pass) }
      dates.check(pass).should eq [{"First", "ran", nil}, {"Second", "ran", nil}]
    end
  end
end

private def dd_cli(argv : Array(String)) : {Int32, String}
  stdout, stderr = IO::Memory.new, IO::Memory.new
  {Burl::CLI.run(argv, stdout, stderr), stdout.to_s + stderr.to_s}
end

describe "burl-backend recipes, with a line whose date does not exist" do
  # Predicted: `due` and `run-due` say nothing is due and leave the file
  # alone, the timer's count is none, and a `--now` in year 0 is refused.
  it "has nothing due" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      dates = DueDates.new(db)
      Burl::Recipe::Acceptance.new(db.db, dates.notes).accept!(dates.first.id)
      dates.todo("Run [[First]] due:2026-02-30 rec:1d")
      db.save
      db.close
      before = File.read(path)
      dd_cli(["recipes", "due", path, "--now=2099-01-05T09:00"]).should eq({0, "nothing is due\n"})
      dd_cli(["recipes", "run-due", path, "--now=2099-01-05T09:00"]).should eq({0, "nothing is due\n"})
      File.read(path).should eq before
      reader = Burl::CLI.open_source(path)
      Burl::RecipeTimer::Check.due_in(reader, DD_NOW).should eq 0
      reader.close
      status, said = dd_cli(["recipes", "due", path, "--now=0000-01-05T09:00"])
      status.should_not eq 0
      said.should contain "--now is written YYYY-MM-DDTHH:MM"
    end
  end
end
