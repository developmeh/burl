require "./spec_helper"
require "file_utils"

# Plan 430, slice TRIGGERLIMITS (note 2997): each triggered recipe waits its
# own time after the last change under its own watched note, and may say its
# own limits. Every `pace_` and `Pace` name is this file's own. `floor` and
# `ceiling` stand for what a recipe that says nothing gets.
private def pace_at(seconds : Float64) : Time
  Time.utc(2099, 1, 5, 10, 0, 0) + seconds.seconds
end

# A note keeps its time in UTC: this is the instant this computer's clock
# read what `pace_at` says.
private def pace_kept(seconds : Float64) : Time
  wall = pace_at(seconds)
  Time.local(wall.year, wall.month, wall.day, wall.hour, wall.minute, wall.second,
    nanosecond: wall.nanosecond).to_utc
end

private class PaceRig
  getter notes : Burl::Notes
  getter trial : Burl::Note
  @seen : Burl::Recipe::Trigger::Seen
  @db : Burl::Merkle::Session

  def initialize(db, @state : String)
    @db = db.db
    @notes = Burl::Notes.new(db.db)
    @seen = Burl::Recipe::Trigger::Seen.new("/pace.burl", @state)
    @trial = @notes.create(nil, "Trial", "")
  end

  # From now on `event` on the run rows is refused, until `#allow_rows`.
  def refuse_rows(event : String) : Nil
    @db.exec "CREATE TEMP TRIGGER pace_refuse BEFORE #{event} ON recipe_runs " \
             "BEGIN SELECT RAISE(ABORT, 'refused'); END"
  end

  def allow_rows : Nil
    @db.exec "DROP TRIGGER pace_refuse"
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
    keep(note, pace_kept(seconds.to_f))
  end

  # The time the note keeps, said in UTC.
  def keep(note : Burl::Note, time : Time) : Nil
    @db.exec("UPDATE notes SET updated_at = ? WHERE id = ?", time.to_s("%FT%T.%3NZ"), note.id)
  end

  # An accepted recipe watching `parent` that adds a line to `into` on every
  # run, with `lines` under its `Trigger:` line.
  def recipe(title : String, into : Burl::Note, *lines, parent : Burl::Note = @trial) : Burl::Note
    head = ["Recipe: #{title}", "  Trigger: the notes under [[#{parent.title}]] change"]
    body = (head + lines.to_a.map { |l| "  #{l}" } + ["  Add text \"ran\" to [[#{into.title}]]"]).join('\n')
    recipe = @notes.create(nil, title, body: body, format: "recipe")
    Burl::Recipe::Acceptance.new(@db, @notes, "device-a").accept!(recipe.id)
    Burl::Recipe::Trigger.accepted!(@notes, @seen, recipe)
    recipe
  end

  # The rows of a recipe's runs, oldest key first.
  def rows(recipe : Burl::Note) : Array({String, String, JSON::Any})
    @db.query_all("SELECT scheduled_for, outcome, detail FROM recipe_runs WHERE recipe_stable_id = ? ORDER BY scheduled_for",
      recipe.stable_id, as: {String, String, String}).map { |(key, outcome, detail)| {key, outcome, JSON.parse(detail)} }
  end

  # How many runs each row stands for.
  def counts(recipe : Burl::Note) : Array(Int32)
    rows(recipe).map { |(_, _, detail)| detail["count"]?.try(&.as_i) || 1 }
  end

  # The groups not yet written, by how many runs each holds.
  def open(recipe : Burl::Note) : Array(Int32)
    Burl::Recipe::Trigger.open_groups(@seen, recipe.stable_id).map(&.count)
  end

  getter seen

  def active?(recipe : Burl::Note, seconds : Number) : Bool
    Burl::Recipe::Trigger.active?(@seen, recipe.stable_id, pace_at(seconds.to_f))
  end

  def unarchive(note : Burl::Note) : Nil
    @db.exec("UPDATE notes SET archived = 0 WHERE id = ?", note.id)
  end

  def log : Burl::Recipe::Trigger::RunLog
    Burl::Recipe::Trigger::RunLog.new(@db)
  end

  def open_records(recipe : Burl::Note) : Array(Burl::Recipe::Schedule::RunRecord)
    Burl::Recipe::Trigger.open_records(@seen, recipe.stable_id, "device-a")
  end

  # A row as one from another file would arrive.
  def arrive(recipe : Burl::Note, key : String, outcome : String, detail : String) : Nil
    @db.exec("INSERT INTO recipe_runs (recipe_stable_id, scheduled_for, device, outcome, ran_at, recipe_hash, detail) " \
             "VALUES (?, ?, 'device-a', ?, ?, x'', ?)", recipe.stable_id, key, outcome, key.lchop("trigger:")[0, 19], detail)
  end

  def due(seconds : Number) : Int32
    Burl::Recipe::Trigger.due_count(@notes, Burl::Recipe::Acceptance.new(@db, @notes, "device-a"),
      Burl::Recipe::Trigger::RunLog.new(@db), @seen, pace_at(seconds.to_f), "device-a", floor: 1)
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

  # What a triggered run writes starts no triggered recipe on its computer.
  it "do not set each other off on one computer, however high" do
    with_pace_rig do |rig|
      first, second = rig.note("First"), rig.note("Second")
      a = rig.note("A", under: first)
      b = rig.note("B", under: second)
      fast = {"Wait: 0 ms", "Limit: once every 1 ms", "Limit: any number of runs a day"}
      rig.recipe("Ping", b, *fast, parent: first)
      rig.recipe("Pong", a, *fast, parent: second)
      rig.write(a, "go")
      rig.check(0).should eq ["Ping"]
      rig.check(1).should be_empty
      rig.check(100).should be_empty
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

