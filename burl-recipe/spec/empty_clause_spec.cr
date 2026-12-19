require "./spec_helper"

# Plan 430, RL8 unit 2: a verb whose list clause goes on with the rest
# needs a clause for an empty list (Paul, REVIEW 2468 item 2: "A but its an
# autofix"). The mark's fix writes that clause directly after the list
# clause, and fix all applies every line fix first, then the inserts from
# the bottom of the note up (SLICE RL8 AC 6a and 6b).

private def clause_note(*lines : String) : String
  lines.join('\n')
end

private def clause_marks(text : String) : Array({Int32, String})
  BurlRecipe::Parser.note(text).problems.map { |p| {p.line, p.message} }
end

private CLAUSE_FILE = clause_note(
  "Verb: File {task: task} into {dest: note}",
  "  Doc: Moves one task.",
  "  task: the task",
  "  dest: where it goes",
  "  Move task to dest",
  "",
  "Verb: File {items: tasks} into {dest: note}",
  "  Doc: Files the first, then the rest.",
  "  items: the tasks",
  "  dest: where they go",
  "  Decompose items as task and others",
  "  File task into dest",
  "  File others into dest")

private CLAUSE_EMPTY = clause_note(
  "",
  "Verb: File {items: no tasks} into {dest: note}",
  "  Doc: Nothing is left.",
  "  items: the tasks",
  "  dest: where they go")

# AC 6b as written: line 12 is indented a space too deep.
private CLAUSE_6B = clause_note(
  "Verb: File {task: task} into {dest: note}",
  "  Doc: Moves one task.",
  "  task: the task",
  "  dest: where it goes",
  "  Move task to dest",
  "",
  "Verb: File {items: tasks} into {dest: note}",
  "  Doc: Files the first, then the rest.",
  "  items: the tasks",
  "  dest: where they go",
  "  Decompose items as task and others",
  "   File task into dest",
  "  File others into dest",
  "",
  "Verb: Log {t: task}",
  "  Doc: Logs one task.",
  "  t: the task",
  "  Add a row to [[Filed]] from t",
  "",
  "Verb: Log {ts: tasks}",
  "  Doc: Logs the first, then the rest.",
  "  ts: the tasks",
  "  Decompose ts as t and others",
  "  Log t",
  "  Log others")

private CLAUSE_6B_FIXED = clause_note(
  "Verb: File {task: task} into {dest: note}",
  "  Doc: Moves one task.",
  "  task: the task",
  "  dest: where it goes",
  "  Move task to dest",
  "",
  "Verb: File {items: tasks} into {dest: note}",
  "  Doc: Files the first, then the rest.",
  "  items: the tasks",
  "  dest: where they go",
  "  Decompose items as task and others",
  "  File task into dest",
  "  File others into dest",
  "",
  "Verb: File {items: no tasks} into {dest: note}",
  "  Doc: Nothing is left.",
  "  items: the tasks",
  "  dest: where they go",
  "",
  "Verb: Log {t: task}",
  "  Doc: Logs one task.",
  "  t: the task",
  "  Add a row to [[Filed]] from t",
  "",
  "Verb: Log {ts: tasks}",
  "  Doc: Logs the first, then the rest.",
  "  ts: the tasks",
  "  Decompose ts as t and others",
  "  Log t",
  "  Log others",
  "",
  "Verb: Log {ts: no tasks}",
  "  Doc: Nothing is left.",
  "  ts: the tasks")

describe "BurlRecipe, the clause for an empty list" do
  it "marks a list clause that goes on with the rest and has no empty clause, on its header" do
    clause_marks(CLAUSE_FILE).should eq [{7, "File goes on with the rest of a list, but has no clause for an empty one."}]
  end

  it "marks nothing once the empty clause is written" do
    clause_marks(CLAUSE_FILE + "\n" + CLAUSE_EMPTY).should be_empty
  end

  # The absence control: a list clause that does not go on with the rest
  # needs no empty clause.
  it "does not mark a list clause that does not go on with the rest" do
    text = clause_note("Verb: Carry {items: tasks} to {dest: note}", "  Doc: Moves tasks.",
      "  items: the tasks", "  dest: where", "  Move items to dest")
    clause_marks(text).should be_empty
  end

  # AC 6a: the fix inserts a blank line and the clause directly after the
  # list clause's last line; fixing again changes nothing.
  it "fixes the mark by writing the empty clause after the list clause" do
    after = BurlRecipe::Fix.note(CLAUSE_FILE)
    after.should eq CLAUSE_FILE + "\n" + CLAUSE_EMPTY
    BurlRecipe::Fix.note(after).should eq after
  end

  # The one mark's own fix, as a row's fix button applies it.
  it "applies the mark's own fix alone" do
    fix = BurlRecipe::Parser.note(CLAUSE_FILE).problems[0].fix.not_nil!
    BurlRecipe::Fix.apply(CLAUSE_FILE, [fix]).should eq CLAUSE_FILE + "\n" + CLAUSE_EMPTY
  end

  # AC 6b, written red first against fix all as it was, which left both
  # empty-clause marks unfixed.
  it "fixes the line first, then writes each empty clause after its own list clause" do
    BurlRecipe::Fix.note(CLAUSE_6B).should eq CLAUSE_6B_FIXED
    clause_marks(CLAUSE_6B_FIXED).should be_empty
    BurlRecipe::Fix.note(CLAUSE_6B_FIXED).should eq CLAUSE_6B_FIXED
  end

  # A line fix below an insert's anchor: inserting first would shift the
  # line the fix names, so fix all must do the line fixes first.
  it "fixes a line below an insert's anchor where it was found" do
    text = CLAUSE_6B.sub("   File task into dest", "  File task into dest").sub("  Log t\n", "   Log t\n")
    BurlRecipe::Fix.note(text).should eq CLAUSE_6B_FIXED
  end

  # The UI writes a fix as the lines the editor keeps and the lines it
  # adds: each line of the result names the line it came from, or nil.
  it "says which lines a fix keeps, rewrites and adds" do
    shape = BurlRecipe::Fix.note_shape(CLAUSE_6B)
    shape.map(&.[1]).join('\n').should eq CLAUSE_6B_FIXED
    shape[11].should eq({11, "  File task into dest"})
    shape[13].should eq({nil, ""})
    shape[14].should eq({nil, "Verb: File {items: no tasks} into {dest: note}"})
    shape.compact_map(&.[0]).should eq (0...25).to_a
  end
end
