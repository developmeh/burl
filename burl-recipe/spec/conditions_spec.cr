require "./spec_helper"

# Plan 430 RL6: a recipe runs only when its conditions let it. `Skip if`
# and `Only if` say a clause from the built-in set, checked against a host
# with no notebook before the first step; a condition that stops the run
# skips it, writes nothing, and says what it found (REVIEW 2149).

# A notebook of notes with a format and a body each, children by parent,
# and one built-in, Rename, that retitles a note.
private class CondHost < BurlRecipe::Run::Host
  getter titles = {} of Int64 => String
  getter bodies = {} of Int64 => {String, String}
  getter parents = {} of Int64 => Int64
  getter calls = [] of String

  def initialize(notes : Hash(String, {Int64, String, String}), parents = {} of Int64 => Int64)
    notes.each do |title, (id, format, body)|
      @titles[id] = title
      @bodies[id] = {format, body}
    end
    @parents = parents
  end

  def verb?(verb : String) : Bool
    verb == "note.retitle"
  end

  def preview(verb : String, args : JSON::Any) : BurlRecipe::Preview
    id = args["id"].as_i64
    BurlRecipe::Preview.new([BurlRecipe::Change.new(id, "title", @titles[id], args["title"].as_s)], [] of String)
  end

  def run(verb : String, args : JSON::Any) : BurlRecipe::Done
    id = args["id"].as_i64
    @calls << "#{verb} #{id}"
    @titles[id] = args["title"].as_s
    BurlRecipe::Done.new(id, JSON.parse({"wrote" => {id.to_s => "h"}}.to_json))
  end

  def undo(verb : String, undo : JSON::Any) : Nil
  end

  def check!(wrote : JSON::Any) : Nil
  end

  def atomically(& : ->) : Nil
    yield
  end

  def result_slot(verb : String) : String?
    nil
  end

  def resolve(ref : BurlMd::WikiLinks::Ref) : Int64?
    @titles.key_for?(ref.target)
  end

  def title(note : Int64) : String?
    @titles[note]?
  end

  def child(parent : Int64?, title : String) : Int64?
    @titles.find { |id, t| t == title && @parents[id]? == parent }.try(&.[0])
  end

  def attachment_slots(verb : String) : {String, String}?
    nil
  end

  def note_text(note : Int64) : {String, String}?
    @bodies[note]?
  end

  # A todotxt note's lines are tasks, an "x " one done.
  def task_counts(note : Int64) : {Int32, Int32}?
    format, body = @bodies[note]? || return nil
    return nil unless format == "todotxt"
    lines = body.split('\n').reject(&.blank?)
    done = lines.count(&.starts_with?("x "))
    {lines.size - done, done}
  end

  def child_count(note : Int64) : Int32?
    @parents.count { |_, p| p == note }
  end

  def scratch(name : String, samples : Array(BurlRecipe::SampleNote)) : BurlRecipe::Run::Host
    raise "no throwaway notebook here"
  end
end

private def cond_vocab : BurlRecipe::Vocabulary
  built_ins = [
    BurlRecipe::Signature.new("Rename {id: note} to {title: text}", "note.retitle", BurlRecipe::Kind::Note, BurlRecipe::Origin::BuiltIn),
  ]
  verbs = [] of {Int64, String, String}
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { {"Inbox" => 1_i64, "Old" => 2_i64}[ref.target]? }
  BurlRecipe::Vocabulary.new(verbs, resolve, built_ins, archived: Set{2_i64})
end

private COND_DAY = Time.utc(2026, 8, 23)

# A run of `body` against `host`, its conditions read as the backend
# reads them.
private def cond_run(body : String, host : CondHost) : BurlRecipe::Run
  vocabulary = cond_vocab
  reads = BurlRecipe::Calls.step_reads(body, vocabulary)
  parsed = BurlRecipe::Parser.note(body)
  steps = BurlRecipe::Run.planned(reads.select(&.block.== parsed.export.not_nil!.line), reads, vocabulary, nil)
  run = BurlRecipe::Run.new(host, steps, COND_DAY)
  run.conditions = BurlRecipe::Run.conditions(parsed)
  run
end

private def inbox(tasks : String) : CondHost
  CondHost.new({"Inbox" => {1_i64, "todotxt", tasks}})
end

private def clause(text : String) : BurlRecipe::Clause::Any | String
  BurlRecipe::Clause.parse(BurlRecipe::Lexer.tokens(text))
end

private def cond_lint(body : String) : Array({Int32, String})
  vocabulary = cond_vocab
  BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), 5_i64, title: "R").run.map { |p| {p.line, p.message} }
end

private TIDY = "Recipe: Tidy the inbox\n  Only if [[Inbox]] has 1 open task\n  Rename [[Inbox]] to \"Inbox {today}\""