# Runs in quick succession share one row (note 2997, "Grouped runs").
private def pace_counter(rig : PaceRig, *lines) : {Burl::Note, Burl::Note, Burl::Note}
  log = rig.note("Log")
  recipe = rig.recipe("Count", log, "Wait: 0 ms", *lines)
  {recipe, log, rig.note("Page", under: rig.trial)}
end

private def pace_runs(rig : PaceRig, page : Burl::Note, times, ceiling : Int32 = 500) : Array(String)
  times.to_a.flat_map do |at|
    rig.write(page, "change at #{at}", at: at)
    rig.check(at, ceiling: ceiling)
  end
end

describe "the history of runs in quick succession" do
  it "keeps a single run as one row, as before" do
    with_pace_rig do |rig|
      recipe, _, page = pace_counter(rig)
      pace_runs(rig, page, [0])
      rig.counts(recipe).should eq [1]
      rig.rows(recipe).first[2]["count"]?.should be_nil
      rig.open(recipe).should be_empty
    end
  end

  it "groups the runs within a minute of each other, and writes the group after a quiet minute" do
    with_pace_rig do |rig|
      recipe, _, page = pace_counter(rig)
      pace_runs(rig, page, [0, 10, 20])
      rig.counts(recipe).should eq [1]
      rig.open(recipe).should eq [2]
      rig.check(79).should be_empty
      rig.open(recipe).should eq [2]
      rig.due(81).should eq 1
      rig.check(81)
      rig.counts(recipe).should eq [1, 2]
      rig.open(recipe).should be_empty
      group = rig.rows(recipe).last[2]
      group["written"].as_i.should eq 2
      group["first"].as_s.should end_with("10:00:10.000")
      group["last"].as_s.should end_with("10:00:20.000")
      group["recent"].as_a.size.should eq 2
      rig.due(82).should eq 0
    end
  end

  it "writes a group five minutes after it began, however the runs keep coming" do
    with_pace_rig do |rig|
      recipe, _, page = pace_counter(rig)
      pace_runs(rig, page, (0..40).map(&.*(10)))
      rig.counts(recipe).should eq [1, 30]
      rig.open(recipe).should eq [10]
    end
  end

  it "writes the first failure at once, and closes the runs before it" do
    with_pace_rig do |rig|
      recipe, log, page = pace_counter(rig)
      pace_runs(rig, page, [0, 10, 20])
      Burl::Archive.archive!(rig.notes, log.id)
      pace_runs(rig, page, [30])
      rig.rows(recipe).map { |(_, outcome, _)| outcome }.should eq ["ran", "ran", "failed"]
      rig.open(recipe).should be_empty
      pace_runs(rig, page, [40, 50])
      rig.counts(recipe).should eq [1, 2, 1]
      rig.open(recipe).should eq [2]
    end
  end

  it "writes a group a closed program left, once" do
    with_pace_rig do |rig|
      recipe, _, page = pace_counter(rig)
      pace_runs(rig, page, [0, 10])
      rig.restart
      rig.check(200)
      rig.check(300)
      rig.counts(recipe).should eq [1, 1]
    end
  end

  it "keeps a group whose row is refused, and writes it at a later check" do
    with_pace_rig do |rig|
      recipe, _, page = pace_counter(rig)
      pace_runs(rig, page, [0, 10])
      rig.refuse_rows("INSERT")
      rig.check(200).should be_empty
      rig.open(recipe).should eq [1]
      rig.allow_rows
      rig.check(300)
      rig.counts(recipe).should eq [1, 1]
      rig.open(recipe).should be_empty
    end
  end

  it "goes on where the delete of a grouped run's row is refused, and deletes it later" do
    with_pace_rig do |rig|
      recipe, _, page = pace_counter(rig)
      pace_runs(rig, page, [0])
      rig.refuse_rows("DELETE")
      pace_runs(rig, page, [10]).should eq ["Count"]
      rig.allow_rows
      rig.check(200)
      rig.counts(recipe).should eq [1, 1]
    end
  end

  it "takes two runs within one second" do
    with_pace_rig do |rig|
      recipe, log, page = pace_counter(rig, "Limit: once every 1 ms")
      pace_runs(rig, page, [0.1, 0.2]).should eq ["Count", "Count"]
      rig.notes.find(log.id).not_nil!.body.lines.size.should eq 2
      rig.rows(recipe).first[0].should end_with("10:00:00.100")
    end
  end

  it "counts a day in the seen file, whatever rows say" do
    with_pace_rig do |rig|
      recipe, _, page = pace_counter(rig)
      pace_runs(rig, page, [0, 10, 20], ceiling: 3).size.should eq 3
      pace_runs(rig, page, [30], ceiling: 3).should be_empty
      rig.counts(recipe).should eq [1]
    end
  end
