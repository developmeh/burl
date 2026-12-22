require "./spec_helper"

# What a step that writes lines keeps of a note (note 2897 unit 2). A letter
# is a line whose id is that letter; a capital is one with no id yet.
private alias LrLine = {String?, String}

private def lr(letters : String) : Array(LrLine)
  letters.chars.map { |c| {c.uppercase? ? nil : c.to_s, "text #{c}"}.as(LrLine) }
end

private def lr_runs(before : String, after : String) : Array({Int32, String, String})
  Burl::Verbs::LineRuns.between(lr(before), lr(after)).map do |run|
    {run.line, run.went.join(&.lchop("text ")), run.came.join(&.lchop("text "))}
  end
end

# `before` with the runs put in it.
private def lr_apply(before : Array(LrLine), runs : Array(BurlRecipe::LineRun)) : Array(String)
  texts = before.map(&.[1])
  runs.reverse_each { |run| texts[run.line, run.went.size] = run.came }
  texts
end

private def lr_ids(notes : Burl::Notes, id : Int64) : Array({String, String})
  notes.blocks.of(id).map { |block| {block.stable_id, block.text} }
end

# Runs `verb` on note `id` from a recipe of one step.
private def lr_run(notes : Burl::Notes, body : String) : Burl::Recipe::Run
  recipe = notes.create(nil, "R", body, format: "recipe")
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
  Burl::Recipe::Run.new(notes, plan, vocabulary, Time.utc(2026, 12, 22), pressed: true)
end

describe Burl::Verbs::LineRuns do
  it "is the lines that differ, at their place in the note as it was" do
    lr_runs("abcd", "abcd").should be_empty
    lr_runs("abcd", "abcdX").should eq [{4, "", "X"}]
    lr_runs("abcd", "Xabcd").should eq [{0, "", "X"}]
    lr_runs("abcd", "ad").should eq [{1, "bc", ""}]
    lr_runs("abcd", "aXcY").should eq [{1, "b", "X"}, {3, "d", "Y"}]
    lr_runs("", "X").should eq [{0, "", "X"}]
  end

  # Predicted: an empty note is one empty line to burl, and none to a person
  # who counts the lines a step adds and takes.
  it "has no line for an empty note" do
    empty = [{"a", ""}.as(LrLine)]
    Burl::Verbs::LineRuns.between(empty, lr("X")).should eq [BurlRecipe::LineRun.new(0, [] of String, ["text X"])]
    Burl::Verbs::LineRuns.between(lr("b"), empty).should eq [BurlRecipe::LineRun.new(0, ["text b"], [] of String)]
    Burl::Verbs::LineRuns.between(empty, empty).should be_empty
  end

  # Predicted: the line that moved is the change, whichever way it went, and
  # the lines it moved past are in no run.
  it "keeps the lines that one moved past" do
    lr_runs("abcdef", "fabcde").should eq [{0, "", "f"}, {5, "f", ""}]
    lr_runs("abcdef", "bcdefa").should eq [{0, "a", ""}, {6, "", "a"}]
  end

  it "takes a line with its id and another text as changed" do
    after = [{"a", "text a"}, {"b", "new"}, {"c", "text c"}].map(&.as(LrLine))
    Burl::Verbs::LineRuns.between(lr("abc"), after).should eq [BurlRecipe::LineRun.new(1, ["text b"], ["new"])]
  end

  # Predicted: whatever the two are, the runs make the one from the other.
  it "makes the note after from the note before" do
    random = Random.new(7)
    300.times do
      before = "abcdefgh"[0, random.rand(9)]
      after = (before.chars.shuffle!(random).first(random.rand(9)) + "XYZ".chars.first(random.rand(4))).shuffle(random).join
      runs = Burl::Verbs::LineRuns.between(lr(before), lr(after))
      lr_apply(lr(before), runs).should eq lr(after).map(&.[1])
    end
  end

  # Predicted: Move of one task out of 400 keeps that task's line, and not
  # the 399 others, in its preview and in what its undo needs.
  it "keeps one line of a long note for one task" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox", Array.new(400) { |i| "Task #{i}#{" +home" if i == 200}" }.join('\n'), format: "todotxt").id
      today = notes.create(nil, "Today", "Old", format: "todotxt").id
      before = {lr_ids(notes, inbox), lr_ids(notes, today)}
      run = lr_run(notes, %(Recipe: R\n  Tasks of [[Inbox]] with project "home" as home\n  Move home to [[Today]]))
      sights = run.preview.last.changes
      sights.map { |change| {change.note_id, change.before, change.after, change.runs} }.should eq [
        {inbox, nil, nil, [BurlRecipe::LineRun.new(200, ["Task 200 +home"], [] of String)]},
        {today, nil, nil, [BurlRecipe::LineRun.new(1, [] of String, ["Task 200 +home"])]},
      ]
      run.run!
      undo = run.records.last.leaves.flat_map(&.dones).map(&.undo.to_json).join
      undo.should contain("Task 200 +home")
      undo.should_not contain("Task 199")
      undo.bytesize.should be < 1000
      run.undo!
      {lr_ids(notes, inbox), lr_ids(notes, today)}.should eq before
    end
  end

  # Predicted: the last task gone leaves one empty line, and the first one
  # come takes the empty line's place; undo gives both back, ids included.
  it "gives back a note a step emptied and one it filled" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox", "One\n  Under one", format: "todotxt").id
      today = notes.create(nil, "Today", "", format: "todotxt").id
      before = {lr_ids(notes, inbox), lr_ids(notes, today)}
      run = lr_run(notes, "Recipe: R\n  Tasks of [[Inbox]] as new\n  Move new to [[Today]]")
      run.run!
      {notes.find(inbox).not_nil!.body, notes.find(today).not_nil!.body}.should eq({"", "One\n  Under one"})
      run.undo!
      {lr_ids(notes, inbox), lr_ids(notes, today)}.should eq before
    end
  end

  # Predicted: the step renames the heading a recipe in the same note names
  # its table by, so that write changes the recipe's line too. The undo gives
  # both back, since what the step left is read after it.
  it "gives back a line of the note that the write itself changed" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      text = "# Calls\n\n| Who |\n|---|\n| Ana |\n\n```recipe\nRecipe: Log\n  Add a row to table named \"Calls\" in [[Log]] from \"Ben\"\n```"
      log = notes.create(nil, "Log", text, format: "markdown").id
      before = lr_ids(notes, log)
      lines = notes.blocks.of(log).map { |block| {block.stable_id.as(String?), block.text} }
      done = nil.as(Burl::Verbs::Done?)
      notes.atomically do
        after = [{lines[0][0], "# Phone calls"}.as(LrLine)] + lines[1..]
        done = Burl::Verbs::LineRuns.write(notes, log, [{log, lines, after}])
      end
      Burl::Verbs::LineRuns.undo(notes, done.not_nil!.undo)
      lr_ids(notes, log).should eq before
    end
  end

  # Predicted: the undo is not allowed, and the other person's line stays.
  it "gives nothing back once the note has changed" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox", "One\nTwo", format: "todotxt").id
      today = notes.create(nil, "Today", "Old", format: "todotxt").id
      run = lr_run(notes, "Recipe: R\n  Tasks of [[Inbox]] as new\n  Move new to [[Today]]")
      run.run!
      notes.set_body(today, "Old\nOne\nTwo\nMine")
      expect_raises(BurlRecipe::Refused, "changed since the run wrote it") { run.undo! }
      {notes.find(inbox).not_nil!.body, notes.find(today).not_nil!.body}.should eq({"", "Old\nOne\nTwo\nMine"})
    end
  end
end
