require "./spec_helper"
require "file_utils"
require "../src/burl/recipe_timer"

# Plan 430, slice TRIGGER: a `Trigger:` line starts its recipe when the notes
# under the watched one change (notes 2871 and 2976). Each "no" stands beside
# a case that starts. Every `trigger_` name is this file's own.

private TRIGGER_HASH = "ab" * 32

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
  getter db : Burl::Merkle::Session
  property seen : Burl::Recipe::Trigger::Seen

  def initialize(db, @state : String)
    @db = db.db
    @notes = Burl::Notes.new(db.db)
    @acceptance = Burl::Recipe::Acceptance.new(db.db, @notes, "device-a")
    @log = Burl::Recipe::Trigger::RunLog.new(db.db)
    @seen = Burl::Recipe::Trigger::Seen.new("/trial.burl", @state)
    @trial = @notes.create(nil, "Trial", "")
  end

  # What a new process has: nothing but the file and the state folder.
  def restart : Nil
    @notes = Burl::Notes.new(@db)
    @acceptance = Burl::Recipe::Acceptance.new(@db, @notes, "device-a")
    @log = Burl::Recipe::Trigger::RunLog.new(@db)
    @seen = Burl::Recipe::Trigger::Seen.new("/trial.burl", @state)
  end

  def note(title : String, body : String = "", under : Burl::Note? = nil) : Burl::Note
    @notes.create(under.try(&.id), title, body)
  end

  # A recipe watching `parent` that adds a line to `into` each time it runs.
  def counter(title : String, into : Burl::Note, parent : Burl::Note = @trial) : Burl::Note
    @notes.create(nil, title, body: "Recipe: #{title}\n  Trigger: the notes under [[#{parent.title}]] change\n" \
                                    "  Add text \"ran\" to [[#{into.title}]]", format: "recipe")
  end

  # Makes the `Trigger:` line of a `.counter` recipe name `parent`.
  def watch(recipe : Burl::Note, parent : Burl::Note) : Nil
    body = @notes.find(recipe.id).not_nil!.body.sub(/under \[\[[^\]]+\]\]/, "under [[#{parent.title}]]")
    @notes.set_body(recipe.id, body)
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

  def by(author : String, host : String, &)
    was = @notes
    @notes = Burl::Notes.new(@db, writer: Burl::Attribution::Writer.new(author, "mcp", host))
    begin
      yield
    ensure
      @notes = was
    end
  end

  # The newest row's detail, and the changes it names.
  def detail(recipe : Burl::Note) : JSON::Any
    JSON.parse(@log.list(recipe.stable_id).first.detail)
  end

  def because(recipe : Burl::Note) : Array(JSON::Any)
    detail(recipe)["because"]["changes"].as_a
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
        .should eq [{"trigger:2099-01-05T10:00:00.000", "ran"}]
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

  # Only a person's "go on" ends a hold, which is not built: the words and
  # what it does wait (REVIEW 2982).
  it "is held after the day's ceiling of runs that wrote, the next day too, though accepted again" do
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
      rig.check(86_410, floor: 1, ceiling: 2).should be_empty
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

  # What the window does: its own pass takes the runs, so a run it has to
  # finish later is recorded and taken as seen when it ends.
  it "starts through a caller's pass, and takes a run finished later as seen" do
    with_trigger_rig do |rig|
      out_note = rig.note("Out", under: rig.trial)
      recipe = rig.counter("Count", out_note)
      rig.accept(recipe)
      rig.note("Page", under: rig.trial)
      pass = Burl::Recipe::Schedule::Pass.new
      done = Burl::Recipe::Trigger.run_due!(rig.notes, rig.acceptance, rig.log, rig.seen, trigger_at(0), "device-a",
        pass: pass)
      done.map(&.title).should eq ["Count"]
      pass.take_done!.should be_empty
      rig.check(100).should be_empty
    end
  end

  it "takes what a finished run wrote as seen when told of it" do
    with_trigger_rig do |rig|
      into = rig.note("Into", under: rig.trial)
      rig.accept(rig.counter("Count", into))
      rig.notes.set_body(into.id, "written by a run the window finished")
      done = Burl::Recipe::Schedule::Done.new("Count", "trigger:2099-01-05T10:00:00.000", "ran", 1, nil, wrote: [into.id])
      Burl::Recipe::Trigger.settle(rig.notes, rig.log, rig.seen, [done], trigger_at(0), "device-a")
      rig.check(100).should be_empty
    end
  end

  it "leaves no row for a triggered run that changed nothing, whichever log records it" do
    with_trigger_rig do |rig|
      plain = Burl::Recipe::Schedule::TableRunLog.new(rig.db)
      plain.claim!("r", "trigger:2099-01-05T10:00:00", "device-a", "2099-01-05T10:00", TRIGGER_HASH)
      plain.record!(Burl::Recipe::Schedule::RunRecord.new("r", "trigger:2099-01-05T10:00:00", "device-a", "ran",
        "2099-01-05T10:00", %({"written": 0})), TRIGGER_HASH)
      plain.claim!("r", "2099-01-05T07:00", "device-a", "2099-01-05T10:00", TRIGGER_HASH)
      plain.record!(Burl::Recipe::Schedule::RunRecord.new("r", "2099-01-05T07:00", "device-a", "ran",
        "2099-01-05T10:00", %({"written": 0})), TRIGGER_HASH)
      plain.list("r").map(&.scheduled_for).should eq ["2099-01-05T07:00"]
    end
  end

  # security-coordinator, 2026-12-24: the floor, the day's count and the hold
  # belong to the recipe, not to the note its `Trigger:` line names.
  it "stays held when its line comes to name another note" do
    with_trigger_rig do |rig|
      into = rig.note("Log")
      other = rig.note("Other")
      recipe = rig.counter("Count", into)
      rig.accept(recipe)
      rig.note("Page", under: rig.trial)
      rig.check(0, floor: 1, ceiling: 1).should eq ["Count"]
      rig.watch(recipe, other)
      rig.accept(recipe)
      rig.note("Under other", under: other)
      rig.check(100, floor: 1, ceiling: 1).should be_empty
      rig.check(86_400, floor: 1, ceiling: 1).should be_empty
    end
  end

  it "takes what is under a newly named note as seen, and keeps its floor" do
    with_trigger_rig do |rig|
      into = rig.note("Log")
      other = rig.note("Other")
      recipe = rig.counter("Count", into)
      rig.accept(recipe)
      rig.note("Page", under: rig.trial)
      rig.check(0).should eq ["Count"]
      rig.note("Already there", under: other)
      rig.watch(recipe, other)
      rig.acceptance.accept!(recipe.id)
      rig.check(10).should be_empty
      rig.note("Under other", under: other)
      rig.check(20).should be_empty
      rig.watch(recipe, rig.trial)
      rig.acceptance.accept!(recipe.id)
      rig.check(30).should be_empty
      rig.note("Second", under: rig.trial)
      rig.check(40).should be_empty
      rig.check(70).should eq ["Count"]
      rig.ran(into).should eq 2
    end
  end

  # A write of one recipe starts no other in the same check.
  it "does not start a recipe again for what another wrote in the same check" do
    with_trigger_rig do |rig|
      page = rig.note("Page", under: rig.trial)
      into = rig.note("Log")
      rig.accept(rig.counter("Writer", page))
      rig.accept(rig.counter("Reader", into))
      rig.notes.set_body(page.id, "by a person")
      rig.check(0).should eq ["Writer", "Reader"]
      rig.check(100).should be_empty
      rig.ran(into).should eq 1
    end
  end

  it "does not start it again for that when what was seen is lost" do
    with_trigger_rig do |rig|
      page = rig.note("Page", under: rig.trial)
      into = rig.note("Log")
      rig.accept(rig.counter("Writer", page))
      rig.accept(rig.counter("Reader", into))
      File.delete(rig.seen.path)
      rig.check(0).should eq ["Writer", "Reader"]
      rig.check(100).should be_empty
    end
  end

  # A run that fails counts toward the day's ceiling as one that writes does,
  # so one that always fails cannot fill the history.
  it "is held after the day's ceiling of runs that failed" do
    with_trigger_rig do |rig|
      broken = rig.notes.create(nil, "Broken", body: "Recipe: Broken\n  Trigger: the notes under [[Trial]] change\n" \
                                                     "  Archive [[Nowhere]]", format: "recipe")
      rig.accept(broken)
      3.times do |i|
        rig.note("Page #{i}", under: rig.trial)
        rig.check(i * 10, floor: 1, ceiling: 2)
      end
      rig.rows(broken).should eq ["failed"]
      rig.seen.read[broken.stable_id].today.should eq 2
    end
  end

  # The count is the seen file's alone: a row can arrive from another file.
  it "lifts the hold, with its count, when what was seen is lost" do
    with_trigger_rig do |rig|
      into = rig.note("Log")
      recipe = rig.counter("Count", into)
      rig.accept(recipe)
      rig.note("Page", under: rig.trial)
      rig.check(0, floor: 1, ceiling: 1).should eq ["Count"]
      File.delete(rig.seen.path)
      rig.seen.read[recipe.stable_id]?.should be_nil
      rig.note("Second", under: rig.trial)
      rig.check(10, floor: 1, ceiling: 1).should eq ["Count"]
    end
  end

  # The run that reaches the ceiling holds the recipe itself: a check the
  # same day is not needed for it to stay held the next.
  it "is held the next day by the run that reached the ceiling, with no check between" do
    with_trigger_rig do |rig|
      into = rig.note("Log")
      recipe = rig.counter("Count", into)
      rig.accept(recipe)
      rig.note("Page", under: rig.trial)
      rig.check(0, floor: 1, ceiling: 1).should eq ["Count"]
      rig.note("Second", under: rig.trial)
      rig.check(86_400, floor: 1, ceiling: 1).should be_empty
      rig.seen.read[recipe.stable_id].held_on.should eq "2099-01-05"
      Burl::Recipe::Trigger.go_on!(rig.seen, recipe)
      rig.check(86_420, floor: 1, ceiling: 1).should eq ["Count"]
    end
  end

  # A person's "go on", as REVIEW 2982 recommends it: the changes that waited
  # run, and the day's count starts again.
  it "runs what waited and counts afresh when a person says go on" do
    with_trigger_rig do |rig|
      into = rig.note("Log")
      recipe = rig.counter("Count", into)
      rig.accept(recipe)
      rig.note("Page", under: rig.trial)
      rig.check(0, floor: 1, ceiling: 1).should eq ["Count"]
      rig.note("Waiting", under: rig.trial)
      rig.check(10, floor: 1, ceiling: 1).should be_empty
      Burl::Recipe::Trigger.go_on!(rig.seen, recipe)
      rig.check(100, floor: 1, ceiling: 1).should eq ["Count"]
      rig.note("Third", under: rig.trial)
      rig.check(200, floor: 1, ceiling: 1).should be_empty
      rig.ran(into).should eq 2
    end
  end

  # security-coordinator: a change put back is owed nothing any more.
  it "takes a later write of a note as seen once the change on it was put back" do
    with_trigger_rig do |rig|
      page = rig.note("Page", under: rig.trial)
      elsewhere = rig.note("Elsewhere")
      into = rig.note("Log")
      rig.accept(rig.counter("Reader", into))
      rig.note("First", under: rig.trial)
      rig.check(0).should eq ["Reader"]
      rig.notes.set_body(page.id, "by a person")
      rig.check(10).should be_empty
      rig.notes.set_body(page.id, "")
      rig.check(20).should be_empty
      rig.accept(rig.counter("Writer", page, elsewhere))
      rig.note("Under elsewhere", under: elsewhere)
      rig.check(100).should eq ["Writer"]
      rig.check(200).should be_empty
    end
  end

  # A window with no triggered recipe leaves nothing in the state folder.
  it "keeps no file when no accepted recipe has a Trigger: line" do
    with_trigger_rig do |rig|
      plain = rig.notes.create(nil, "Plain", body: "Recipe: Plain\n  Archive [[Trial]]", format: "recipe")
      rig.accept(plain)
      rig.check(0).should be_empty
      Dir.children(File.dirname(rig.seen.path)).should be_empty
    end
  end

  # A run handed back before it wrote anything is due again, floor kept.
  it "runs again when its run was handed back, though nothing changed since" do
    with_trigger_rig do |rig|
      into = rig.note("Log")
      recipe = rig.counter("Count", into)
      rig.accept(recipe)
      rig.note("Page", under: rig.trial)
      rig.check(0).should eq ["Count"]
      Burl::Recipe::Trigger.again!(rig.seen, recipe.stable_id)
      rig.check(10).should be_empty
      rig.check(70).should eq ["Count"]
      rig.check(200).should be_empty
    end
  end

  # A triggered run's occurrence reads as the time it is in the footer's
  # words and in the history, and sorts among the others by it.
  it "is told and listed by the time of its run" do
    done = Burl::Recipe::Schedule::Done.new("Count", "trigger:2099-01-05T07:03:12", "ran", 1, nil)
    Burl::RecipeTimer::Notice.due_check_text([done]).should eq "Ran Count (07:03)"

    log = Burl::Recipe::Schedule::MemoryRunLog.new
    log.add(Burl::Recipe::Schedule::RunRecord.new("r", "2099-01-06T07:00", "a", "ran",
      "2099-01-06T07:00", %({"written":1})))
    log.add(Burl::Recipe::Schedule::RunRecord.new("r", "trigger:2099-01-05T07:03:12", "a", "ran",
      "2099-01-05T07:03", %({"written":1})))
    rows = Burl::Recipe::Schedule.history(log, "r", "a")
    rows.map(&.occurrence).should eq ["Tue 2099-01-06 07:00", "Mon 2099-01-05 07:03"]
    rows.map(&.day).should eq ["Tue 6 Jan", "Mon 5 Jan"]
  end

  it "does not start a recipe that is in Deleted, though one beside it starts" do
    with_trigger_rig do |rig|
      into = rig.note("Log")
      kept = rig.counter("Kept", into)
      gone = rig.counter("Gone", into)
      rig.accept(kept)
      rig.accept(gone)
      Burl::Deleted.trash!(rig.notes, gone.id)
      rig.note("Page", under: rig.trial)
      rig.check(0).should eq ["Kept"]
    end
  end

  # The hold and the count are on disk, so a timer started afresh keeps them.
  it "keeps the ceiling and its hold over a restart" do
    with_trigger_rig do |rig|
      into = rig.note("Log")
      rig.accept(rig.counter("Count", into))
      rig.note("Page", under: rig.trial)
      rig.check(0, floor: 1, ceiling: 1).should eq ["Count"]
      rig.restart
      rig.note("Second", under: rig.trial)
      rig.check(10, floor: 1, ceiling: 1).should be_empty
      rig.restart
      rig.check(86_400, floor: 1, ceiling: 1).should be_empty
      rig.ran(into).should eq 1
    end
  end

  # Condition c (security-coordinator): the run's row says what changed and
  # whose write it was. No writer is better than a wrong one.
  it "records who wrote the text a run started for" do
    with_trigger_rig do |rig|
      recipe = rig.counter("Count", rig.note("Log"))
      rig.accept(recipe)
      rig.by("an agent", "studio") { rig.note("Page", "hi", under: rig.trial) }
      rig.check(0).should eq ["Count"]
      change = rig.because(recipe).first
      change["kind"].should eq "added"
      writer = change["writer"]
      {writer["client"].as_s, writer["author"].as_s, writer["host"].as_s, writer["here"].as_bool}
        .should eq({"mcp", "an agent", "studio", false})
    end
  end

  it "says a write was made here only when nothing has synced since" do
    with_trigger_rig do |rig|
      recipe = rig.counter("Count", rig.note("Log"))
      rig.accept(recipe)
      here = Burl::Attribution.host
      rig.by("me", here) { rig.note("Page", "hi", under: rig.trial) }
      rig.check(0).should eq ["Count"]
      rig.because(recipe).first["writer"]["here"].as_bool.should be_true
      rig.db.exec("INSERT INTO imports (import_id, source_kind, fork_root, theirs_root, pre_import_root) " \
                  "VALUES ('one', 'copy', x'00', x'00', x'00')")
      rig.by("me", here) { rig.note("Second", "hi", under: rig.trial) }
      rig.check(100).should eq ["Count"]
      rig.because(recipe).first["writer"]["here"].as_bool.should be_false
    end
  end

  it "names no writer for a rename or a removal, though the text had one" do
    with_trigger_rig do |rig|
      recipe = rig.counter("Count", rig.note("Log"))
      page = rig.by("an agent", "studio") { rig.note("Page", "hi", under: rig.trial) }
      rig.accept(recipe)
      rig.notes.rename(page.id, "Renamed")
      rig.check(0).should eq ["Count"]
      change = rig.because(recipe).first
      {change["kind"].as_s, change["writer"].raw}.should eq({"name or place", nil})
      Burl::Deleted.trash!(rig.notes, page.id)
      # A removal keeps no time, so its wait is counted from this look.
      rig.check(100).should be_empty
      rig.check(101).should eq ["Count"]
      change = rig.because(recipe).first
      {change["kind"].as_s, change["writer"].raw}.should eq({"removed", nil})
    end
  end

  it "lists five changes and counts the rest" do
    with_trigger_rig do |rig|
      recipe = rig.counter("Count", rig.note("Log"))
      rig.accept(recipe)
      7.times { |i| rig.note("Page #{i}", under: rig.trial) }
      rig.check(0).should eq ["Count"]
      rig.because(recipe).size.should eq 5
      rig.detail(recipe)["because"]["more"].as_i.should eq 2
    end
  end