describe BurlRecipe::Clause do
  # Predicted: every form the set has reads as its clause, the noun
  # singular or plural, and a bare count is exact (REVIEW 2149 item 2).
  it "reads each form in the set" do
    clause("[[Inbox]] has 1 open task").should be_a(BurlRecipe::Clause::Count)
    count = clause("[[Inbox]] has 2 open task").as(BurlRecipe::Clause::Count)
    {count.n, count.compare, count.counted}.should eq({2, BurlRecipe::Clause::Compare::Exactly, BurlRecipe::Clause::Counted::OpenTasks})
    clause("[[Filed]] has 2 rows").as(BurlRecipe::Clause::Count).counted.rows?.should be_true
    clause("[[Journal]] has a child \"2026-11-28\"").as(BurlRecipe::Clause::Child).title.should eq "2026-11-28"
    line = clause("line 1 of [[Today]] reads \"Buy stamps +home\"").as(BurlRecipe::Clause::Line)
    {line.n, line.text}.should eq({1, "Buy stamps +home"})
    cell = clause("cell task of row 2 of [[Filed]] reads \"x\"").as(BurlRecipe::Clause::Cell)
    {cell.column, cell.row, cell.text}.should eq({"task", 2, "x"})
    clause("cell \"due date\" of row 1 of [[Filed]] reads \"x\"").as(BurlRecipe::Clause::Cell).column.should eq "due date"
    clause("Missed").should be_a(BurlRecipe::Clause::Missed)
  end

  # Predicted (REVIEW 2149 follow-up A): a count may be "no", "at least
  # N" or "at most N", and count open, done or all tasks, rows or
  # children; `exists` asks whether a note is there.
  it "reads the comparisons, every counted noun, and exists" do
    least = clause("[[Inbox]] has at least 1 open task").as(BurlRecipe::Clause::Count)
    {least.compare, least.n}.should eq({BurlRecipe::Clause::Compare::AtLeast, 1})
    most = clause("[[Inbox]] has at most 3 tasks").as(BurlRecipe::Clause::Count)
    {most.compare, most.n, most.counted}.should eq({BurlRecipe::Clause::Compare::AtMost, 3, BurlRecipe::Clause::Counted::Tasks})
    none = clause("[[Inbox]] has no open tasks").as(BurlRecipe::Clause::Count)
    {none.compare, none.n}.should eq({BurlRecipe::Clause::Compare::Exactly, 0})
    clause("[[Inbox]] has 2 done tasks").as(BurlRecipe::Clause::Count).counted.done_tasks?.should be_true
    clause("[[Journal]] has 1 child").as(BurlRecipe::Clause::Count).counted.children?.should be_true
    clause("[[Journal > {today}]] exists").should be_a(BurlRecipe::Clause::Exists)
  end

  # Predicted: a line outside the set comes back as the mark, which
  # lists every form, as frame rl6-02 v2 draws it.
  it "answers a line outside the set with every form there is" do
    help = clause("the inbox is busy").as(String)
    help.lines.should eq [
      "burl cannot read this condition. Write one of these:",
      "[[note]] has N open tasks / done tasks / tasks / rows / children",
      "[[note]] exists        [[note]] has a child \"title\"",
      "line N of [[note]] reads \"text\"",
      "cell <column> of row N of [[note]] reads \"text\"",
      "missed      (N may be a number, \"no\", \"at least N\" or \"at most N\")",
    ]
    help.should_not contain "held"
    clause("[[Inbox]] has at least -1 open task").should eq help
    clause("[[Inbox]] has some open tasks").should eq help
    clause("[[Inbox]] is there").should eq help
    clause("line 0 of [[Today]] reads \"x\"").should eq help
    clause("").should eq help
  end
end

describe "BurlRecipe::Linter on conditions" do
  # Predicted: at base an Only if line was read as a step and marked "No
  # verb reads this step."; it now reads as a clause with no mark.
  it "reads a condition in the set with no mark" do
    cond_lint(TIDY).should be_empty
    cond_lint("Recipe: R\n  Skip if [[Inbox]] has 0 open tasks\n  Rename [[Inbox]] to \"x\"").should be_empty
  end

  it "marks a condition outside the set with the forms, on the clause alone" do
    marks = cond_lint("Recipe: R\n  Only if the inbox is busy\n  Rename [[Inbox]] to \"x\"")
    marks.size.should eq 1
    marks[0][0].should eq 2
    marks[0][1].should eq BurlRecipe::Clause.help
  end

  it "asks a schedule of Only if missed, as of Skip if missed" do
    cond_lint("Recipe: R\n  Only if missed\n  Rename [[Inbox]] to \"x\"").should eq [{2, "Only if missed needs a Schedule: line: there is no schedule to miss."}]
    cond_lint("Recipe: R\n  Schedule: every day at 07:00\n  Only if missed\n  Rename [[Inbox]] to \"x\"").should be_empty
  end

  # REVIEW 2192 (Paul, 2026-12-05: 1A, 2B, 3A). Predicted before the
  # change: none of these is marked.
  it "marks a condition naming no note as a problem, and an archived one as information" do
    vocabulary = cond_vocab
    marks = ->(body : String) do
      BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), 5_i64, title: "R").run
        .map { |p| {p.line, p.start, p.stop, p.message, p.info} }
    end
    marks.call("Recipe: R\n  Only if [[Inbx]] has 1 open task\n  Rename [[Inbox]] to \"x\"")
      .should eq [{2, 10, 18, "No note is titled \"Inbx\".", false}]
    marks.call("Recipe: R\n  Skip if [[Old]] exists\n  Rename [[Inbox]] to \"x\"")
      .should eq [{2, 10, 17, "Old is archived.", true}]
    marks.call("Recipe: R\n  Only if [[Journal {today}]] exists\n  Rename [[Inbox]] to \"x\"").should be_empty
  end
