require "./spec_helper"

# A task with a pipe in its text, once it is in a table: a cell spells the
# pipe `\|`, and a recipe compared the two as they are. So `Add rows` added
# the task again on every run, and `not in [[Moved]]` let it through (plan
# 430; found 2026-12-22, in 1.84.0 too). Each example says what was predicted.

private PC_HEAD = "| Task | Date |\n| --- | --- |"
private PC_ADD  = "Recipe: R\n  Tasks of [[Inbox]] as all\n  Add rows to [[Moved]] from all"
private PC_NEW  = "Recipe: R\n  Tasks of [[Inbox]] as all\n  Tasks of all not in [[Moved]] as new\n  Move new to [[Today]]"

# The notebook's Inbox, Today and Moved after `body` ran `times` times.
private def pc_run(body : String, inbox : String, rows : String = "", times : Int32 = 1) : {String, String, String}
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    made = {notes.create(nil, "Inbox", format: "todotxt", body: inbox), notes.create(nil, "Today", format: "todotxt", body: "Walk"),
            notes.create(nil, "Moved", format: "markdown", body: PC_HEAD + rows)}
    recipe = notes.create(nil, "R", format: "recipe", body: body)
    times.times do
      vocabulary = Burl::Recipe::Vocabulary.of(notes)
      steps = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id)
      raise "did not plan: #{steps}" if steps.is_a?(String)
      run = Burl::Recipe::Run.new(notes, steps, vocabulary, Time.utc(2026, 12, 22))
      run.run!
      run.status.done?.should be_true
    end
    made.map { |note| notes.find(note.id).not_nil!.body }
  end
end

describe "a task with a pipe, in a table" do
  # Predicted: the one in the table is left, and the other gets one row, in
  # two runs.
  it "gets one row, however often the recipe runs" do
    pc_run(PC_ADD, "Tea | milk\nCall | write", "\n| Tea \\| milk | 2026-12-01 |", times: 2)[2]
      .should eq("#{PC_HEAD}\n| Tea \\| milk | 2026-12-01 |\n| Call \\| write | 2026-12-22 |")
  end

  # Predicted: the one in the table stays in the Inbox, and the other moves.
  it "is found by not in" do
    pc_run(PC_NEW, "Tea | milk\nCall | write", "\n| Tea \\| milk | 2026-12-01 |")[0..1]
      .should eq({"Tea | milk", "Walk\nCall | write"})
  end

  # Predicted: a cell without the pipe, or with other words around it, is
  # another task, so both rows come and both tasks move.
  it "is not taken for a task that only looks like it" do
    rows = "\n| Tea milk | 2026-12-01 |\n| Tea \\| milk and honey | 2026-12-01 |"
    pc_run(PC_ADD, "Tea | milk", rows)[2].should eq("#{PC_HEAD}#{rows}\n| Tea \\| milk | 2026-12-22 |")
    pc_run(PC_NEW, "Tea | milk", rows)[0..1].should eq({"", "Walk\nTea | milk"})
  end

  # Predicted: a task that says `\|` itself is written as it is, and so is
  # found: one row, and it stays. A table spells `|` and `\|` alike, so with
  # both tasks in the Inbox there is still one row for the two.
  it "finds a task that spells the pipe as a cell does" do
    pc_run(PC_ADD, "Tea \\| milk\nTea | milk", times: 2)[2].should eq("#{PC_HEAD}\n| Tea \\| milk | 2026-12-22 |")
    pc_run(PC_ADD, "Tea \\| milk", times: 2)[2].should eq("#{PC_HEAD}\n| Tea \\| milk | 2026-12-22 |")
    pc_run(PC_NEW, "Tea \\| milk", "\n| Tea \\| milk | 2026-12-01 |")[0..1].should eq({"Tea \\| milk", "Walk"})
  end
end
