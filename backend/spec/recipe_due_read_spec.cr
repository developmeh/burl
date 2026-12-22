require "./spec_helper"

# Plan 430: a due recipe is read once, when it runs. Two recipes are due in
# one check, A before B, and something changes between the two. Each
# example says what was predicted.

# The run log, which calls a block when it writes a row whose recipe and
# outcome it is told of: what is changed there is changed at a known point
# of the check. `failed` is the outcome a claim is written with.
private class DueLog < Burl::Recipe::Schedule::TableRunLog
  def on(recipe : String, outcome : String, &block : ->) : Nil
    @at = {recipe, outcome}
    @block = block
  end

  @at : {String, String}? = nil
  @block : Proc(Nil)? = nil

  def record!(record : Burl::Recipe::Schedule::RunRecord, recipe_hash : String, finish : Bool = true) : Bool
    wrote = super
    if @at == {record.recipe_stable_id, record.outcome} && (block = @block)
      @block = nil
      block.call
    end
    wrote
  end
end

private DR_VERB  = "Verb: Stamp {x: note}\n  Doc: Stamps it.\n  x: the note\n  Rename x to \"One\""
private DR_NOW   = Time.utc(2099, 1, 5, 7, 1)
private DR_TIMED = "\n  Schedule: every day at 07:00"

private class DueCase
  getter notes : Burl::Notes
  getter log : DueLog
  getter acceptance : Burl::Recipe::Acceptance
  getter a : Burl::Note
  getter b : Burl::Note
  getter verb : Burl::Note
  getter target : Burl::Note

  # A runs `step`, and B calls the verb note Stamp on Target. Both are
  # accepted. The check takes notes in the order they were made, so A is
  # first.
  def initialize(@db : Burl::Database, step : String, schedule : String = DR_TIMED)
    @notes = Burl::Notes.new(@db.db)
    @log = DueLog.new(@db.db)
    @a = @notes.create(nil, "A", format: "recipe", body: "Recipe: A")
    @notes.create(nil, "Other")
    @target = @notes.create(nil, "Target")
    @verb = @notes.create(nil, "Stamp", format: "recipe", body: DR_VERB)
    @b = @notes.create(nil, "B", format: "recipe", body: "Recipe: B#{schedule}\n  Stamp [[Target]]")
    @notes.set_body(@a.id, "Recipe: A#{schedule}\n  #{step}")
    @acceptance = Burl::Recipe::Acceptance.new(@db.db, @notes, "device-a")
    {@a, @b}.each { |note| @acceptance.accept!(note.id) }
  end

  def check : Array(Burl::Recipe::Schedule::Done)
    Burl::Recipe::TodoSchedule.run_all!(@notes, @acceptance, @log, DR_NOW, "device-a")
  end

  def outcomes : Array({String, String, String?})
    check.map { |done| {done.title, done.outcome, done.reason} }
  end

  # Target's title now: Stamp renames it.
  def stamped : String
    @notes.find(@target.id).not_nil!.title
  end

  # B's one record: its outcome, its reason and the hash it carries.
  def record : {String, String?, String}
    row = @log.list(@b.stable_id)[0]
    hash = @db.db.query_one("SELECT recipe_hash FROM recipe_runs WHERE recipe_stable_id = ?", @b.stable_id, as: Bytes)
    {row.outcome, JSON.parse(row.detail)["reason"]?.try(&.as_s?), Burl::Merkle.hex(hash)}
  end
end

private DR_HELD = "B is not accepted on this machine"
private DR_STEP = %(Rename [[Other]] to "Done")