end

# security-coordinator's asks on 03c349b1.
private class NoReasonLog < Burl::Recipe::Trigger::RunLog
  def because!(recipe_stable_id : String, scheduled_for : String, device : String,
               because : Burl::Recipe::Trigger::Seen::Because) : Nil
    raise DB::Error.new("database is locked")
  end
end

private def edit_seen(rig : TriggerRig, &) : Nil
  entries = rig.seen.read
  entries.each_value { |entry| yield entry }
  rig.seen.write(entries)
end

describe "whose write a triggered run's row vouches for" do
  # A whole pull renames another file over this one. The other computer may
  # have this one's name, and it adds no imports row.
  it "does not say here once the notebook file was replaced, and says it cannot tell" do
    with_trigger_rig do |rig|
      recipe = rig.counter("Count", rig.note("Log"))
      rig.accept(recipe)
      edit_seen(rig) { |entry| entry.file = "0:0" }
      rig.by("me", Burl::Attribution.host) { rig.note("Page", "hi", under: rig.trial) }
      rig.check(0).should eq ["Count"]
      writer = rig.because(recipe).first["writer"]
      {writer["here"].as_bool, writer["unsure"].as_bool}.should eq({false, true})
    end
  end

  it "tells one file from another renamed over it" do
    path = File.tempname("trigger-file")
    begin
      File.write(path, "one")
      was = Burl::Recipe::Trigger.file_id(path)
      was.should_not be_nil
      File.write("#{path}.new", "one")
      File.rename("#{path}.new", path)
      Burl::Recipe::Trigger.file_id(path).should_not eq was
    ensure
      File.delete?(path)
    end
  end

  it "is not unsure of a write another computer's name is on" do
    with_trigger_rig do |rig|
      recipe = rig.counter("Count", rig.note("Log"))
      rig.accept(recipe)
      rig.by("an agent", "elsewhere") { rig.note("Page", "hi", under: rig.trial) }
      rig.check(0).should eq ["Count"]
      rig.because(recipe).first["writer"]["unsure"].as_bool.should be_false
    end
  end
