require "./spec_helper"

# Epic RECIPES 2, slice 4: `Move {t: tasks} to {p: text}` and `Move {t:
# tasks} before {p: text}`, for a list and for one task (SPEC 4; note 2898).
# The list goes in one write for each note. Each example says what was
# predicted.

private TP_BOARD = "## Doing\n\n- [ ] Call Ana\n  - [ ] Find number\n- [ ] Pay rent\n- [ ] Book train\n\n" \
                   "## Done\n\n- [x] Buy milk\n\n### Old\n\n- [x] Sell car\n\n## Later\n\n- [ ] Paint"

private def tp_run(notes : Burl::Notes, steps : String) : Burl::Recipe::Run
  body = "Recipe: R\n#{steps}"
  recipe = notes.create(nil, "R", body: body, format: "recipe")
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  Burl::Recipe.lint(body, "recipe", vocabulary, recipe.id).map(&.message).should be_empty
  plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
  Burl::Recipe::Run.new(notes, plan, vocabulary, Time.utc(2026, 12, 22))
end

private def tp_lines(notes : Burl::Notes, id : Int64) : Hash(String, String)
  notes.blocks.of(id).reject(&.text.blank?).to_h { |line| {line.text.strip, line.stable_id} }
end

# Note Board's body after `steps`. The preview writes nothing, a line that
# stays in the note keeps its id, and the undo gives all of it back.
private def tp_board(steps : String, body : String = TP_BOARD, format : String = "markdown", fails : String? = nil) : String
  after = ""
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    id = notes.create(nil, "Board", format: format, body: body).id
    lines = tp_lines(notes, id)
    run = tp_run(notes, steps)
    run.preview
    notes.find(id).not_nil!.body.should eq body
    run.run!
    run.records.compact_map(&.reason).should eq(fails ? [fails] : [] of String)
    after = notes.find(id).not_nil!.body
    tp_lines(notes, id).should eq lines
    run.undo! unless after == body
    notes.find(id).not_nil!.body.should eq body
    tp_lines(notes, id).should eq lines
  end
  after
end

