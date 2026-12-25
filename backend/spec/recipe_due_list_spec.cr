require "./spec_helper"

# A due check in two parts (`Burl::Recipe::DueList`): what is due is found
# over one read of the notebook, which a window makes off its frame, and
# each run lands later, one a call. Before a run its recipe, the verb notes
# it reaches, its accept and its line are read again by id; a run whose read
# is old runs nothing. Every `dl_` and `Dl` name is this file's own.

# A notebook that counts how often every note is read.
private class DlNotes < Burl::Notes
  getter alls = 0

  def all(including_views : Bool = false) : Array(Burl::Note)
    @alls += 1
    super
  end
end

private DL_NOW = Time.utc(2099, 1, 5, 7, 1)

# A log that hands over once a run has claimed, in the middle of a landing.
private class DlLog < Burl::Recipe::Schedule::TableRunLog
  property after_claim : Proc(Nil)? = nil

  def claim!(recipe_stable_id : String, scheduled_for : String, device : String,
             ran_at : String, recipe_hash : String) : Bool
    super.tap { @after_claim.try(&.call) }
  end
end

private record DlWorld, db : Burl::Database, notes : DlNotes, acceptance : Burl::Recipe::Acceptance,
  log : Burl::Recipe::Schedule::TableRunLog, recipe : Burl::Note, log_note : Burl::Note do
  def read(now : Time = DL_NOW) : Burl::Recipe::DueList
    Burl::Recipe::DueList.read(notes, acceptance, log, now, "device-a")
  end

  def land(list : Burl::Recipe::DueList, now : Time = DL_NOW) : Burl::Recipe::DueList::Landed
    list.land_next!(notes, acceptance, log, now, Burl::Recipe::Schedule::Pass.new)
  end

  # Lands until the list is used up or stale, and says how each call ended.
  def land_all(list : Burl::Recipe::DueList) : Array(Burl::Recipe::DueList::Landed)
    ended = [] of Burl::Recipe::DueList::Landed
    loop do
      ended << land(list)
      return ended unless ended.last.ran?
    end
  end

  # A todo list this computer wrote, with a line due for each of `dates`.
  def lines(*dates : String) : Burl::Note
    body = dates.map { |date| "Do [[Count]] due:#{date}" }.join('\n')
    todo = notes.create(nil, "Chores", body, format: "todotxt")
    spec_typed!(notes, acceptance, todo.id)
    todo
  end

  def body(note : Burl::Note) : String
    notes.find(note.id).not_nil!.body
  end

  def runs : Int32
    body(log_note).scan("ran").size
  end

  def rows : Int64
    db.db.scalar("SELECT count(*) FROM recipe_runs").as(Int64)
  end

  # Another program writes: a second handle on the same file.
  def elsewhere : Nil
    other = Burl::Database.open(db.path)
    begin
      Burl::Notes.new(other.db).create(nil, "Elsewhere")
    ensure
      other.close
    end
  end
end

private def dl_world(head : String = "", &)
  with_test_db do |db|
    notes = DlNotes.new(db.db)
    log_note = notes.create(nil, "Log")
    acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
    recipe = notes.create(nil, "Count", "Recipe: Count\n#{head}  Add text \"ran\" to [[Log]]", format: "recipe")
    acceptance.accept!(recipe.id).should be_true
    yield DlWorld.new(db, notes, acceptance, Burl::Recipe::Schedule::TableRunLog.new(db.db), recipe, log_note)
  end
end

private DL_DAILY = "  Schedule: every day at 07:00\n"

