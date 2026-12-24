require "./spec_helper"
require "file_utils"

# Plan 430, slice TRIGGER: a `Trigger:` line starts its recipe when the notes
# under the watched one change (notes 2871 and 2976). Each "no" stands beside
# a case that starts. Every `trigger_` name is this file's own.

private def trigger_at(seconds : Int32) : Time
  Time.utc(2099, 1, 5, 10, 0, 0) + seconds.seconds
end

# A seen file whose writes stop working after `left` of them.
private class TriggerWritesStop < Burl::Recipe::Trigger::Seen
  property left : Int32 = 1

  def write(entries : Hash(String, Burl::Recipe::Trigger::Seen::Entry)) : Nil
    raise File::Error.from_os_error("read-only", Errno::EROFS, file: path) if @left <= 0
    @left -= 1
    super
  end
end

private class TriggerRig
  getter notes : Burl::Notes
  getter acceptance : Burl::Recipe::Acceptance
  getter log : Burl::Recipe::Trigger::RunLog
  getter trial : Burl::Note
  property seen : Burl::Recipe::Trigger::Seen

  def initialize(db, @state : String)
    @notes = Burl::Notes.new(db.db)
    @acceptance = Burl::Recipe::Acceptance.new(db.db, @notes, "device-a")
    @log = Burl::Recipe::Trigger::RunLog.new(db.db)
    @seen = Burl::Recipe::Trigger::Seen.new("/trial.burl", @state)
    @trial = @notes.create(nil, "Trial", "")
  end

  def note(title : String, body : String = "", under : Burl::Note? = nil) : Burl::Note
    @notes.create(under.try(&.id), title, body)
  end

  # A recipe watching `parent` that adds a line to `into` each time it runs.
  def counter(title : String, into : Burl::Note, parent : Burl::Note = @trial) : Burl::Note
    @notes.create(nil, title, body: "Recipe: #{title}\n  Trigger: the notes under [[#{parent.title}]] change\n" \
                                    "  Add text \"ran\" to [[#{into.title}]]", format: "recipe")
  end

  def accept(recipe : Burl::Note) : Nil
    @acceptance.accept!(recipe.id)
    Burl::Recipe::Trigger.accepted!(@notes, @seen, recipe)
  end

  def check(seconds : Int32, floor : Int32 = 60, ceiling : Int32 = 500) : Array(String)
    Burl::Recipe::Trigger.run_due!(@notes, @acceptance, @log, @seen, trigger_at(seconds), "device-a",
      floor: floor, ceiling: ceiling).map(&.title)
  end

  def ran(into : Burl::Note) : Int32
    @notes.find(into.id).not_nil!.body.split("ran").size - 1
  end

  def rows(recipe : Burl::Note) : Array(String)
    @log.list(recipe.stable_id).map(&.outcome)
  end
end

private def with_trigger_rig(&)
  state = File.tempname("trigger-run")
  Dir.mkdir_p(state)
  begin
    with_test_db { |db| yield TriggerRig.new(db, state) }
  ensure
    FileUtils.rm_rf(state)
  end
end