end

# Note 3044: a run across the notebook keeps every other writer out while it
# holds the write, so the next one waits by how long that was.
describe "a triggered recipe that finds across the notebook" do
  it "waits several times what its last run held the notebook before it starts again" do
    with_trigger_rig do |rig|
      rig.note("Log")
      recipe = rig.notes.create(nil, "Look", body: "Recipe: Look\n  Trigger: the notes under [[Trial]] change\n" \
                                                   "  Find note linking to [[Log]] as pages\n  Add text \"ran\" to [[Log]]", format: "recipe")
      rig.accept(recipe)
      rig.note("Page", under: rig.trial)
      rig.check(0, floor: 0).should eq ["Look"]
      rig.seen.read[recipe.stable_id].kept_ms.should be > 0
      rig.note("Other", under: rig.trial)
      rig.check(0, floor: 0).should be_empty
      rig.check(100, floor: 0).should eq ["Look"]
    end
  end
end

describe "a triggered run whose row cannot take its reason" do
  it "keeps what was seen all the same, so its own write starts nothing" do
    with_trigger_rig do |rig|
      into = rig.note("Under", under: rig.trial)
      rig.accept(rig.counter("Count", into))
      rig.note("Page", under: rig.trial)
      log = NoReasonLog.new(rig.db)
      Burl::Recipe::Trigger.run_due!(rig.notes, rig.acceptance, log, rig.seen, trigger_at(0), "device-a",
        floor: 1, ceiling: 500).size.should eq 1
      rig.check(100).should be_empty
      rig.ran(into).should eq 1
    end
  end