describe Burl::Recipe::DueRead do
  it "runs both when nothing changes between them (the control)" do
    with_test_db do |db|
      due = DueCase.new(db, DR_STEP)
      due.outcomes.should eq [{"A", "ran", nil}, {"B", "ran", nil}]
      due.stamped.should eq "One"
    end
  end

  # Predicted: burl's own steps for a list are no verb notes, and ask for
  # no accept.
  it "runs a recipe that moves a list" do
    with_test_db do |db|
      due = DueCase.new(db, DR_STEP)
      due.notes.create(nil, "Inbox", format: "todotxt", body: "Buy stamps +home")
      today = due.notes.create(nil, "Today", format: "todotxt", body: "Walk")
      due.notes.set_body(due.b.id, "Recipe: B#{DR_TIMED}\n  Tasks of [[Inbox]] matching \"+home\" as items\n  Move items to [[Today]]")
      due.acceptance.accept!(due.b.id)
      due.outcomes[1].should eq({"B", "ran", nil})
      due.notes.find(today.id).not_nil!.body.should eq "Walk\nBuy stamps +home"
    end
  end

  # Predicted: B calls a person's verb that moves a list by burl's own
  # step. The verb is compared and burl's step is not, so B runs as
  # accepted and is held once the verb has changed.
  it "compares a verb note that uses one of burl's own steps" do
    verb = "Verb: Bring {items: tasks} to {dest: note}\n  Doc: Brings them.\n  items: the tasks\n  dest: where they go\n  Move items to dest"
    {false => {"ran", "Walk\nBuy stamps +home"}, true => {"skipped", "Walk"}}.each do |changed, (outcome, body)|
      with_test_db do |db|
        due = DueCase.new(db, DR_STEP)
        due.notes.create(nil, "Inbox", format: "todotxt", body: "Buy stamps +home")
        today = due.notes.create(nil, "Today", format: "todotxt", body: "Walk")
        bring = due.notes.create(nil, "Bring", format: "recipe", body: verb)
        due.notes.set_body(due.b.id, "Recipe: B#{DR_TIMED}\n  Tasks of [[Inbox]] matching \"+home\" as items\n  Bring items to [[Today]]")
        due.acceptance.accept!(due.b.id)
        due.log.on(due.a.stable_id, "ran") { due.notes.set_body(bring.id, verb + "\n  Archive dest") } if changed
        due.outcomes[1][1].should eq outcome
        due.notes.find(today.id).not_nil!.body.should eq body
      end
    end
  end

  # Predicted: A's own step puts B away, so B is skipped and says so, once.
  it "skips a recipe that an earlier one archived" do
    with_test_db do |db|
      due = DueCase.new(db, "Archive [[B]]")
      due.outcomes.should eq [{"A", "ran", nil}, {"B", "skipped", "B is archived"}]
      due.stamped.should eq "Target"
      due.record[0..1].should eq({"skipped", "B is archived"})
      due.check.should be_empty
    end
  end

  it "skips a recipe that was deleted meanwhile" do
    with_test_db do |db|
      due = DueCase.new(db, DR_STEP)
      due.log.on(due.a.stable_id, "ran") { Burl::Deleted.trash!(due.notes, due.b.id) }
      due.outcomes[1].should eq({"B", "skipped", "B is in Deleted"})
      due.stamped.should eq "Target"
    end
  end

  # Predicted: B's own text is as accepted, and the verb it reaches is not.
  it "skips a recipe whose verb note changed after the list was made" do
    with_test_db do |db|
      due = DueCase.new(db, DR_STEP)
      due.log.on(due.a.stable_id, "ran") { due.notes.set_body(due.verb.id, DR_VERB.sub("One", "Two")) }
      due.outcomes[1].should eq({"B", "skipped", DR_HELD})
      due.stamped.should eq "Target"
    end
  end

  # Predicted: neither the old text nor the new one runs, and the record
  # carries the hash of the new one.
  it "skips a recipe whose own text changed after the list was made" do
    with_test_db do |db|
      due = DueCase.new(db, DR_STEP)
      text = "Recipe: B#{DR_TIMED}\n  Rename [[Target]] to \"Two\""
      due.log.on(due.a.stable_id, "ran") { due.notes.set_body(due.b.id, text) }
      due.outcomes[1].should eq({"B", "skipped", DR_HELD})
      due.stamped.should eq "Target"
      due.record.should eq({"skipped", DR_HELD, due.acceptance.hash_of(due.notes.find(due.b.id).not_nil!.body)})
    end
  end

  # Predicted: the claim is written after the texts are read and compared,
  # so what changes then changes the next run and not this one.
  it "runs the texts it compared, whatever is written after" do
    with_test_db do |db|
      due = DueCase.new(db, DR_STEP)
      due.log.on(due.b.stable_id, "failed") { due.notes.set_body(due.verb.id, DR_VERB.sub("One", "Two")) }
      due.outcomes[1].should eq({"B", "ran", nil})
      due.stamped.should eq "One"
      due.acceptance.accepted?(due.b.id).should be_false
    end
  end

  # Predicted: accepted with [[Later]] naming no note, B has a problem and
  # writes nothing. Without the rule, Later is found and renamed.
  it "finds no note made after the texts were compared" do
    with_test_db do |db|
      due = DueCase.new(db, DR_STEP)
      due.notes.set_body(due.b.id, "Recipe: B#{DR_TIMED}\n  Rename [[Later]] to \"Two\"")
      due.acceptance.accept!(due.b.id)
      due.log.on(due.b.stable_id, "failed") { due.notes.create(nil, "Later") }
      due.outcomes[1].should eq({"B", "failed", "1 problem"})
      due.notes.resolve_title("Later").should_not be_nil
      due.notes.resolve_title("Two").should be_nil
    end
  end

  # Predicted: a link by title keeps the note it was compared with.
  it "keeps a renamed link's recipe accepted" do
    with_test_db do |db|
      due = DueCase.new(db, DR_STEP)
      due.log.on(due.a.stable_id, "ran") { due.notes.rename(due.target.id, "Goal") }
      due.outcomes[1].should eq({"B", "ran", nil})
      due.stamped.should eq "One"
    end
  end
