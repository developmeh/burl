require "./spec_helper"

# Epic RECIPES 2, the shared unit, linted and run: fields, text blocks and
# values that are only ever text (SPEC 1, *Values in quotes*; SPEC 2, *A
# value never changes what a step means*). Each example says what was
# predicted.

# Notes by title, with one built-in that renames and one that takes a task's
# date, remembering what each was given.
private class ValuesHost < BurlRecipe::Run::Host
  getter given = [] of JSON::Any
  getter asked = [] of {String, Array(String)}
  property inbox = ["Call due:2026-12-24 +home", "Pay a*b +home"]
  property children = {} of String => Int64

  def collection(note : Int64, kind : BurlRecipe::Kind) : BurlRecipe::Run::Value
    return BurlRecipe::Rows.new(["Who", "Due date"], [BurlRecipe::Row.new({"Who" => "Ana", "Due date" => "2026-12-30"})]) if kind.rows?
    BurlRecipe::Tasks.new(@inbox.compact_map { |raw| BurlRecipe::TaskSets.task(note, raw) })
  end

  def matching(tasks : BurlRecipe::Tasks, query : String, today : String) : BurlRecipe::Tasks
    @asked << {query, tasks.item_labels}
    tasks
  end

  def verb?(verb : String) : Bool
    verb == "spec.rename"
  end

  def preview(verb : String, args : JSON::Any) : BurlRecipe::Preview
    BurlRecipe::Preview.new([BurlRecipe::Change.new(1_i64, "title", "a", "b")], [] of String)
  end

  def run(verb : String, args : JSON::Any) : BurlRecipe::Done
    @given << args
    raise BurlRecipe::Refused.new("seen")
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
    {"Inbox" => 1_i64, "Plan" => 2_i64}[ref.target]?
  end

  def title(note : Int64) : String?
    {1_i64 => "Inbox", 2_i64 => "Plan"}[note]?
  end

  def child(parent : Int64?, title : String) : Int64?
    @children[title]?
  end

  def attachment_slots(verb : String) : {String, String}?
    nil
  end

  def scratch(name : String, samples : Array(BurlRecipe::SampleNote)) : BurlRecipe::Run::Host
    raise "no throwaway notebook here"
  end
end

private def values_vocabulary(host : ValuesHost) : BurlRecipe::Vocabulary
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { host.resolve(ref) }
  rename = BurlRecipe::Signature.new("Rename {id: note} to {title: text}", "spec.rename", BurlRecipe::Kind::Note, BurlRecipe::Origin::BuiltIn)
  exact = BurlRecipe::Signature.new("Rename {id: note} to literal {title: text}", "spec.rename", BurlRecipe::Kind::Note, BurlRecipe::Origin::BuiltIn,
    shapes: {"title" => BurlRecipe::Shape::Literal})
  day = BurlRecipe::Signature.new("Date {id: note} on {day: date}", "spec.rename", nil, BurlRecipe::Origin::BuiltIn)
  tell = BurlRecipe::Signature.new("Tell {title: text} from {r: row}", "spec.rename", nil, BurlRecipe::Origin::BuiltIn)
  BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, [rename, exact, day, tell])
end

private def values_lint(steps : String) : Array({Int32, Int32, Int32, String})
  vocabulary = values_vocabulary(ValuesHost.new)
  BurlRecipe::Linter.new("Recipe: R\n#{steps}", vocabulary, BurlRecipe::Graph.new(vocabulary), 9_i64, title: "R").run
    .reject(&.info).map { |p| {p.line, p.start, p.stop, p.message} }
end

private def values_run(host : ValuesHost, steps : String) : BurlRecipe::Run
  body = "Recipe: R\n#{steps}"
  vocabulary = values_vocabulary(host)
  reads = BurlRecipe::Calls.step_reads(body, vocabulary)
  run = BurlRecipe::Run.new(host, BurlRecipe::Run.planned(reads.select(&.block.== 1), reads, vocabulary, nil), Time.utc(2026, 12, 21))
  run.run!
  run
end

# The text the last step gave as its title.
private def title_given(steps : String, host = ValuesHost.new) : String?
  values_run(host, steps)
  host.given.last?.try(&.["title"].as_s)