end

describe "a triggered recipe whose watched note is put away" do
  it "starts nothing while the note is archived, and loses no change" do
    with_trigger_rig do |rig|
      into = rig.note("Log")
      rig.accept(rig.counter("Count", into))
      rig.note("Page", under: rig.trial)
      rig.notes.set_archived(rig.trial.id, true)
      rig.check(0).should be_empty
      rig.notes.set_archived(rig.trial.id, false)
      rig.check(100).should eq ["Count"]
    end
  end

  it "starts nothing while the note is in Deleted, and loses no change" do
    with_trigger_rig do |rig|
      into = rig.note("Log")
      rig.accept(rig.counter("Count", into))
      rig.note("Page", under: rig.trial)
      Burl::Deleted.trash!(rig.notes, rig.trial.id)
      rig.check(0).should be_empty
      Burl::Deleted.restore!(rig.notes, rig.trial.id)
      rig.check(100).should eq ["Count"]
    end
  end

  it "keeps a hold though the recipe is accepted again while the note is archived" do
    with_trigger_rig do |rig|
      recipe = rig.counter("Count", rig.note("Log"))
      rig.accept(recipe)
      edit_seen(rig) { |entry| entry.held_on = "2099-01-05" }
      rig.notes.set_archived(rig.trial.id, true)
      rig.accept(recipe)
      rig.seen.read[recipe.stable_id].held_on.should eq "2099-01-05"
    end
  end
