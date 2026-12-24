require "./spec_helper"
require "file_utils"

# Plan 430, slice TRIGGERLIMITS (note 2997): each triggered recipe waits its
# own time after the last change under its own watched note, and may say its
# own limits. Every `pace_` and `Pace` name is this file's own. `floor` and
# `ceiling` stand for what a recipe that says nothing gets.
private def pace_at(seconds : Float64) : Time
  Time.utc(2099, 1, 5, 10, 0, 0) + seconds.seconds
end

private class PaceRig
  getter notes : Burl::Notes
  getter trial : Burl::Note
  @seen : Burl::Recipe::Trigger::Seen

  def initialize(db, @state : String)
    @db = db.db
    @notes = Burl::Notes.new(db.db)
    @seen = Burl::Recipe::Trigger::Seen.new("/pace.burl", @state)
    @trial = @notes.create(nil, "Trial", "")
  end

  # What a new process has: nothing but the file and the state folder.
  def restart : Nil
    @notes = Burl::Notes.new(@db)
    @seen = Burl::Recipe::Trigger::Seen.new("/pace.burl", @state)
  end

  def note(title : String, under : Burl::Note? = nil) : Burl::Note
    @notes.create(under.try(&.id), title, "")
  end

  def write(note : Burl::Note, text : String) : Nil
    @notes.set_body(note.id, text)
  end

  # An accepted recipe watching `parent` that adds a line to `into` on every
  # run, with `lines` under its `Trigger:` line.
  def recipe(title : String, into : Burl::Note, *lines : String, parent : Burl::Note = @trial) : Burl::Note
    head = ["Recipe: #{title}", "  Trigger: the notes under [[#{parent.title}]] change"]
    body = (head + lines.to_a.map { |l| "  #{l}" } + ["  Add text \"ran\" to [[#{into.title}]]"]).join('\n')
    recipe = @notes.create(nil, title, body: body, format: "recipe")
    Burl::Recipe::Acceptance.new(@db, @notes, "device-a").accept!(recipe.id)
    Burl::Recipe::Trigger.accepted!(@notes, @seen, recipe)
    recipe
  end

  # A check as the window makes one, with no wait of the caller's own.
  def check(seconds : Number, floor : Int32 = 1, ceiling : Int32 = 500) : Array(String)
    acceptance = Burl::Recipe::Acceptance.new(@db, @notes, "device-a")
    log = Burl::Recipe::Trigger::RunLog.new(@db)
    Burl::Recipe::Trigger.run_due!(@notes, acceptance, log, @seen, pace_at(seconds.to_f), "device-a",
      floor: floor, ceiling: ceiling).map(&.title)
  end
end

private def with_pace_rig(&)
  state = File.tempname("trigger-wait")
  Dir.mkdir_p(state)
  begin
    with_test_db { |db| yield PaceRig.new(db, state) }
  ensure
    FileUtils.rm_rf(state)
  end
end