end

private FIRST = "  Tasks of [[Inbox]] as all\n  Decompose all as late and rest\n"

describe "A field of what a name holds" do
  it "reads in a slot and in a quote" do
    values_lint(FIRST + %(  Date [[Plan]] on late.due\n  Rename late.note to "Due {late.due}")).should be_empty
    title_given(FIRST + %(  Rename late.note to "Due {late.due} for {late.note}")).should eq "Due 2026-12-24 for Inbox"
  end

  it "reads a row's column by its name" do
    row = "  Rows of [[Plan]] as all\n  Decompose all as call and rest\n"
    title_given(row + "  Rename [[Plan]] to call[Due date]").should eq "2026-12-30"
    title_given(row + %(  Rename [[Plan]] to "{call.Who}: {call[Due date]}")).should eq "Ana: 2026-12-30"
  end

  it "marks a field the type has not got, in a slot and in a quote" do
    said = "colour is no field of a task; its fields are text, words, project, projects, context, contexts, " \
           "due, priority, status, created, completed, note."
    values_lint(FIRST + "  Rename [[Plan]] to late.colour").should eq [{4, 21, 32, said}]
    values_lint(FIRST + %(  Rename [[Plan]] to "{late.colour}")).map(&.[3]).should eq [said]
  end

  # Predicted: a column the row has not got is known only when it is read.
  it "fails naming the columns when a row has not got one" do
    run = values_run(ValuesHost.new, "  Rows of [[Plan]] as all\n  Decompose all as call and rest\n  Rename [[Plan]] to call.When")
    run.records.last.reason.should eq "call has no column When; its columns are Who, Due date"
  end
end

describe "A word that is a column of the step's row and a bound name" do
  # Predicted: marked where the columns are written in the step, naming the
  # line that binds the name. One the step does not use is not marked, nor
  # is a word that is only one of the two.
  it "is marked, and says which name to rename" do
    all = "  Tasks of [[Inbox]] as Who\n"
    values_lint(all + %(  Tell "{Who}" from {"Who": "Ana"})).should eq [
      {3, 7, 14, "{Who} is a column of this row and also a name bound on line 2. Rename the one on line 2."},
    ]
    values_lint(all + %(  Tell "{Name}" from {"Who": "Ana", "Name": "Ben"})).should be_empty
    values_lint(all + %(  Tell "{Who}" from {"Name": "Ben"})).should be_empty
  end

  # Predicted: burl knows a table's columns once it has read it, so the
  # preview says it and a run stops there, giving the step nothing. With
  # the name renamed, the word is left for the step to fill from its row.
  it "stops the step when the row was read from a table" do
    row = "  Rows of [[Plan]] as all\n  Decompose all as call and rest\n"
    said = "{Who} is a column of this row and also a bound name. Rename the bound name."
    host = ValuesHost.new
    run = values_run(host, row + %(  Tasks of [[Inbox]] as Who\n  Tell "{Who}" from call))
    run.records.last.reason.should eq said
    host.given.should be_empty
    title_given(row + %(  Tasks of [[Inbox]] as people\n  Tell "{Who}" from call)).should eq "{Who}"
  end

  # Predicted: a bound name the row has no column for means that name, so
  # the step runs with its value.
  it "leaves a name that is no column of the row to its value" do
    row = "  Rows of [[Plan]] as all\n  Decompose all as call and rest\n"
    title_given(row + %(  Count all as total\n  Tell "One of {total}" from call)).should eq "One of 1"
  end
end