describe "Move tasks to a heading" do
  # Predicted: at the end of the section, below its subheading's lines, in
  # the list's order, each with its subtasks.
  it "goes to the end of the section with the lines under each" do
    tp_board(%(  Find task like "Call*" in [[Board]] as calls\n  Move calls to heading named "Done" in [[Board]]))
      .should eq "## Doing\n\n- [ ] Pay rent\n- [ ] Book train\n\n## Done\n\n- [x] Buy milk\n\n### Old\n\n- [x] Sell car\n" \
                 "- [ ] Call Ana\n  - [ ] Find number\n\n## Later\n\n- [ ] Paint"
  end

  it "takes a list in its order, and one task held by a name" do
    body = "## A\n- [ ] One\n- [ ] Two\n- [ ] Three\n\n## B\n\n## C\ntext"
    tp_board(%(  Find task like "T*" in [[Board]] as ts\n  Move ts to heading named "B" in [[Board]]), body)
      .should eq "## A\n- [ ] One\n\n## B\n- [ ] Two\n- [ ] Three\n\n## C\ntext"
    tp_board(%(  Find task in [[Board]] as one and others\n  Move one to heading named "C" in [[Board]]), body)
      .should eq "## A\n- [ ] Two\n- [ ] Three\n\n## B\n\n## C\ntext\n\n- [ ] One"
  end

  # Predicted: a subtask becomes a task of its own there; a parent in the
  # list takes its subtask along once.
  it "brings a subtask out, and takes one that is in the list with its parent once" do
    body = "## A\n- [ ] One\n  - [ ] Under\n    - [ ] Deep\n\n## B"
    tp_board(%(  Find task like "Under" in [[Board]] as u\n  Move u to heading named "B" in [[Board]]), body)
      .should eq "## A\n- [ ] One\n\n## B\n- [ ] Under\n  - [ ] Deep"
    tp_board(%(  Find task in [[Board]] as all\n  Move all to heading named "B" in [[Board]]), body)
      .should eq "## A\n\n## B\n- [ ] One\n  - [ ] Under\n    - [ ] Deep"
  end

  # Predicted: a second run moves nothing, wherever in the section it is.
  it "leaves a task that is in the section where it stands" do
    tp_board(%(  Find task like "Buy*" in [[Board]] as b\n  Move b to heading named "Done" in [[Board]])).should eq TP_BOARD
  end

  it "moves nothing for an empty list" do
    tp_board(%(  Find task like "Nope" in [[Board]] as none\n  Move none to heading named "Done" in [[Board]])).should eq TP_BOARD
  end

  # Predicted: from two notes in one step, each written once; the moved
  # lines are new ones in their new note, and one undo puts all back.
  it "takes tasks from several notes" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      home = notes.create(nil, "Home").id
      a = notes.create(home, "A", format: "markdown", body: "- [ ] One now\n- [ ] Stay").id
      b = notes.create(home, "B", format: "markdown", body: "- [ ] Two now").id
      board = notes.create(nil, "Board", format: "markdown", body: "## Doing").id
      run = tp_run(notes, %(  Notes of [[Home]] as pages\n  Find "task[* now]" in pages as found\n  Move found to heading named "Doing" in [[Board]]))
      changes = run.preview.flat_map(&.changes)
      changes.select(&.field.== "body").map(&.note_id).sort!.should eq [a, b, board].sort
      changes.select(&.field.== "moved").map { |change| {change.before, change.after} }.should eq [{"One now", "to Doing"}, {"Two now", "to Doing"}]
      run.run!
      run.records.compact_map(&.reason).should be_empty
      {a, b, board}.map { |id| notes.find(id).not_nil!.body }.should eq({"- [ ] Stay", "", "## Doing\n- [ ] One now\n- [ ] Two now"})
      run.undo!
      {a, b, board}.map { |id| notes.find(id).not_nil!.body }.should eq({"- [ ] One now\n- [ ] Stay", "- [ ] Two now", "## Doing"})
    end
  end

  # Predicted: a ticked task put under a question's heading would answer it
  # (security-coordinator, 2026-12-22).
  it "puts no task into a question" do
    body = "- [x] Yes\n\n## Ship it? {single}\n\n- [ ] No"
    tp_board(%(  Find task like "Yes" in [[Board]] as y\n  Move y to heading like "Ship*" in [[Board]]), body,
      fails: "Board has the question \"Ship it?\", and a recipe does not change a question").should eq body
  end

  # Predicted: every note of the step is checked before any is written, so a
  # step stopped for one leaves the others too. A ticked task from another
  # note would answer the question here, and a box nested under an option is a
  # task whose going would change the question it is in (security-coordinator, 2026-12-22).
  it "leaves both notes as they were when it is stopped for one" do
    asks = "## Ship it? {single}\n\n- [ ] Yes\n  - [ ] Tell Ana\n- [ ] No"
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      from = notes.create(nil, "From", format: "markdown", body: "- [x] Yes\n- [ ] Stay").id
      plan = notes.create(nil, "Plan", format: "markdown", body: "#{asks}\n\n## Next").id
      lines = {from, plan}.map { |id| tp_lines(notes, id) }
      stopped = "Plan has the question \"Ship it?\", and a recipe does not change a question"

      into = tp_run(notes, %(  Find task like "Yes" in [[From]] as y\n  Move y to heading like "Ship*" in [[Plan]]))
      into.run!
      into.records.compact_map(&.reason).should eq [stopped]
      {from, plan}.map { |id| notes.find(id).not_nil!.body }.should eq({"- [x] Yes\n- [ ] Stay", "#{asks}\n\n## Next"})

      out_of = tp_run(notes, %(  Find task like "Tell*" in [[Plan]] as nested\n  Move nested before task like "Stay" in [[From]]))
      out_of.run!
      out_of.records.compact_map(&.reason).should eq [stopped]
      {from, plan}.map { |id| notes.find(id).not_nil!.body }.should eq({"- [x] Yes\n- [ ] Stay", "#{asks}\n\n## Next"})
      {from, plan}.map { |id| tp_lines(notes, id) }.should eq lines

      # An option is an answer and no task, so nothing is found to move.
      option = tp_run(notes, %(  Find task like "No" in [[Plan]] as none\n  Move none before task like "Stay" in [[From]]))
      option.run!
      option.records.compact_map(&.reason).should be_empty
      {from, plan}.map { |id| tp_lines(notes, id) }.should eq lines
    end
  end

  it "stops for a place that is no heading, and for a note of the other kind" do
    tp_board(%(  Find task like "Pay*" in [[Board]] as p\n  Move p to task like "Paint" in [[Board]]),
      fails: "Tasks go to a heading. To put them beside a task, say before").should eq TP_BOARD
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox", format: "todotxt", body: "Call Ana").id
      notes.create(nil, "Board", format: "markdown", body: TP_BOARD)
      run = tp_run(notes, %(  Tasks of [[Inbox]] as t\n  Move t to heading named "Done" in [[Board]]))
      run.run!
      run.records.compact_map(&.reason).should eq ["Inbox is a todo.txt note and Board is a markdown note; tasks move between notes of one kind"]
      notes.find(inbox).not_nil!.body.should eq "Call Ana"
    end
  end
end

describe "Move tasks before a task" do
  # Predicted: in the list's order, at the depth of the task they go before.
  it "puts them above it, at its depth" do
    tp_board(%(  Find task like "B*k train" in [[Board]] as b\n  Move b before task like "Call*" in [[Board]]))
      .should start_with "## Doing\n\n- [ ] Book train\n- [ ] Call Ana\n  - [ ] Find number\n- [ ] Pay rent\n"
    tp_board(%(  Find task like "Pay*" in [[Board]] as p\n  Move p before task like "Find*" in [[Board]]))
      .should start_with "## Doing\n\n- [ ] Call Ana\n  - [ ] Pay rent\n  - [ ] Find number\n- [ ] Book train\n"
    tp_board(%(  Tasks of [[Board]] matching "@home" as h\n  Move h before task like "One" in [[Board]]), "One\nTwo @home\n  Sub\nThree\nFour @home", "todotxt")
      .should eq "Two @home\n  Sub\nFour @home\nOne\nThree"
  end

  it "leaves them when they stand there already" do
    tp_board(%(  Find task like "Call*" in [[Board]] as c\n  Move c before task like "Pay*" in [[Board]])).should eq TP_BOARD
  end

  it "stops for a task to go before itself, or one under it" do
    {"Call*", "Find*"}.each do |anchor|
      tp_board(%(  Find task like "Call*" in [[Board]] as c\n  Move c before task like "#{anchor}" in [[Board]]),
        fails: "Call Ana cannot go before itself or a task under it").should eq TP_BOARD
    end
  end

  it "stops for an archived note" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      old = notes.create(nil, "Old", format: "todotxt", body: "One").id
      notes.create(nil, "Now", format: "todotxt", body: "Two")
      Burl::Archive.archive!(notes, old)
      run = tp_run(notes, %(  Tasks of [[Old]] as t\n  Move t before task like "Two" in [[Now]]))
      run.run!
      run.records.compact_map(&.reason).should eq ["Old is archived, so it is read-only"]
    end
  end
end