describe "the wait of a triggered recipe" do
  it "is 200 ms after a change when the recipe says nothing" do
    with_pace_rig do |rig|
      rig.recipe("Count", rig.note("Log"))
      rig.note("Page", under: rig.trial)
      rig.check(0).should be_empty
      rig.check(0.1).should be_empty
      rig.check(0.3).should eq ["Count"]
    end
  end

  it "is what the recipe says, counted from the last change" do
    with_pace_rig do |rig|
      rig.recipe("Count", rig.note("Log"), "Wait: 15 seconds")
      page = rig.note("Page", under: rig.trial)
      rig.check(0).should be_empty
      rig.write(page, "more")
      rig.check(10).should be_empty
      rig.check(20).should be_empty
      rig.check(26).should eq ["Count"]
      rig.check(60).should be_empty
    end
  end

  it "of 0 ms runs at the check that sees the change" do
    with_pace_rig do |rig|
      rig.recipe("Count", rig.note("Log"), "Wait: 0 ms")
      rig.note("Page", under: rig.trial)
      rig.check(0).should eq ["Count"]
    end
  end

  it "is not put off by a change under another watched note" do
    with_pace_rig do |rig|
      other = rig.note("Other")
      rig.recipe("Here", rig.note("One"), "Wait: 15 seconds")
      rig.recipe("There", rig.note("Two"), "Wait: 15 seconds", parent: other)
      rig.note("Page", under: rig.trial)
      rig.check(0).should be_empty
      rig.note("Far", under: other)
      rig.check(10).should be_empty
      rig.check(16).should eq ["Here"]
      rig.check(26).should eq ["There"]
    end
  end

  it "is each recipe's own, for two that watch one note" do
    with_pace_rig do |rig|
      rig.recipe("Soon", rig.note("One"), "Wait: 1 second")
      rig.recipe("Late", rig.note("Two"), "Wait: 30 seconds")
      rig.note("Page", under: rig.trial)
      rig.check(0).should be_empty
      rig.check(2).should eq ["Soon"]
      rig.check(31).should eq ["Late"]
    end
  end

  it "is kept by a new process" do
    with_pace_rig do |rig|
      rig.recipe("Count", rig.note("Log"), "Wait: 15 seconds")
      rig.note("Page", under: rig.trial)
      rig.check(0).should be_empty
      rig.restart
      rig.check(16).should eq ["Count"]
    end
  end

  it "ends 5 minutes after the first change for a writer that never pauses" do
    with_pace_rig do |rig|
      rig.recipe("Count", rig.note("Log"), "Wait: 15 seconds")
      page = rig.note("Page", under: rig.trial)
      cap = BurlRecipe::Trigger::WAIT_CAP.total_seconds.to_i
      (0...cap).step(10) do |second|
        rig.write(page, "change #{second}")
        rig.check(second).should be_empty
      end
      rig.write(page, "the last")
      rig.check(cap).should eq ["Count"]
    end
  end

  it "of more than 5 minutes is not cut short by that" do
    with_pace_rig do |rig|
      rig.recipe("Count", rig.note("Log"), "Wait: 10 minutes")
      rig.note("Page", under: rig.trial)
      rig.check(0).should be_empty
      rig.check(301).should be_empty
      rig.check(601).should eq ["Count"]
    end
  end
end

describe "the limits a triggered recipe says" do
  it "may run it more often than one that says nothing" do
    with_pace_rig do |rig|
      rig.recipe("Quick", rig.note("One"), "Wait: 0 ms", "Limit: once every 10 seconds")
      rig.recipe("Plain", rig.note("Two"), "Wait: 0 ms")
      page = rig.note("Page", under: rig.trial)
      rig.check(0, floor: 60).sort.should eq ["Plain", "Quick"]
      rig.write(page, "more")
      rig.check(11, floor: 60).should eq ["Quick"]
    end
  end

  it "may hold it sooner than one that says nothing" do
    with_pace_rig do |rig|
      rig.recipe("Few", rig.note("One"), "Wait: 0 ms", "Limit: 2 runs a day")
      rig.recipe("Plain", rig.note("Two"), "Wait: 0 ms")
      page = rig.note("Page", under: rig.trial)
      said = (0..2).map do |i|
        rig.write(page, "change #{i}")
        rig.check(i * 10).sort
      end
      said.should eq [["Few", "Plain"], ["Few", "Plain"], ["Plain"]]
    end
  end

  it "may let it run past what one that says nothing is held at" do
    with_pace_rig do |rig|
      rig.recipe("Many", rig.note("One"), "Wait: 0 ms", "Limit: 3 runs a day")
      page = rig.note("Page", under: rig.trial)
      said = (0..2).map do |i|
        rig.write(page, "change #{i}")
        rig.check(i * 10, ceiling: 1)
      end
      said.should eq [["Many"], ["Many"], ["Many"]]
    end
  end

  # To stop a recipe a person takes its Trigger: line out; a line that reads
  # wrong stops it too, rather than run it by numbers it did not say.
  it "start nothing while a line of them is wrong" do
    with_pace_rig do |rig|
      rig.recipe("Wrong", rig.note("One"), "Limit: 0 runs a day")
      rig.recipe("Right", rig.note("Two"), "Limit: 1 runs a day")
      rig.note("Page", under: rig.trial)
      rig.check(0).should be_empty
      rig.check(1).should eq ["Right"]
    end
  end
end