describe "A text block under a step" do
  # Predicted: text whatever it holds, its words filled.
  it "fills a text slot, JSON and dates included" do
    title_given(%(  Rename [[Plan]] to:\n    """\n    [1, 2]\n    """)).should eq "[1, 2]"
    title_given(%(  Rename [[Plan]] to:\n    """\n    2026-12-24\n      at {today}\n    """)).should eq "2026-12-24\n  at 2026-12-21"
  end

  it "copies a code fence and a literal exactly" do
    title_given("  Rename [[Plan]] to:\n    ```\n    {today} {x}\n    ```").should eq "{today} {x}"
    title_given(%(  Rename [[Plan]] to literal "{today} {x}")).should eq "{today} {x}"
    values_lint("  Rename [[Plan]] to:\n    ```\n    {x}\n    ```").should be_empty
    values_lint(%(  Rename [[Plan]] to literal "{x}")).should be_empty
  end

  # Predicted: marked on its own line of the block, at the braces.
  it "marks an unknown word in braces where it stands" do
    values_lint(%(  Rename [[Plan]] to:\n    """\n    # Plan {board}\n      a {x}\n    """))
      .should eq [{5, 8, 11, "{x} is not a date word (today, yesterday, tomorrow) or a bound name."}]
  end
end

describe "A value is only ever text" do
  # Predicted: one title, its signs and all.
  it "keeps a path's value one title" do
    host = ValuesHost.new
    host.inbox = ["Call > Ana"]
    host.children = {"Journal" => 5_i64, "Call > Ana" => 6_i64}
    values_run(host, FIRST + %(  Rename "Journal > {late}" to "x"))
    host.given.last["id"].as_i64.should eq 6_i64
  end

  # Predicted: only " > " parts a path. A title's own > stays in it, typed
  # or filled in, and spaces beyond the one do not count.
  it "splits a path only at a > with a space on each side" do
    host = ValuesHost.new
    host.inbox = ["Q->A"]
    host.children = {"Journal" => 5_i64, "A->B" => 6_i64, "Q->A" => 7_i64, ">90 days" => 8_i64}
    values_run(host, FIRST + %(  Rename "Journal > A->B" to "x"))
    host.given.last["id"].as_i64.should eq 6_i64
    values_run(host, FIRST + %(  Rename "Journal  >  {late}" to "x"))
    host.given.last["id"].as_i64.should eq 7_i64
    values_run(host, FIRST + %(  Rename "Journal > >90 days" to "x"))
    host.given.last["id"].as_i64.should eq 8_i64
  end

  # Predicted: the host is asked with what was typed; the value's words are
  # looked for as words, so its +project keeps the task that says it.
  it "looks for a value's words in a task query" do
    host = ValuesHost.new
    host.inbox = ["Pay +home", "Pay +home twice", "Pay twice"]
    run = values_run(host, FIRST + %(  Tasks of [[Inbox]] matching "Pay {late}" as got))
    host.asked.map(&.[0]).should eq ["Pay"]
    run.bindings["got"].as(BurlRecipe::Tasks).item_labels.should eq ["Pay +home", "Pay +home twice"]
  end

  # Predicted: a name written alone is words, but a verb's slot is the
  # pattern its caller gives.
  it "reads a name alone as words, and a verb's slot as the pattern" do
    host = ValuesHost.new
    values_run(host, FIRST + "  Tasks of [[Inbox]] matching late.text as got")
    host.asked.should be_empty
    verb = "\n\nVerb: Mine {q: text}\n  Doc: Reads.\n  q: What.\n  Tasks of [[Inbox]] matching q as got"
    values_run(host, %(  Mine "+home") + verb)
    host.asked.map(&.[0]).should eq ["+home"]
  end

  # Predicted: what the caller typed is the query, and what a value filled
  # in there is words, through a verb that hands its slot on too.
  it "tells typed from filled in a quote passed to a verb" do
    inner = "\n\nVerb: Mine {q: text}\n  Doc: Reads.\n  q: What.\n  Tasks of [[Inbox]] matching q as got"
    outer = "\n\nVerb: Ours {p: text}\n  Doc: Hands it on.\n  p: What.\n  Mine p"
    {"Mine", "Ours"}.each do |verb|
      host = ValuesHost.new
      host.inbox = ["Pay +home", "Pay +home twice"]
      values_run(host, FIRST + %(  #{verb} "(A) {late}") + inner + outer)
      host.asked.map(&.[0]).uniq!.should eq ["(A)"]
      host = ValuesHost.new
      host.inbox = ["Pay +home"]
      values_run(host, FIRST + "  #{verb} late.text" + inner + outer)
      host.asked.should be_empty
    end
  end
end
