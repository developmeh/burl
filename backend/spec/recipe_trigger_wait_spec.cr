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

  # A note made, or written, `at` that many seconds: the time the note itself
  # keeps, which is what a wait is counted from.
  def note(title : String, under : Burl::Note? = nil, at : Number = 0) : Burl::Note
    note = @notes.create(under.try(&.id), title, "")
    stamp(note, at)
    note
  end

  def write(note : Burl::Note, text : String, at : Number = 0) : Nil
    @notes.set_body(note.id, text)
    stamp(note, at)
  end

  def remove(note : Burl::Note) : Nil
    @notes.delete(note.id)
  end

  private def stamp(note : Burl::Note, seconds : Number) : Nil
    @db.exec("UPDATE notes SET updated_at = ? WHERE id = ?", pace_at(seconds.to_f).to_s("%FT%T.%3NZ"), note.id)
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
      rig.write(page, "more", at: 10)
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
      rig.note("Far", under: other, at: 10)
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
        rig.write(page, "change #{second}", at: second)
        rig.check(second).should be_empty
      end
      rig.write(page, "the last", at: cap)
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

# With burl closed the timer looks now and then: a change it sees for the first
# time may be long past its wait.
describe "where a triggered recipe's wait is counted from" do
  it "is when the change was made, so an old one is due at the first look" do
    with_pace_rig do |rig|
      rig.recipe("Count", rig.note("Log"), "Wait: 15 seconds")
      rig.note("Page", under: rig.trial, at: 0)
      rig.check(180).should eq ["Count"]
    end
  end

  it "is waited for still when the change was made just now" do
    with_pace_rig do |rig|
      rig.recipe("Count", rig.note("Log"), "Wait: 15 seconds")
      rig.note("Page", under: rig.trial, at: 170)
      rig.check(180).should be_empty
      rig.check(186).should eq ["Count"]
    end
  end

  it "is when it was seen for a time still to come, as another computer's clock gives" do
    with_pace_rig do |rig|
      rig.recipe("Count", rig.note("Log"), "Wait: 15 seconds")
      rig.note("Page", under: rig.trial, at: 3600)
      rig.check(0).should be_empty
      rig.check(16).should eq ["Count"]
    end
  end

  it "is when it was seen for a change with no time of its own, a note gone" do
    with_pace_rig do |rig|
      page = rig.note("Page", under: rig.trial)
      rig.recipe("Count", rig.note("Log"), "Wait: 15 seconds")
      rig.remove(page)
      rig.check(180).should be_empty
      rig.check(196).should eq ["Count"]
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
      rig.write(page, "more", at: 11)
      rig.check(11, floor: 60).should eq ["Quick"]
    end
  end

  it "may hold it sooner than one that says nothing" do
    with_pace_rig do |rig|
      rig.recipe("Few", rig.note("One"), "Wait: 0 ms", "Limit: 2 runs a day")
      rig.recipe("Plain", rig.note("Two"), "Wait: 0 ms")
      page = rig.note("Page", under: rig.trial)
      said = (0..2).map do |i|
        rig.write(page, "change #{i}", at: i * 10)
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
        rig.write(page, "change #{i}", at: i * 10)
        rig.check(i * 10, ceiling: 1)
      end
      said.should eq [["Many"], ["Many"], ["Many"]]
    end
  end

  # Paul, REVIEW 2998: as far as it likes.
  it "may run it every millisecond, any number of times a day" do
    with_pace_rig do |rig|
      rig.recipe("Loud", rig.note("One"), "Wait: 0 ms", "Limit: once every 1 ms", "Limit: any number of runs a day")
      page = rig.note("Page", under: rig.trial)
      said = (0..2).map do |i|
        rig.write(page, "change #{i}", at: i * 0.01)
        rig.check(i * 0.01, floor: 60, ceiling: 1)
      end
      said.should eq [["Loud"], ["Loud"], ["Loud"]]
    end
  end

  # security-coordinator, note 2997: the numbers are part of what is accepted.
  it "ask for a new accept when one is changed" do
    with_pace_rig do |rig|
      recipe = rig.recipe("Count", rig.note("Log"), "Wait: 0 ms", "Limit: 20 runs a day")
      rig.notes.set_body(recipe.id, recipe.body.sub("20 runs", "any number of runs"))
      rig.note("Page", under: rig.trial)
      rig.check(0).should be_empty
    end
  end

  it "start each of two that set each other off once in a check" do
    with_pace_rig do |rig|
      first, second = rig.note("First"), rig.note("Second")
      a = rig.note("A", under: first)
      b = rig.note("B", under: second)
      fast = {"Wait: 0 ms", "Limit: once every 1 ms", "Limit: any number of runs a day"}
      rig.recipe("Ping", b, *fast, parent: first)
      rig.recipe("Pong", a, *fast, parent: second)
      rig.write(a, "go")
      rig.check(0).should eq ["Ping"]
      rig.check(1).should eq ["Pong"]
      rig.check(2).should eq ["Ping"]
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
