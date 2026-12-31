require "./spec_helper"

# A list worked out a slice at a time (note 2897 unit 4): a second fiber on
# the caller's thread takes turns with whoever calls it.

private WK_DAY = Time.local(2026, 12, 23)

private WK_MOVE = "Recipe: R\n  Tasks of [[Inbox]] with project \"home\" as home\n  Move home to [[Today]]"

private def wk_own(steps : String) : String
  "Recipe: R\n" \
  "  Tasks of [[Inbox]] with project \"home\" as home\n" \
  "  File home\n\n" \
  "Verb: File {task: task}\n  Doc: Files one task.\n  task: the task\n#{steps}\n\n" \
  "Verb: File {items: tasks}\n  Doc: Files the first, then the rest.\n  items: the tasks\n" \
  "  Decompose items as task and others\n  File task\n  File others\n\n" \
  "Verb: File {items: no tasks}\n  Doc: Nothing is left.\n  items: the tasks"
end

# A notebook with three home tasks, and a run of `body` with its read done.
private def wk_run(body : String, &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    inbox = notes.create(nil, "Inbox", format: "todotxt", body: "One +home\nTwo +home\nThree +home")
    today = notes.create(nil, "Today", format: "todotxt", body: "Walk +health")
    recipe = notes.create(nil, "R", body: body, format: "recipe")
    vocabulary = Burl::Recipe::Vocabulary.of(notes)
    steps = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id)
    raise "did not plan: #{steps}" if steps.is_a?(String)
    run = Burl::Recipe::Run.new(notes, steps, vocabulary, WK_DAY)
    run.step!
    reader = Burl::Database.open_reader(db.path, read_only: true)
    begin
      yield notes, run, Burl::Notes.new(reader.db), recipe.id, inbox.id, today.id
    ensure
      reader.close
    end
  end
end

private def wk_body(notes : Burl::Notes, id : Int64) : String
  notes.find(id).not_nil!.body
end

describe "whether a list may leave the window (note 2897 unit 4)" do
  # Predicted: Move changes lines and nothing else.
  it "may for burl's own Move" do
    wk_run(WK_MOVE) { |_, run, _, recipe| run.off_window?(recipe, WK_MOVE).should be_true }
  end

  # Predicted: a person's own verb, written in the recipe, that only moves.
  it "may for a verb of the recipe's that changes lines only" do
    body = wk_own("  Move task to [[Today]]")
    wk_run(body) { |_, run, _, recipe| run.off_window?(recipe, body).should be_true }
  end

  # Predicted: archiving changes more than lines, however deep it is.
  it "may not for a verb that archives" do
    body = wk_own("  Move task to [[Today]]\n  Archive [[Today]]")
    wk_run(body) { |_, run, _, recipe| run.off_window?(recipe, body).should be_false }
  end

  # Predicted: a step that is no list runs where it always has.
  it "may not for a step that is no list" do
    body = "Recipe: R\n  Add text \"x\" to [[Today]]\n  Add text \"y\" to [[Today]]"
    wk_run(body) { |_, run, _, recipe| run.off_window?(recipe, body).should be_false }
  end
end

describe Burl::Recipe::Working do
  # Predicted: with no time to run in, it stops at each item, so it takes a
  # turn for each and one more to end; then it lands as a run at once would.
  it "takes turns and counts the items done" do
    wk_run(WK_MOVE) do |notes, run, reader, recipe, inbox, today|
      working = Burl::Recipe::Working.new(run, reader, recipe, WK_MOVE)
      turns = 0
      seen = [] of Int32
      until working.turn(Time::Span.zero)
        turns += 1
        seen << working.done
        wk_body(notes, today).should eq("Walk +health")
      end
      turns.should eq(3)
      seen.should eq([1, 2, 3])
      working.held.not_nil!.land(notes)
      wk_body(notes, inbox).should eq("")
      wk_body(notes, today).should eq("Walk +health\nOne +home\nTwo +home\nThree +home")
    end
  end

  # Predicted: with time enough it ends in one turn.
  it "ends in one turn when it has the time" do
    wk_run(WK_MOVE) do |_, run, reader, recipe|
      working = Burl::Recipe::Working.new(run, reader, recipe, WK_MOVE)
      working.turn(1.minute).should be_true
      working.done.should eq(3)
    end
  end

  # Predicted: stopped between two items it ends at once, holds nothing to
  # land, and the step is still to run.
  it "stops between two items" do
    wk_run(WK_MOVE) do |notes, run, reader, recipe, _, today|
      working = Burl::Recipe::Working.new(run, reader, recipe, WK_MOVE)
      working.turn(Time::Span.zero)
      working.stop!
      working.finished?.should be_true
      working.done.should eq(1)
      run.status.to_s.should eq("Paused")
      working.held.try(&.land(notes))
      wk_body(notes, today).should eq("Walk +health")
    end
  end
end

# The app takes this turn: a due run whose list has ended is kept when another
# process holds the lock, and the next frame turns it again.
describe "a list that has ended" do
  # Predicted: it answers at once. A turn that goes on to the channel waits for
  # a reader that has gone, so the wait is on its own fiber with a deadline.
  it "answers a second turn and a stop without waiting" do
    wk_run(WK_MOVE) do |_, run, reader, recipe|
      working = Burl::Recipe::Working.new(run, reader, recipe, WK_MOVE)
      working.turn(1.minute).should be_true
      answered = Channel(Bool).new(2)
      spawn do
        answered.send(working.turn(Time::Span.zero))
        working.stop!
        answered.send(true)
      end
      2.times do
        select
        when ended = answered.receive
          ended.should be_true
        when timeout(5.seconds)
          fail "a list that has ended was still waited for after 5 s"
        end
      end
    end
  end
end