describe "a due list" do
  it "holds the scheduled occurrence and then the due lines, found over one read of the notebook" do
    dl_world(DL_DAILY) do |w|
      w.lines("2099-01-03", "2099-01-04")
      before = w.notes.alls
      w.read.size.should eq(3)
      (w.notes.alls - before).should eq(1)
      w.runs.should eq(0)
      w.rows.should eq(0)
    end
  end

  it "runs one a call, and reads every note again for none of them" do
    dl_world do |w|
      todo = w.lines("2099-01-03", "2099-01-04", "2099-01-05")
      list = w.read
      before = w.notes.alls
      w.land(list).ran?.should be_true
      w.runs.should eq(1)
      w.body(todo).lines.count(&.starts_with?("x ")).should eq(1)
      w.land_all(list).should eq([Burl::Recipe::DueList::Landed::Ran, Burl::Recipe::DueList::Landed::Ran,
                                  Burl::Recipe::DueList::Landed::Done])
      w.runs.should eq(3)
      (w.notes.alls - before).should eq(0)
    end
  end

  {"its line was ticked"           => ->(w : DlWorld, todo : Burl::Note) { w.notes.set_body(todo.id, "x #{w.body(todo)}"); nil },
   "the recipe was edited"         => ->(w : DlWorld, _todo : Burl::Note) { w.notes.set_body(w.recipe.id, "#{w.recipe.body}\n  Add text \"more\" to [[Log]]"); nil },
   "the accept was withdrawn"      => ->(w : DlWorld, _todo : Burl::Note) { w.db.db.exec("DELETE FROM recipe_acceptance WHERE note_stable_id = ?", w.recipe.stable_id); nil },
   "the recipe was put in Archive" => ->(w : DlWorld, _todo : Burl::Note) { w.notes.set_archived(w.recipe.id, true); nil },
  }.each do |what, change|
    it "runs nothing when, since the read, #{what}" do
      dl_world do |w|
        todo = w.lines("2099-01-05")
        list = w.read
        change.call(w, todo)
        w.land(list).ran?.should be_false
        w.runs.should eq(0)
        w.rows.should eq(0)
      end
    end
  end

  it "runs nothing once another program has written" do
    dl_world do |w|
      w.lines("2099-01-05")
      list = w.read
      w.elsewhere
      w.land(list).should eq(Burl::Recipe::DueList::Landed::Stale)
      w.runs.should eq(0)
    end
  end

  # The list is taken as current after each of its own runs: what the person
  # writes between two of them moves `total_changes`, and what another
  # program writes moves `data_version`, which the list keeps from its read.
  it "runs no more once the person has written between two landings" do
    dl_world do |w|
      w.lines("2099-01-03", "2099-01-04")
      list = w.read
      w.land(list).ran?.should be_true
      w.notes.create(nil, "Typed")
      w.land(list).should eq(Burl::Recipe::DueList::Landed::Stale)
      w.runs.should eq(1)
    end
  end

  it "runs no more once another program has written between two landings" do
    dl_world do |w|
      w.lines("2099-01-03", "2099-01-04")
      list = w.read
      w.land(list).ran?.should be_true
      w.elsewhere
      w.land(list).should eq(Burl::Recipe::DueList::Landed::Stale)
      w.runs.should eq(1)
    end
  end

  it "runs no more once another program has written while a run was landing" do
    dl_world do |w|
      w.lines("2099-01-03", "2099-01-04")
      list = w.read
      log = DlLog.new(w.db.db)
      log.after_claim = -> { log.after_claim = nil; w.elsewhere }
      pass = Burl::Recipe::Schedule::Pass.new
      list.land_next!(w.notes, w.acceptance, log, DL_NOW, pass).ran?.should be_true
      w.land(list).should eq(Burl::Recipe::DueList::Landed::Stale)
      w.runs.should eq(1)
    end
  end

  it "runs a line once though two windows read it" do
    dl_world do |w|
      todo = w.lines("2099-01-05")
      first, second = w.read, w.read
      w.land(first).ran?.should be_true
      w.land(second).ran?.should be_false
      w.runs.should eq(1)
      w.body(todo).lines.size.should eq(1)
      w.rows.should eq(1)
    end
  end

  it "runs a line once though the timer ran it between the read and the landing" do
    dl_world do |w|
      w.lines("2099-01-05")
      list = w.read
      Burl::Recipe::TodoSchedule.run_all!(w.notes, w.acceptance, w.log, DL_NOW, "device-a").size.should eq(1)
      w.land(list).ran?.should be_false
      w.runs.should eq(1)
    end
  end

  # A check settles the record of a line ticked by hand, so unticking it does
  # not run it again. The read writes nothing, so the landing does it.
  it "settles the record of a line a person ticked, with nothing else due" do
    dl_world do |w|
      todo = w.lines("2099-01-05")
      line = w.body(todo)
      id = w.notes.blocks.of(todo.id)[0].stable_id
      w.notes.set_body_lines(todo.id, [{id, "x #{line}"}])
      list = w.read
      list.idle?.should be_false
      w.land(list).should eq(Burl::Recipe::DueList::Landed::Done)
      w.notes.set_body_lines(todo.id, [{id, line}])
      w.read.size.should eq(0)
    end
  end

  it "is idle when nothing is due and nothing is to settle" do
    dl_world do |w|
      w.lines("2099-02-01")
      w.read.idle?.should be_true
    end
  end

  it "leaves the lines it has not run due, so a later check runs them" do
    dl_world do |w|
      todo = w.lines("2099-01-03", "2099-01-04")
      w.land(w.read).ran?.should be_true
      w.body(todo).lines.count(&.starts_with?("x ")).should eq(1)
      w.rows.should eq(1)
      done = Burl::Recipe::TodoSchedule.run_all!(w.notes, w.acceptance, w.log, DL_NOW, "device-a")
      done.map(&.scheduled_for).should eq(["2099-01-04T00:00"])
      w.runs.should eq(2)
    end
  end
end

# What a list says of an occurrence, to skip it or to call it late, was true
# at the minute it was read for, and it may be held far longer than that.
describe "a due list held past its minute" do
  it "runs nothing, and the next read skips an occurrence that is now missed" do
    dl_world("#{DL_DAILY}  Skip if missed\n") do |w|
      list = w.read
      later = Time.utc(2099, 1, 5, 9, 0)
      w.land(list, later).should eq(Burl::Recipe::DueList::Landed::Stale)
      w.rows.should eq(0)
      again = w.read(later)
      w.land(again, later).should eq(Burl::Recipe::DueList::Landed::Ran)
      w.runs.should eq(0)
      w.db.db.scalar("SELECT outcome FROM recipe_runs").should eq("skipped")
    end
  end

  it "runs each of three due lines once when the landings cross a minute" do
    dl_world do |w|
      todo = w.lines("2099-01-03", "2099-01-04", "2099-01-05")
      list = w.read
      w.land(list).ran?.should be_true
      later = DL_NOW + 1.minute
      w.land(list, later).should eq(Burl::Recipe::DueList::Landed::Stale)
      again = w.read(later)
      again.size.should eq(2)
      while w.land(again, later).ran?
      end
      w.runs.should eq(3)
      w.body(todo).lines.count(&.starts_with?("x ")).should eq(3)
      w.read(later).size.should eq(0)
    end
  end
end