end

describe "BurlRecipe::Run with conditions" do
  # Predicted (AC 1): Inbox has no open task, so Only if ... has 1 open
  # task is false. The run is skipped before line 3, nothing is written,
  # there is nothing to undo, and what was found is said in plain words.
  it "skips a run whose Only if is false, writing nothing" do
    host = inbox("x 2026-08-22 done already")
    run = cond_run(TIDY, host)
    run.run!
    run.status.skipped?.should be_true
    run.finished?.should be_true
    host.calls.should be_empty
    run.wrote?.should be_false
    run.records.map(&.outcome).all?(&.pending?).should be_true
    by = run.skipped_by.not_nil!
    by.condition.line.should eq 2
    by.verdict.truth.should be_false
    by.verdict.says.should eq "Inbox has 0 open tasks, not 1"
    by.verdict.past.should eq "Inbox had 0 open tasks, not 1"
  end

  # Predicted (AC 2): with one open task the condition is true and line 3
  # runs.
  it "runs on when the Only if is true" do
    host = inbox("call the bank")
    run = cond_run(TIDY, host)
    run.run!
    run.status.done?.should be_true
    host.calls.should eq ["note.retitle 1"]
    run.checked.map(&.verdict.says).should eq ["Inbox has 1 open task"]
    run.skipped_by.should be_nil
  end

  # Predicted: a bare count is exact, so two open tasks skip a run that
  # asks for one (REVIEW 2149 item 2's cost).
  it "reads a bare count as exactly that many" do
    run = cond_run(TIDY, inbox("one\ntwo"))
    run.run!
    run.skipped_by.not_nil!.verdict.says.should eq "Inbox has 2 open tasks, not 1"
  end

  it "skips on a Skip if that is true, and runs on one that is false" do
    body = "Recipe: R\n  Skip if [[Inbox]] has 0 open tasks\n  Rename [[Inbox]] to \"x\""
    empty = cond_run(body, inbox(""))
    empty.run!
    empty.status.skipped?.should be_true
    empty.skipped_by.not_nil!.verdict.says.should eq "Inbox has 0 open tasks"
    busy = cond_run(body, inbox("one"))
    busy.run!
    busy.status.done?.should be_true
  end

  # Predicted: every condition must let the run go on; the first that does
  # not is the one named, and the ones after it are not checked.
  it "names the first condition that stops the run" do
    host = CondHost.new({"Inbox" => {1_i64, "todotxt", "one"}, "Filed" => {2_i64, "markdown", "| task |\n| --- |\n| a |"}})
    body = "Recipe: R\n  Only if [[Inbox]] has 1 open task\n  Only if [[Filed]] has 2 rows\n  Skip if [[Inbox]] has 1 open task\n  Rename [[Inbox]] to \"x\""
    run = cond_run(body, host)
    run.run!
    run.checked.map(&.condition.line).should eq [2, 3]
    run.skipped_by.not_nil!.verdict.says.should eq "Filed has 1 row, not 2"
  end

  # Predicted: step-through checks the conditions first and pauses, so a
  # person sees the check before any step runs; the next step runs line 3.
  it "lets step-through stop on the conditions before the first step" do
    host = inbox("one")
    run = cond_run(TIDY, host)
    run.gate!.should be_true
    run.checked.size.should eq 1
    run.status.paused?.should be_true
    run.at_gate?.should be_true
    host.calls.should be_empty
    run.gate!.should be_true
    run.checked.size.should eq 1
    run.step!.should be_true
    host.calls.should eq ["note.retitle 1"]
  end

  it "previews the conditions without remembering them" do
    run = cond_run(TIDY, inbox(""))
    run.foresee_conditions.map(&.verdict.says).should eq ["Inbox has 0 open tasks, not 1"]
    run.checked.should be_empty
    run.status.ready?.should be_true
  end

  # Predicted: missed reads the run's lateness, which only the scheduler
  # sets.
  it "reads missed from whether the run is late" do
    body = "Recipe: R\n  Schedule: every day at 07:00\n  Only if missed\n  Rename [[Inbox]] to \"x\""
    on_time = cond_run(body, inbox(""))
    on_time.run!
    on_time.skipped_by.not_nil!.verdict.says.should eq "this run is on time"
    late = cond_run(body, inbox(""))
    late.late = true
    late.run!
    late.status.done?.should be_true
  end