end

describe "a todo.txt line, read again when its turn comes" do
  # A list whose first line runs A and whose second runs B.
  todo = ->(due : DueCase) do
    id = due.notes.create(nil, "Todo", format: "todotxt", body: "First [[A]] due:2099-01-05\nThen [[B]] due:2099-01-05").id
    spec_typed!(due.notes, due.acceptance, id)
    id
  end

  # Predicted: B is skipped, its line stays unticked and nothing is
  # recorded, as for a recipe never accepted. The next check leaves it out.
  it "leaves the line of a recipe that was put away or changed" do
    {"archived"                     => ->(due : DueCase) { due.notes.set_archived(due.b.id, true); nil },
     "not accepted on this machine" => ->(due : DueCase) { due.notes.set_body(due.verb.id, DR_VERB.sub("One", "Two")); nil }}.each do |why, change|
      with_test_db do |db|
        due = DueCase.new(db, DR_STEP, "")
        id = todo.call(due)
        due.log.on(due.a.stable_id, "ran") { change.call(due) }
        due.outcomes.should eq [{"A", "ran", nil}, {"B", "skipped", "B is #{why}"}]
        due.stamped.should eq "Target"
        lines = due.notes.find(id).not_nil!.body.split('\n')
        lines[0].should start_with "x "
        lines[1].should start_with "Then [[B"
        due.log.list(due.b.stable_id).should be_empty
        due.check.should be_empty
      end
    end
  end

  # Predicted: accepted again the same day, B runs and its line is ticked.
  it "runs the line once its recipe is accepted again" do
    with_test_db do |db|
      due = DueCase.new(db, DR_STEP, "")
      id = todo.call(due)
      due.log.on(due.a.stable_id, "ran") { due.notes.set_body(due.verb.id, DR_VERB.sub("One", "Two")) }
      due.outcomes[1].should eq({"B", "skipped", DR_HELD})
      due.acceptance.accept!(due.b.id)
      due.outcomes.should eq [{"B", "ran", nil}]
      due.stamped.should eq "Two"
      due.notes.find(id).not_nil!.body.split('\n')[1].should start_with "x "
    end
  end

  # Predicted: a line runs the first recipe it links that may run, as the
  # list had it, and no other in its place when that one is held.
  it "does not run a line's second recipe for its first" do
    with_test_db do |db|
      due = DueCase.new(db, DR_STEP, "")
      other = due.notes.create(nil, "C", format: "recipe", body: "Recipe: C\n  Rename [[Target]] to \"Three\"")
      due.acceptance.accept!(other.id)
      id = due.notes.create(nil, "Todo", format: "todotxt", body: "First [[A]] due:2099-01-05\nThen [[B]] or [[C]] due:2099-01-05").id
      spec_typed!(due.notes, due.acceptance, id)
      due.log.on(due.a.stable_id, "ran") { due.notes.set_archived(due.b.id, true) }
      due.outcomes.should eq [{"A", "ran", nil}, {"B", "skipped", "B is archived"}]
      due.stamped.should eq "Target"
    end
  end

  # Predicted: nothing runs for it, and nothing is recorded, since the next
  # check reads the list anew.
  it "starts nothing for a line ticked, changed or moved meanwhile" do
    {->(second : String) { "x 2099-01-05 #{second}" },
     ->(second : String) { second.sub("due:2099-01-05", "due:2099-02-05") },
     ->(second : String) { "New\n#{second}" }}.each do |change|
      with_test_db do |db|
        due = DueCase.new(db, DR_STEP, "")
        id = todo.call(due)
        due.log.on(due.a.stable_id, "ran") do
          first, second = due.notes.find(id).not_nil!.body.split('\n')
          due.notes.set_body(id, "#{first}\n#{change.call(second)}")
        end
        due.outcomes.should eq [{"A", "ran", nil}]
        due.stamped.should eq "Target"
        due.log.list(due.b.stable_id).should be_empty
      end
    end
  end
end