end

describe "go on for a recipe that is not held" do
  it "does not start the day's count again" do
    with_trigger_rig do |rig|
      into = rig.note("Log")
      recipe = rig.counter("Count", into)
      rig.accept(recipe)
      rig.note("Page", under: rig.trial)
      rig.check(0, floor: 1, ceiling: 2).should eq ["Count"]
      Burl::Recipe::Trigger.go_on!(rig.seen, recipe)
      rig.seen.read[recipe.stable_id].today.should eq 1
    end
  end
end

# A process that set no identity store cannot check a signature, and the name
# alone must not stand in for it.
describe "a signed write seen by a process with no identity store" do
  # Predicted: unsigned, the write is this computer's; with a key named on it,
  # there is nothing to check the key against, so it is unsure.
  it "does not say the write was made here" do
    saved = Burl::Attribution.identity
    Burl::Attribution.identity = nil
    begin
      with_trigger_rig do |rig|
        recipe = rig.counter("Count", rig.note("Log"))
        rig.accept(recipe)
        rig.by("me", Burl::Attribution.host) { rig.note("Page", "hi", under: rig.trial) }
        # Nothing reads the signature here; the table wants one beside a key.
        rig.db.exec("UPDATE attribution_writes SET key_fingerprint = 'SHA256:a-key', signature = x'00' " \
                    "WHERE author = 'me'")
        rig.check(0).should eq ["Count"]
        writer = rig.because(recipe).first["writer"]
        {writer["here"].as_bool, writer["unsure"].as_bool}.should eq({false, true})
      end
    ensure
      Burl::Attribution.identity = saved
    end
  end
end