end

private def check_host : CondHost
  CondHost.new({
    "Today"      => {1_i64, "todotxt", "Buy stamps +home\nx 2026-08-22 call"},
    "Filed"      => {2_i64, "markdown", "Filed things\n\n| task | due date |\n| --- | --- |\n| Buy stamps | 2026-08-24 |"},
    "Journal"    => {3_i64, "markdown", ""},
    "2026-08-23" => {4_i64, "markdown", ""},
    "Plain"      => {5_i64, "plain", "no table"},
  }, {4_i64 => 3_i64})
end

# Whether `text` is true against `check_host` on COND_DAY, and what it
# found.
private def check_says(text : String) : {Bool, String}
  steps = [] of BurlRecipe::Run::Step
  run = BurlRecipe::Run.new(check_host, steps, COND_DAY)
  verdict = BurlRecipe::Clause.check(clause(text).as(BurlRecipe::Clause::Any), run)
  {verdict.truth, verdict.says}
end

describe "BurlRecipe::Clause.check" do
  says = ->(text : String) { check_says(text) }

  it "reads a line, trimmed" do
    says.call("line 1 of [[Today]] reads \"Buy stamps +home\"").should eq({true, "line 1 of Today reads \"Buy stamps +home\""})
    says.call("line 1 of [[Today]] reads \"Buy milk\"").should eq({false, "line 1 of Today reads \"Buy stamps +home\", not \"Buy milk\""})
    says.call("line 9 of [[Today]] reads \"x\"").should eq({false, "Today has no line 9"})
  end

  it "reads a cell of the note's first table by its column" do
    says.call("cell task of row 1 of [[Filed]] reads \"Buy stamps\"").should eq({true, "cell task of row 1 of Filed reads \"Buy stamps\""})
    says.call("cell \"due date\" of row 1 of [[Filed]] reads \"{tomorrow}\"").should eq({true, "cell due date of row 1 of Filed reads \"2026-08-24\""})
    says.call("cell owner of row 1 of [[Filed]] reads \"x\"").should eq({false, "Filed has no column owner"})
    says.call("cell task of row 2 of [[Filed]] reads \"x\"").should eq({false, "Filed has no row 2"})
    says.call("[[Plain]] has 0 rows").should eq({false, "Plain has no table"})
  end

  it "reads a child, and a link that uses the run's dates" do
    says.call("[[Journal]] has a child \"{today}\"").should eq({true, "Journal has a child \"2026-08-23\""})
    says.call("[[Journal]] has a child \"{yesterday}\"").should eq({false, "Journal has no child \"2026-08-22\""})
    says.call("[[Journal > {today}]] has 0 rows").should eq({false, "2026-08-23 has no table"})
  end

  it "says when the note is not there" do
    says.call("[[Nowhere]] has 0 open tasks").should eq({false, "there is no note Nowhere"})
  end

  it "counts open tasks apart from done ones" do
    says.call("[[Today]] has 1 open task").should eq({true, "Today has 1 open task"})
    says.call("[[Today]] has 1 done task").should eq({true, "Today has 1 done task"})
    says.call("[[Today]] has 2 tasks").should eq({true, "Today has 2 tasks"})
  end

  # Predicted: "at least" and "at most" say the bound they missed; "no"
  # is zero.
  it "compares a count with at least, at most and no" do
    says.call("[[Today]] has at least 1 open task").should eq({true, "Today has 1 open task"})
    says.call("[[Today]] has at least 3 open tasks").should eq({false, "Today has 1 open task, not at least 3"})
    says.call("[[Today]] has at most 0 open tasks").should eq({false, "Today has 1 open task, not at most 0"})
    says.call("[[Today]] has no open tasks").should eq({false, "Today has 1 open task, not 0"})
    says.call("[[Filed]] has at least 1 row").should eq({true, "Filed has 1 row"})
  end

  it "counts children, and asks whether a note exists" do
    says.call("[[Journal]] has 1 child").should eq({true, "Journal has 1 child"})
    says.call("[[Journal > {today}]] exists").should eq({true, "2026-08-23 exists"})
    says.call("[[Journal > {tomorrow}]] exists").should eq({false, "there is no note Journal > 2026-08-24"})
  end
end