end

# The panel's row for a group (note 2997).
private def pace_history(rig : PaceRig, recipe : Burl::Note) : Array(Burl::Recipe::Schedule::HistoryRow)
  Burl::Recipe::Schedule.history(rig.log, recipe.stable_id, "device-a", rig.open_records(recipe))
end

describe "a group in the history panel" do
  it "says how often, from when to when, and what it wrote, before and after it is written" do
    with_pace_rig do |rig|
      recipe, _, page = pace_counter(rig)
      pace_runs(rig, page, [0, 50, 100])
      open = pace_history(rig, recipe).first
      {open.outcome, open.note, open.count}.should eq({"ran 2 times", "10:00 to 10:01, wrote 2 changes", 2})
      rig.check(300)
      pace_history(rig, recipe).first.should eq open
    end
  end

  it "counts the failures of a group, with the last reason" do
    with_pace_rig do |rig|
      recipe, log, page = pace_counter(rig)
      Burl::Archive.archive!(rig.notes, log.id)
      pace_runs(rig, page, [0, 10, 20])
      group = pace_history(rig, recipe).first
      {group.outcome, group.failed, group.count}.should eq({"failed 2 times", true, 2})
      group.note.should end_with("nothing written")
      group.reason.to_s.should start_with("line ")
    end
  end

  it "reads an arriving row's numbers with a bound and its words cleaned and cut" do
    with_pace_rig do |rig|
      recipe, _, page = pace_counter(rig)
      pace_runs(rig, page, [0])
      detail = {"count" => 10_000_000_000, "failed" => -1, "reason" => "bad\u0007" + "x" * 500, "written" => 1}.to_json
      rig.arrive(recipe, "trigger:2099-01-05T11:00:00.000", "failed", detail)
      row = pace_history(rig, recipe).first
      row.count.should eq 1
      row.reason.to_s.size.should be <= 203
      row.reason.to_s.should start_with("badx")
    end
  end
end

# security-coordinator's read of 93fabd59: a detail that does not read is one
# run, and stops nothing.
describe "a run's detail that does not read" do
  {"not json", "[1]", %({"changes": [1, ["a"]], "written": "x"}),
   %({"again": [9999999999], "changes": [[9999999999, "a"]]})}.each do |detail|
    it "stops no triggered recipe and draws as one run: #{detail}" do
      with_pace_rig do |rig|
        recipe, _, page = pace_counter(rig)
        pace_runs(rig, page, [0, 10])
        rig.arrive(recipe, "trigger:2099-01-05T10:00:10.000", "ran", detail)
        pace_runs(rig, page, [20]).should eq ["Count"]
        pace_history(rig, recipe).max_of(&.count).should be >= 1
      end
    end
  end
end

# Stop between runs (note 2997): it holds until go on.
describe "stop on a recipe that runs by itself" do
  it "starts nothing for the changes that follow, until go on" do
    with_pace_rig do |rig|
      recipe, _, page = pace_counter(rig)
      pace_runs(rig, page, [0])
      Burl::Recipe::Trigger.stop!(rig.seen, recipe).should be_true
      pace_runs(rig, page, [10, 20]).should be_empty
      rig.due(100).should eq 0
      Burl::Recipe::Trigger.go_on!(rig.seen, recipe)
      rig.check(101).should eq ["Count"]
    end
  end

  it "is not lifted by a new accept, and go on does not restart the day's count" do
    with_pace_rig do |rig|
      recipe, _, page = pace_counter(rig)
      pace_runs(rig, page, [0])
      Burl::Recipe::Trigger.stop!(rig.seen, recipe)
      Burl::Recipe::Trigger.accepted!(rig.notes, rig.seen, recipe)
      pace_runs(rig, page, [10]).should be_empty
      Burl::Recipe::Trigger.go_on!(rig.seen, recipe)
      rig.seen.read[recipe.stable_id].today.should eq 1
    end
  end

  it "is offered while changes wait or it ran within the last minute" do
    with_pace_rig do |rig|
      recipe, _, page = pace_counter(rig)
      rig.active?(recipe, 0).should be_false
      pace_runs(rig, page, [0])
      rig.active?(recipe, 30).should be_true
      rig.active?(recipe, 90).should be_false
    end
  end