describe "a recipe a Trigger: line starts" do
  it "runs once for a change under the watched note, in its own history" do
    with_trigger_rig do |rig|
      tally = rig.note("Log")
      recipe = rig.counter("Count", tally)
      rig.accept(recipe)
      rig.note("Page", under: rig.trial)
      rig.check(0).should eq ["Count"]
      rig.check(100).should be_empty
      rig.ran(tally).should eq 1
      rig.log.list(recipe.stable_id).map { |r| {r.scheduled_for, r.outcome} }
        .should eq [{"trigger:2099-01-05T10:00:00", "ran"}]
    end
  end

  it "starts nothing for a change made before the accept" do
    with_trigger_rig do |rig|
      tally = rig.note("Log")
      recipe = rig.counter("Count", tally)
      rig.note("Page", under: rig.trial)
      rig.accept(recipe)
      rig.check(0).should be_empty
    end
  end

  it "does not start an unaccepted recipe beside an accepted one" do
    with_trigger_rig do |rig|
      one, two = rig.note("One"), rig.note("Two")
      accepted = rig.counter("Accepted", one)
      rig.counter("Unaccepted", two)
      rig.accept(accepted)
      rig.note("Page", under: rig.trial)
      rig.check(0).should eq ["Accepted"]
      rig.ran(two).should eq 0
    end
  end

  it "does not start a recipe edited since the accept, until it is accepted again" do
    with_trigger_rig do |rig|
      tally = rig.note("Log")
      recipe = rig.counter("Count", tally)
      rig.accept(recipe)
      rig.notes.set_body(recipe.id, rig.notes.find(recipe.id).not_nil!.body + "\n  Add text \"more\" to [[Log]]")
      rig.note("Page", under: rig.trial)
      rig.check(0).should be_empty
      rig.accept(recipe)
      rig.note("Second", under: rig.trial)
      rig.check(1).should eq ["Count"]
    end
  end

  it "does not start a recipe in Archive" do
    with_trigger_rig do |rig|
      tally = rig.note("Log")
      recipe = rig.counter("Count", tally)
      rig.accept(recipe)
      rig.notes.set_archived(recipe.id, true)
      rig.note("Page", under: rig.trial)
      rig.check(0).should be_empty
    end
  end

  it "runs once, not once a check, when what was seen is lost" do
    with_trigger_rig do |rig|
      tally = rig.note("Log")
      rig.accept(rig.counter("Count", tally))
      File.delete(rig.seen.path)
      rig.check(0).should eq ["Count"]
      rig.check(100).should be_empty
    end
  end

  it "gives a steady writer no more than one run a floor, and loses no change" do
    with_trigger_rig do |rig|
      tally = rig.note("Log")
      rig.accept(rig.counter("Count", tally))
      page = rig.note("Page", under: rig.trial)
      (0..5).each do |i|
        rig.notes.set_body(page.id, "change #{i}")
        rig.check(i * 10)
      end
      rig.ran(tally).should eq 1
      rig.check(60).should eq ["Count"]
      rig.check(200).should be_empty
    end
  end

  it "is held after the day's ceiling of runs that wrote, the next day too, until accepted again" do
    with_trigger_rig do |rig|
      tally = rig.note("Log")
      recipe = rig.counter("Count", tally)
      rig.accept(recipe)
      3.times do |i|
        rig.note("Page #{i}", under: rig.trial)
        rig.check(i * 10, floor: 1, ceiling: 2)
      end
      rig.ran(tally).should eq 2
      rig.check(86_400, floor: 1, ceiling: 2).should be_empty
      rig.accept(recipe)
      rig.note("Page 3", under: rig.trial)
      rig.check(86_410, floor: 1, ceiling: 2).should eq ["Count"]
    end
  end

  it "writes nothing and leaves no history when there is nothing to change" do
    with_trigger_rig do |rig|
      index = rig.note("Index")
      page = rig.note("Page", under: rig.trial)
      setup = rig.notes.create(nil, "Setup", body: %(Recipe: Setup\n  Add table "Contents" to [[Index]] with columns "Note"), format: "recipe")
      vocabulary = Burl::Recipe::Vocabulary.of(rig.notes)
      plan = Burl::Recipe::Run.plan(setup.body, "recipe", vocabulary, setup.id).as(Array(Burl::Recipe::Run::Step))
      Burl::Recipe::Run.new(rig.notes, plan, vocabulary, Time.utc(2099, 1, 5)).run!
      recipe = rig.notes.create(nil, "Contents", body: <<-RECIPE, format: "recipe")
        Recipe: Contents
          Trigger: the notes under [[Trial]] change
          Notes of [[Trial]] as pages
          Rows from pages taking .link as found
          Replace rows of table named "Contents" in [[Index]] with found
        RECIPE
      rig.accept(recipe)
      rig.note("Second", under: rig.trial)
      rig.check(0).should eq ["Contents"]
      written = rig.notes.find(index.id).not_nil!.body
      rig.notes.set_body(page.id, "text the table does not read")
      rig.check(100).should eq ["Contents"]
      rig.notes.find(index.id).not_nil!.body.should eq written
      rig.rows(recipe).should eq ["ran"]
    end
  end

  it "takes what its own run wrote as seen, for every recipe on this computer" do
    with_trigger_rig do |rig|
      first, second = rig.note("First"), rig.note("Second")
      one = rig.note("In one", under: first)
      two = rig.note("In two", under: second)
      a = rig.counter("A", two, first)
      b = rig.counter("B", one, second)
      rig.accept(a)
      rig.accept(b)
      rig.note("Page", under: first)
      rig.check(0).should eq ["A"]
      rig.check(100).should be_empty
      rig.notes.set_body(two.id, "by a person")
      rig.check(200).should eq ["B"]
    end
  end

  it "keeps a change for a recipe still under its floor, though another's run wrote that note" do
    with_trigger_rig do |rig|
      page = rig.note("Page", under: rig.trial)
      other = rig.note("Log")
      slow = rig.counter("Slow", other)
      rig.accept(slow)
      rig.note("First", under: rig.trial)
      rig.check(0).should eq ["Slow"]
      rig.accept(rig.counter("Writer", page))
      rig.notes.set_body(page.id, "by a person")
      rig.check(30).should eq ["Writer"]
      rig.check(90).should eq ["Slow"]
    end
  end

  it "starts nothing while another holds what was seen" do
    with_trigger_rig do |rig|
      tally = rig.note("Log")
      rig.accept(rig.counter("Count", tally))
      rig.note("Page", under: rig.trial)
      Burl::Recipe::Trigger::Seen.new("/trial.burl", File.dirname(rig.seen.path)).locked do
        rig.check(0).should be_empty
      end
      rig.check(1).should eq ["Count"]
    end
  end

  it "starts nothing more once what was seen cannot be written" do
    with_trigger_rig do |rig|
      tally = rig.note("Log")
      rig.accept(rig.counter("Count", tally))
      rig.seen = TriggerWritesStop.new("/trial.burl", File.dirname(rig.seen.path))
      page = rig.note("Page", under: rig.trial)
      rig.check(0).should eq ["Count"]
      rig.notes.set_body(page.id, "again")
      rig.check(100).should be_empty
      rig.check(200).should be_empty
      rig.ran(tally).should eq 1
    end
  end
end
