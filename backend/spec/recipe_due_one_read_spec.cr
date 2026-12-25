require "./spec_helper"
require "file_utils"

# A due check asks whether each recipe is accepted over one read of the
# notebook (`Burl::Recipe::AcceptedRead`), however many recipes it asks
# about. Every `onc_` and `Onc` name is this file's own.

# A notebook that counts how often every note is read.
private class OncNotes < Burl::Notes
  getter alls = 0

  def all(including_views : Bool = false) : Array(Burl::Note)
    @alls += 1
    super
  end

  # The reads `yield` makes.
  def onc_reads(&) : Int32
    before = @alls
    yield
    @alls - before
  end
end

# Before any accept, so nothing here is due by it.
private ONC_BEFORE = Time.utc(2000, 1, 1, 9, 0)
private ONC_TITLES = ["One", "Two", "Three"]

private record OncWorld, db : Burl::Database, notes : OncNotes, acceptance : Burl::Recipe::Acceptance,
  recipes : Array(Burl::Note) do
  def log : Burl::Recipe::Schedule::TableRunLog
    Burl::Recipe::Schedule::TableRunLog.new(db.db)
  end

  # A todo list with a line due 2099-01-05 for each recipe.
  def onc_lines : Nil
    body = recipes.map { |r| "Do [[#{r.title}]] due:2099-01-05" }.join('\n')
    notes.create(nil, "Chores", body, format: "todotxt")
  end
end

# Three accepted recipes, each with `head` under its title.
private def onc_world(head : String, &)
  with_test_db do |db|
    notes = OncNotes.new(db.db)
    notes.create(nil, "Log")
    notes.create(nil, "Trial")
    acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
    recipes = ONC_TITLES.map do |title|
      recipe = notes.create(nil, title, "Recipe: #{title}\n#{head}  Add text \"ran\" to [[Log]]", format: "recipe")
      acceptance.accept!(recipe.id).should be_true
      recipe
    end
    yield OncWorld.new(db, notes, acceptance, recipes)
  end
end

private ONC_DAILY   = "  Schedule: every day at 07:00\n"
private ONC_TRIGGER = "  Trigger: the notes under [[Trial]] change\n  Wait: 30 seconds\n"

describe "the reads of the notebook in a due check" do
  it "is one for the scheduled recipes' list" do
    onc_world(ONC_DAILY) do |w|
      found = [] of String
      w.notes.onc_reads do
        found = Burl::Recipe::Schedule.pending(w.notes, w.acceptance, w.log, Time.utc(2099, 1, 5, 7, 1)).map(&.note.title)
      end.should eq(1)
      found.should eq(ONC_TITLES)
    end
  end

  it "is one for the due todo lines' list" do
    onc_world("") do |w|
      w.onc_lines
      w.notes.onc_reads { Burl::Recipe::TodoSchedule.entries(w.notes, w.acceptance, "2099-01-05") }.should eq(1)
    end
  end

  it "is one for a whole check with nothing due" do
    onc_world(ONC_DAILY) do |w|
      w.onc_lines
      w.notes.onc_reads do
        Burl::Recipe::TodoSchedule.run_all!(w.notes, w.acceptance, w.log, ONC_BEFORE, "device-a").should be_empty
      end.should eq(1)
    end
  end

  # Predicted: the list, each of the three runs' own read, and one more for
  # the todo lines, which are listed after what the runs wrote.
  it "reads again for the todo lines once a scheduled recipe has run" do
    onc_world(ONC_DAILY) do |w|
      w.notes.onc_reads do
        done = Burl::Recipe::TodoSchedule.run_all!(w.notes, w.acceptance, w.log, Time.utc(2099, 1, 5, 7, 1), "device-a")
        done.map(&.outcome).should eq(["ran", "ran", "ran"])
      end.should eq(5)
    end
  end

  it "is one for the triggered recipes, and none when no recipe has a Trigger line" do
    onc_world(ONC_TRIGGER) do |w|
      state = File.tempname("burl-one-read")
      begin
        seen = Burl::Recipe::Trigger::Seen.new("/one-read.burl", state)
        w.recipes.each { |r| Burl::Recipe::Trigger.accepted!(w.notes, seen, r) }
        trial = w.notes.all.find!(&.title.== "Trial")
        w.notes.create(trial.id, "Page")
        log = Burl::Recipe::Trigger::RunLog.new(w.db.db)
        now = Time.utc + Time.local.offset.seconds
        w.notes.onc_reads do
          Burl::Recipe::Trigger.due_count(w.notes, w.acceptance, log, seen, now, "device-a").should eq(3)
        end.should eq(1)
        w.notes.onc_reads do
          Burl::Recipe::Trigger.run_due!(w.notes, w.acceptance, log, seen, now, "device-a").should be_empty
        end.should eq(1)
      ensure
        FileUtils.rm_rf(state)
      end
    end
    onc_world(ONC_DAILY) do |w|
      state = File.tempname("burl-one-read")
      begin
        seen = Burl::Recipe::Trigger::Seen.new("/none.burl", state)
        log = Burl::Recipe::Trigger::RunLog.new(w.db.db)
        w.notes.onc_reads do
          Burl::Recipe::Trigger.due_count(w.notes, w.acceptance, log, seen, ONC_BEFORE, "device-a").should eq(0)
        end.should eq(0)
      ensure
        FileUtils.rm_rf(state)
      end
    end
  end
end