end

# Paul, REVIEW 3028: held after 100 failures in a row, until go on.
describe "a recipe that keeps failing" do
  it "is held after 100 failures in a row, however high its limits, until go on" do
    with_pace_rig do |rig|
      recipe, log, page = pace_counter(rig, "Limit: any number of runs a day")
      Burl::Archive.archive!(rig.notes, log.id)
      pace_runs(rig, page, (0...100).map(&.*(2))).size.should eq 100
      pace_runs(rig, page, [200]).should be_empty
      Burl::Recipe::Trigger.failures(rig.seen, recipe.stable_id).should eq 100
      Burl::Recipe::Trigger.go_on!(rig.seen, recipe)
      rig.check(300).should eq ["Count"]
      Burl::Recipe::Trigger.failures(rig.seen, recipe.stable_id).should eq 1
    end
  end

  it "counts only failures in a row" do
    with_pace_rig do |rig|
      recipe, log, page = pace_counter(rig)
      Burl::Archive.archive!(rig.notes, log.id)
      pace_runs(rig, page, [0, 2, 4])
      rig.unarchive(log)
      pace_runs(rig, page, [6]).should eq ["Count"]
      Burl::Recipe::Trigger.failures(rig.seen, recipe.stable_id).should eq 0
    end
  end

  it "says why it is held" do
    Burl::Recipe::Trigger::Words.failing(100).should eq "held: failed 100 times in a row"
  end
end

# One arriving row that does not read stops nothing beside it.
describe "a bad row among good ones" do
  it "leaves the panel, the count, stop and the next run working" do
    with_pace_rig do |rig|
      recipe, _, page = pace_counter(rig)
      pace_runs(rig, page, [0])
      huge = %({"written": 9999999999, "changes": [[9999999999, "a"]], "again": [9999999999], "claimed": true})
      [huge, "[1]", "not json"].each_with_index do |detail, i|
        rig.arrive(recipe, "trigger:2099-01-05T09:00:0#{i}.000", "ran", detail)
      end
      pace_history(rig, recipe).map(&.written).sum.should eq 1
      rig.log.landed(recipe.stable_id, "trigger:2099-01-05T09:00:00.000", "device-a").should eq 0
      rig.seen.read[recipe.stable_id].today.should eq 1
      Burl::Recipe::Trigger.stop!(rig.seen, recipe).should be_true
      Burl::Recipe::Trigger.go_on!(rig.seen, recipe)
      pace_runs(rig, page, [100]).should eq ["Count"]
    end
  end
end

# A check is given the wall clock of this computer's zone, and a note keeps
# its time in UTC: the wait must be the same either side of it.
private def pace_in_zone(hours : Int32, &)
  was = Time::Location.local
  Time::Location.local = Time::Location.fixed(hours * 3600)
  begin
    yield
  ensure
    Time::Location.local = was
  end
end

describe "the wait in a zone that is not UTC" do
  {2, -5}.each do |hours|
    it "is still counted from the change, at UTC#{hours > 0 ? "+" : ""}#{hours}" do
      pace_in_zone(hours) do
        with_pace_rig do |rig|
          rig.recipe("Count", rig.note("Log"), "Wait: 15 seconds")
          # Made when this zone's clock read 10:00:00.
          rig.keep(rig.note("Page", under: rig.trial), pace_at(-hours * 3600.0))
          rig.check(14).should be_empty
          rig.check(16).should eq ["Count"]
        end
      end
    end
  end
end

# The line under a triggered recipe's history (burl-coordinator, note 2997):
# a failed run does not stop it, the next change runs it again.
describe "the line under a failed triggered run" do
  it "says the next change runs it again, once, of the newest, unless it is held or stopped" do
    with_pace_rig do |rig|
      recipe = rig.recipe("Count", rig.note("Log"))
      rig.arrive(recipe, "trigger:2099-01-05T09:00:00.000", "failed", %({"reason": "line 5: gone", "written": 0}))
      rig.arrive(recipe, "trigger:2099-01-05T10:00:00.000", "failed", %({"reason": "line 3: gone", "written": 0}))
      rows = pace_history(rig, recipe)
      Burl::Recipe::Schedule.history_notes(rows).should eq ["Last failed at line 3; nothing was written. The next change runs it again."]
      Burl::Recipe::Schedule.history_notes(rows, held: true).should eq ["Last failed at line 3; nothing was written."]
    end
  end
end
