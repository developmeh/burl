require "./spec_helper"

# Plan 430 RL7, AC 1: ADR-0064's example, "a task already in Filed is not
# filed again", passes; with `has 3 rows` it fails and says it found 2.
# An example's `Expect` lines are checked in its own notebook as the run
# left it, every one, and the run clauses read the run itself. Each
# example says what was predicted.

private EE_DAY = Time.utc(2026, 12, 4)

private EE_RECIPE = "Recipe: File home tasks\n" \
                    "  Tasks of [[Inbox]] with status \"open\" as inbox\n" \
                    "  Tasks of inbox not in [[Filed]] as fresh\n" \
                    "  File fresh into [[Today]]\n\n" \
                    "Verb: File {items: tasks} into {dest: note}\n" \
                    "  Doc: Moves the tasks into a note and records each in Filed.\n" \
                    "  items: the tasks to file\n" \
                    "  dest: where they go\n" \
                    "  Move items to dest\n" \
                    "  Add rows to [[Filed]] from items\n\n"

private EE_SAMPLES = "  Sample [[Inbox]]:\n    \"\"\"todo.txt\n    Call the plumber +home\n    Buy stamps +home\n    \"\"\"\n" \
                     "  Sample [[Filed]]:\n    \"\"\"markdown\n    | task |\n    |---|\n    | Buy stamps +home |\n    \"\"\"\n" \
                     "  Sample [[Today]]:\n    \"\"\"todo.txt\n    \"\"\"\n  Run\n"

private def ee_run(body : String) : Burl::Recipe::ExampleRun::Result
  result = nil
  with_test_db do |db|
    dir = File.tempname("burl-examples", "")
    Dir.mkdir_p(dir)
    begin
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "File home tasks", body, format: "recipe")
      line = BurlRecipe::Examples.blocks(BurlRecipe::Parser.note(body)).first.line
      result = Burl::Recipe::ExampleRun.new(notes, Burl::Recipe::Vocabulary.of(notes), note, line, EE_DAY, dir).run!
    ensure
      FileUtils.rm_rf(dir)
    end
  end
  result.not_nil!
end

private def ee_checks(result : Burl::Recipe::ExampleRun::Result) : Array({Int32, Bool, String})
  result.checks.map { |c| {c.line, c.verdict.truth, c.verdict.says} }
end

describe "an example's Expect lines" do
  # Predicted: Call the plumber is filed into Today and gains a row;
  # Buy stamps, already in Filed, is not filed again.
  it "passes ADR-0064's example (AC 1)" do
    body = EE_RECIPE + "Example: a task already in Filed is not filed again\n" + EE_SAMPLES +
           "  Expect [[Today]] has 1 open task\n  Expect [[Filed]] has 2 rows"
    result = ee_run(body)
    result.reason.should be_nil
    ee_checks(result).should eq [{29, true, "Today has 1 open task"}, {30, true, "Filed has 2 rows"}]
    result.checks.map(&.text).should eq ["[[Today]] has 1 open task", "[[Filed]] has 2 rows"]
    result.passed?.should be_true
  end

  # Predicted: the same run, so the count is 2; the first line still
  # holds, since every line is checked.
  it "fails `has 3 rows` and says it found 2 (AC 1)" do
    body = EE_RECIPE + "Example: a task already in Filed is not filed again\n" + EE_SAMPLES +
           "  Expect [[Today]] has 1 open task\n  Expect [[Filed]] has 3 rows"
    result = ee_run(body)
    ee_checks(result).should eq [{29, true, "Today has 1 open task"}, {30, false, "Filed has 2 rows, not 3"}]
    result.passed?.should be_false
  end

  # Predicted: Inbox, Today and Filed each change.
  it "says how many notes a run changed when it expected none" do
    body = EE_RECIPE + "Example: changes nothing\n" + EE_SAMPLES + "  Expect the run changed nothing"
    result = ee_run(body)
    ee_checks(result).should eq [{29, false, "the run changed 3 notes, not nothing"}]
  end

  # Predicted: line 3 reads a column Filed has not got, so the run fails
  # there, and an example that says so passes.
  it "passes a run that fails where it said it would" do
    body = "Recipe: R\n  Tasks of [[Inbox]] with status \"open\" as inbox\n  Tasks of inbox not in [[Filed]] by \"Who\" as fresh\n\n" \
           "Example: fails on a missing column\n" + EE_SAMPLES +
           "  Expect the run fails at line 3\n  Expect the run fails at line 2"
    result = ee_run(body)
    result.status.should eq BurlRecipe::Run::Status::Failed
    ee_checks(result).should eq [{21, true, "the run fails at line 3"}, {22, false, "the run fails at line 3, not 2"}]
    result.passed?.should be_false
  end

  it "says a run that ends does not fail" do
    body = EE_RECIPE + "Example: ends\n" + EE_SAMPLES + "  Expect the run fails at line 4"
    ee_checks(ee_run(body)).should eq [{29, false, "the run does not fail"}]
  end

  it "stops before the run on an Expect line burl cannot check" do
    body = EE_RECIPE + "Example: says missed\n" + EE_SAMPLES + "  Expect missed"
    result = ee_run(body)
    result.run.should be_nil
    result.issues.map(&.message).should eq [BurlRecipe::Expectations::MISSED]
    result.passed?.should be_false
  end
end
