require "./spec_helper"

# Epic RECIPES 2 (note 2883), slice 1: Find, which always gives a list, and
# the steps that cut one, linted and run (SPEC 2, *Finding things in a
# note*; Paul, 2026-12-21, REVIEW 2890). Each example says what it predicted.

# Notes 1 to 3: a markdown note, a todo.txt note and a plain one. What each
# finds is given, and what it was asked is kept.
private class FindHost < BurlRecipe::Run::Host
  getter asked = [] of {Array(Int64), BurlRecipe::Run::Ask}
  getter given = [] of JSON::Any
  property found = {} of Int64 => BurlRecipe::Run::Value

  TITLES = {1_i64 => "Plan", 2_i64 => "Inbox", 3_i64 => "Raw", 7_i64 => "Mixed", 9_i64 => "Pages"}

  def things(notes : Array(Int64), ask : BurlRecipe::Run::Ask) : Hash(Int64, BurlRecipe::Run::Value)
    @asked << {notes, ask}
    @found.select(notes)
  end

  def collection(note : Int64, kind : BurlRecipe::Kind) : BurlRecipe::Run::Value
    case kind
    when .notes?
      if note == 7
        formats = {1_i64 => "markdown", 2_i64 => "todotxt", 3_i64 => "plain"}
        return BurlRecipe::Notes.new(formats.map { |id, format| BurlRecipe::NoteItem.new(id, TITLES[id], false, format) })
      end
      BurlRecipe::Notes.new([BurlRecipe::NoteItem.new(1_i64, "Plan", false), BurlRecipe::NoteItem.new(2_i64, "Inbox", false)])
    when .attachments?
      BurlRecipe::Attachments.new(["a.png", "b.pdf"].map { |name| BurlRecipe::Run::Attached.new(note, name) })
    else
      BurlRecipe::Rows.new(["Who"], [BurlRecipe::Row.new({"Who" => "{today}"})])
    end
  end

  def notes(ids : Array(Int64)) : BurlRecipe::Notes
    BurlRecipe::Notes.new(ids.map { |id| BurlRecipe::NoteItem.new(id, TITLES[id], id == 3) })
  end

  def verb?(verb : String) : Bool
    verb == "spec.row"
  end

  def preview(verb : String, args : JSON::Any) : BurlRecipe::Preview
    BurlRecipe::Preview.new([BurlRecipe::Change.new(1_i64, "title", "a", "b")], [] of String)
  end

  def run(verb : String, args : JSON::Any) : BurlRecipe::Done
    @given << args["r"]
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
    TITLES.key_for?(ref.target)
  end

  def title(note : Int64) : String?
    TITLES[note]?
  end

  def child(parent : Int64?, title : String) : Int64?
    TITLES.key_for?(title)
  end

  def attachment_slots(verb : String) : {String, String}?
    nil
  end

  def scratch(name : String, samples : Array(BurlRecipe::SampleNote)) : BurlRecipe::Run::Host
    raise "no throwaway notebook here"
  end
end

private def find_vocabulary(host : FindHost) : BurlRecipe::Vocabulary
  row = BurlRecipe::Signature.new("Take {r: row}", "spec.row", nil, BurlRecipe::Origin::BuiltIn)
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { host.resolve(ref) }
  drop = BurlRecipe::Signature.new("Drop {p: text}", "spec.drop", nil, BurlRecipe::Origin::BuiltIn, shapes: {"p" => BurlRecipe::Shape::Place})
  drops = BurlRecipe::Signature.new("Drop {t: lines}", "spec.drops", nil, BurlRecipe::Origin::BuiltIn)
  BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, [row, drop, drops],
    formats: {1_i64 => "markdown", 2_i64 => "todotxt", 3_i64 => "plain", 9_i64 => "markdown"})
end

private def find_marks(steps : String) : Array(String)
  vocabulary = find_vocabulary(FindHost.new)
  BurlRecipe::Linter.new("Recipe: R\n#{steps}", vocabulary, BurlRecipe::Graph.new(vocabulary), 8_i64, title: "R").run
    .reject(&.info).map(&.message)
end

private def find_run(host : FindHost, steps : String) : BurlRecipe::Run
  body = "Recipe: R\n#{steps}"
  vocabulary = find_vocabulary(host)
  reads = BurlRecipe::Calls.step_reads(body, vocabulary)
  run = BurlRecipe::Run.new(host, BurlRecipe::Run.planned(reads, reads, vocabulary, nil), Time.utc(2026, 12, 21))
  run.run!
  run
end

private def headings(note : Int64, *words : String) : BurlRecipe::Headings
  BurlRecipe::Headings.new(words.map { |text| BurlRecipe::HeadingItem.new(note, "#{note}-#{text}", text, 2) }.to_a)
end

private def find_kind(step : String) : BurlRecipe::Kind?
  BurlRecipe::Calls.step_reads("Recipe: R\n  #{step}", find_vocabulary(FindHost.new))[0].signature.result
end

describe "Find" do
  # Predicted: a list of what is asked for, by the words or by the query as
  # the note's format reads it, and a table's rows.
  it "knows what it gives before it runs" do
    {
      %(Find heading named "Log" in [[Plan]]) => BurlRecipe::Kind::Headings,
      %(Find "h2[Costs] table" in [[Plan]])   => BurlRecipe::Kind::Rows,
      %(Find "+home due:today" in [[Inbox]])  => BurlRecipe::Kind::Tasks,
      %(Find "Draft*" in [[Raw]])             => BurlRecipe::Kind::Lines,
      %(Find code in [[Plan]])                => BurlRecipe::Kind::Codes,
      %(Find note like "2026*" in [[Pages]])  => BurlRecipe::Kind::Notes,
      %(Find table named "Costs" in [[Plan]]) => BurlRecipe::Kind::Rows,
      %(Find "h2" in "Journal > {today}")     => BurlRecipe::Kind::Headings,
      %(Find "+home" in "Journal > {today}")  => BurlRecipe::Kind::Tasks,
    }.each { |step, kind| find_kind(step).should eq kind }
  end

  # `Find table named` in one note is the step that pins its table; in a
  # list of notes it is Find.
  it "reads a named table in a list of notes too" do
    steps = %(  Notes of [[Pages]] as pages\n  Find table named "Costs" in pages as a\n  Find table named "Costs" in [[Plan]] as b)
    find_marks(steps).should be_empty
    BurlRecipe::Calls.step_reads("Recipe: R\n#{steps}", find_vocabulary(FindHost.new)).last(2).map(&.signature.name)
      .should eq [BurlRecipe::Find::FIND, BurlRecipe::TaskSets::FIND_TABLE]
  end

  it "marks what the note's format has not got, and a query that does not read" do
    find_marks(%(  Find heading in [[Inbox]] as h)).should eq ["Inbox is a todo.txt note, so it has no headings."]
    find_marks(%(  Find "h2[Costs]" in [[Inbox]] as h))
      .should eq ["Inbox is a todo.txt note, and this query is for a markdown note. Write what matching takes, as +home due:today."]
    find_marks(%(  Find "h2[Costs" in [[Plan]] as h)).should eq ["Close the [ after h2 with a ]."]
    find_marks(%(  Find line named "a" in [[Plan]] as h)).should eq ["line takes like, not named."]
    find_marks(%(  Tasks of [[Inbox]] as t\n  Decompose t as q and rest\n  Find "{q}" in [[Plan]] as h))
      .should eq ["A value cannot stand where a type stands. Write the type, and put the value in its brackets, as h2[{title}]."]
    find_marks(%(  Find "h2[Costs] table" in [[Plan]] as rows)).should be_empty
  end

  it "takes one note or a list of them, and gives one list in their order" do
    host = FindHost.new
    host.found = {1_i64 => headings(1_i64, "a", "b"), 2_i64 => headings(2_i64, "c")} of Int64 => BurlRecipe::Run::Value
    steps = "  Notes of [[Pages]] as pages\n  Find heading in pages as all"
    find_marks(steps).should be_empty
    run = find_run(host, steps)
    run.bindings["all"].as(BurlRecipe::Headings).item_labels.should eq ["a", "b", "c"]
    # One question for the whole list, never one a note.
    host.asked.map(&.[0]).should eq [[1_i64, 2_i64]]
  end

  # Predicted: an empty list of the kind asked for, which a split into one
  # and the rest stops at with the message it has.
  it "gives an empty list for nothing, and a split of it stops" do
    run = find_run(FindHost.new, %(  Find heading named "Log" in [[Plan]] as logs\n  Find heading named "Log" in [[Plan]] as log and rest))
    run.bindings["logs"].should eq BurlRecipe::Headings.new([] of BurlRecipe::HeadingItem)
    run.records[1].reason.should eq "Find has 0 headings; this needs at least 1"
  end

  it "has no first, and says what to write" do
    find_marks(%(  Find first heading in [[Plan]] as h)).should eq [
      "Find gives a list. Leave out first, end the step with as h, and write First of h on the next line.",
    ]
  end

  it "stops at the first note that gives another kind" do
    host = FindHost.new
    host.found = {1_i64 => headings(1_i64, "a"), 2_i64 => BurlRecipe::Tasks.new([] of BurlRecipe::Task)} of Int64 => BurlRecipe::Run::Value
    find_run(host, %(  Notes of [[Pages]] as pages\n  Find "h2" in pages as all)).records[1].reason
      .should eq "Inbox gives tasks here, not headings"
  end

  # Predicted: the columns of both tables, a cell the row had none of empty.
  it "puts the rows of several notes' tables in one list" do
    host = FindHost.new
    host.found = {
      1_i64 => BurlRecipe::Rows.new(["A"], [BurlRecipe::Row.new({"A" => "1"})]),
      2_i64 => BurlRecipe::Rows.new(["B"], [BurlRecipe::Row.new({"B" => "2"})]),
    } of Int64 => BurlRecipe::Run::Value
    rows = find_run(host, "  Notes of [[Pages]] as pages\n  Find table in pages as all").bindings["all"].as(BurlRecipe::Rows)
    rows.columns.should eq ["A", "B"]
    rows.items.map(&.cells).should eq [{"A" => "1", "B" => ""}, {"A" => "", "B" => "2"}]
  end

  it "finds notes and files by their names, directly under the note" do
    run = find_run(FindHost.new, %(  Find note named "inbox" in [[Pages]] as n\n  Find attachment like "*.pdf" in [[Plan]] as f))
    run.bindings["n"].as(BurlRecipe::Notes).item_labels.should eq ["Inbox"]
    run.bindings["f"].as(BurlRecipe::Attachments).item_labels.should eq ["b.pdf"]
  end

  it "hands the notebook what was typed and what a value says, apart" do
    host = FindHost.new
    find_run(host, %(  Find "h2[{today}]" in [[Plan]] as h))
    host.asked[0][1].query.should eq BurlRecipe::Filled.new([{"h2[", false}, {"2026-12-21", true}, {"]", false}])
  end
end

describe "A step that takes a list and a place" do
  # Predicted: the list's own clause for a list, however many it holds, and
  # the place for one thing or a list no clause takes.
  it "gives a list to the clause for a list" do
    steps = %(Recipe: R\n  Find line in [[Plan]] as all\n  Find line in [[Plan]] as one and _\n  Find heading in [[Plan]] as heads\n) +
            %(  Drop all\n  Drop one\n  Drop heads\n  Drop line like "a" in [[Plan]])
    BurlRecipe::Calls.step_reads(steps, find_vocabulary(FindHost.new)).last(4).map(&.signature.name)
      .should eq ["spec.drops", "spec.drop", "spec.drop", "spec.drop"]
  end
end

describe "First of and Last of" do
  # Predicted: a list of the same kind, in its order, with what there is
  # when there are fewer.
  it "cuts a list at one end" do
    host = FindHost.new
    host.found = {1_i64 => headings(1_i64, "a", "b", "c")} of Int64 => BurlRecipe::Run::Value
    steps = "  Find heading in [[Plan]] as all\n  First of all as one\n  First 2 of all as two\n  Last of all as end\n" \
            "  Last 2 of all as ends\n  Last 9 of all as every\n  Last of all as latest and rest"
    find_marks(steps).should be_empty
    run = find_run(host, steps)
    {"one" => ["a"], "two" => ["a", "b"], "end" => ["c"], "ends" => ["b", "c"], "every" => ["a", "b", "c"], "rest" => [] of String}
      .each { |name, words| run.bindings[name].as(BurlRecipe::Headings).item_labels.should eq words }
    run.bindings["latest"].as(BurlRecipe::HeadingItem).words.should eq "c"
  end

  it "gives an empty list for an empty one" do
    run = find_run(FindHost.new, "  Find heading in [[Plan]] as all\n  First of all as one")
    run.bindings["one"].as(BurlRecipe::Headings).count.should eq 0
  end

  # The control: every kind of list has both, and a number from 1.
  it "takes every kind of list" do
    signatures = BurlRecipe::Find.signatures
    BurlRecipe::Kind.values.select(&.set?).each do |kind|
      signatures.count { |sig| sig.result == kind && BurlRecipe::Find::CUTS.has_key?(sig.name) }.should eq 4
    end
    find_marks("  Notes of [[Pages]] as p\n  First 0 of p as none").should_not be_empty
    find_marks("  Notes of [[Pages]] as p\n  First 3 of p as some").should be_empty
  end
end

describe "A cell" do
  # Predicted: a cell read from a note's table is text, braces and all; one
  # typed under a step is filled, once.
  it "is filled when a step typed it and never when a note did" do
    host = FindHost.new
    find_run(host, "  Rows of [[Plan]] as rows\n  Decompose rows as one and rest\n  Take one")
    find_run(host, "  Take:\n    | Who |\n    | {today} |")
    host.given.map(&.["Who"].as_s).should eq ["{today}", "2026-12-21"]
  end
end

private def find_tasks(note : Int64, *lines : String) : BurlRecipe::Tasks
  BurlRecipe::Tasks.new(lines.compact_map { |raw| BurlRecipe::TaskSets.task(note, raw) }.to_a)
end

# SPEC 4: `Tasks of` a list of notes gives the tasks of all of them, and
# `Notes of` a list of tasks gives the note each is in, each note once.
describe "Tasks of notes and Notes of tasks" do
  # Predicted: each reads as the one clause for what the name holds, so
  # neither step is marked, and the filters follow as for a note.
  it "reads by what the name holds" do
    steps = %(  Notes of [[Pages]] as pages\n  Tasks of pages with status "open" and matching "-due:" as undated\n) +
            %(  Notes of undated with status "live" as found\n  Tasks of undated without project "x" as same\n  Notes of pages as again)
    find_marks(steps).should be_empty
    BurlRecipe::Calls.step_reads("Recipe: R\n#{steps}", find_vocabulary(FindHost.new)).map(&.signature.result)
      .should eq [BurlRecipe::Kind::Notes, BurlRecipe::Kind::Tasks, BurlRecipe::Kind::Notes, BurlRecipe::Kind::Tasks, BurlRecipe::Kind::Notes]
  end

  # Predicted: one read for all the notes, the top-level tasks in the
  # list's order, a note with none left out; then each task's note once.
  it "gives every note's top-level tasks, and each task's note once" do
    host = FindHost.new
    host.found = {2_i64 => find_tasks(2_i64, "Call +a", "  Sub +a", "x 2026-12-20 Pay +a").as(BurlRecipe::Run::Value),
                  1_i64 => find_tasks(1_i64, "Plan +a").as(BurlRecipe::Run::Value)}
    run = find_run(host, %(  Notes of [[Pages]] as pages\n  Tasks of pages as all\n  Tasks of pages with status "open" as open\n  Notes of all as found))
    run.bindings["all"].as(BurlRecipe::Tasks).items.map(&.text).should eq ["Plan +a", "Call +a", "Pay +a"]
    run.bindings["open"].as(BurlRecipe::Tasks).items.map(&.text).should eq ["Plan +a", "Call +a"]
    run.bindings["found"].as(BurlRecipe::Notes).item_labels.should eq ["Plan", "Inbox"]
    host.asked.map { |notes, ask| {notes, ask.type} }.should eq [{[1_i64, 2_i64], "task"}, {[1_i64, 2_i64], "task"}]
  end

  # Predicted: no task gives no note, and nothing is asked for them.
  it "gives nothing for an empty list" do
    host = FindHost.new
    run = find_run(host, %(  Notes of [[Pages]] as pages\n  Tasks of pages as all\n  Notes of all as found\n  Tasks of all as same))
    run.bindings["found"].as(BurlRecipe::Notes).items.should be_empty
    run.bindings["same"].as(BurlRecipe::Tasks).items.should be_empty
  end

  # Predicted: one task, which is neither a note nor a list, is marked for
  # that as before.
  it "marks a step given one task" do
    find_marks(%(  Tasks of [[Inbox]] as all\n  Decompose all as one and rest\n  Tasks of one as x))
      .should contain("Tasks of takes several tasks, but one is one (line 3)")
  end
end

# burl-coordinator, 2026-12-22, for Paul to change: in a list, a note whose
# format can hold none of what is asked for gives nothing and the step goes
# on. One such note named alone is marked, as before.
describe "A note in a list that cannot hold what is asked for" do
  # Predicted: only the notes that can hold a task, and a heading, are asked.
  it "is passed over by Tasks of and by Find in words" do
    host = FindHost.new
    host.found = {2_i64 => find_tasks(2_i64, "Call").as(BurlRecipe::Run::Value)}
    run = find_run(host, %(  Notes of [[Mixed]] as pages\n  Tasks of pages as all\n  Find h2 in pages as parts))
    run.records.none?(&.outcome.failed?).should be_true
    run.bindings["all"].as(BurlRecipe::Tasks).items.map(&.text).should eq ["Call"]
    host.asked.map(&.[0]).should eq [[1_i64, 2_i64], [1_i64]]
    lines = FindHost.new
    find_run(lines, %(  Notes of [[Mixed]] as pages\n  Find line in pages as text))
    lines.asked.map(&.[0]).should eq [[1_i64, 2_i64, 3_i64]]
    find_marks(%(  Find heading in [[Inbox]] as h)).should eq ["Inbox is a todo.txt note, so it has no headings."]
  end

  # Predicted: every note is asked, since each reads a query its own way.
  it "is asked when the step has a query" do
    host = FindHost.new
    find_run(host, %(  Notes of [[Mixed]] as pages\n  Rows from pages taking count "h2" as counts))
    host.asked.map(&.[0]).should eq [[1_i64, 2_i64, 3_i64]]
  end

  # Predicted: the preview of a step that passed notes over says how many of
  # how many, and of what; a step that passed over none says nothing.
  it "is counted in the preview" do
    body = %(Recipe: R\n  Notes of [[Mixed]] as pages\n  Tasks of pages as all\n  Find table in pages as rows\n  Notes of [[Pages]] as known\n  Tasks of known as rest)
    host = FindHost.new
    vocabulary = find_vocabulary(host)
    reads = BurlRecipe::Calls.step_reads(body, vocabulary)
    run = BurlRecipe::Run.new(host, BurlRecipe::Run.planned(reads, reads, vocabulary, nil), Time.utc(2026, 12, 22))
    run.preview.map { |sight| sight.passed.try { |passed| {passed.notes, passed.over, passed.what} } }
      .should eq [nil, {3, 1, "tasks"}, {3, 2, "tables"}, nil, nil]
  end
end

# What the pass that reads a recipe's names found nothing for: each step's
# line, its words after Find, and what the gray note says.
private def finds_nothing(host : FindHost, steps : String) : Array({Int32, String, String})
  body = "Recipe: R\n#{steps}"
  vocabulary = find_vocabulary(host)
  reads = BurlRecipe::Calls.step_reads(body, vocabulary)
  run = BurlRecipe::Run.new(host, BurlRecipe::Run.planned(reads, reads, vocabulary, nil), Time.utc(2026, 12, 22))
  run.known_names
  run.nothing_found.map do |line, stops|
    raw = body.lines[line - 1]
    note = BurlRecipe::Find::Nothing.of(raw, reads.find!(&.line.== line), stops)
    {note.line, raw[note.start...note.stop], note.message}
  end
end

# burl-coordinator, 2026-12-21: a gray note on a Find that finds nothing now.
describe "a Find that finds nothing now" do
  it "is said on the words after Find" do
    finds_nothing(FindHost.new, %(  Find heading named "Log" in [[Plan]] as logs)).should eq [
      {2, %(heading named "Log" in [[Plan]]), "This finds nothing now."},
    ]
    finds_nothing(FindHost.new, %(  Find "h2" in [[Plan]])).should eq [{2, %("h2" in [[Plan]]), "This finds nothing now."}]
  end

  # A split into one and the rest needs an item, so a run stops there.
  it "says that a run would stop, when the step gives several names" do
    finds_nothing(FindHost.new, %(  Find heading in [[Plan]] as next and _)).should eq [
      {2, "heading in [[Plan]]", "This finds nothing now, so a run would stop here."},
    ]
  end

  # The control: the same step with something to find.
  it "is not said when something is found" do
    host = FindHost.new
    host.found = {1_i64 => headings(1_i64, "a")} of Int64 => BurlRecipe::Run::Value
    finds_nothing(host, %(  Find heading in [[Plan]] as all\n  Find heading in [[Plan]] as next and rest)).should be_empty
  end

  # Predicted: an empty list cut or counted is that step's own business, and
  # so is a read that is no Find.
  it "is said of Find alone" do
    finds_nothing(FindHost.new, %(  Find heading in [[Plan]] as all\n  First of all as top\n  Count all as n)).map(&.[0]).should eq [2]
  end

  # spec.row writes note 1, Plan, so what line 4 finds is not known yet.
  it "is not said below a step that writes the note" do
    host = FindHost.new
    steps = %(  Rows of [[Raw]] as r and rest\n  Take r\n  Find heading in [[Plan]] as all\n  Find heading in [[Raw]] as other)
    finds_nothing(host, steps).map(&.[0]).should eq [5]
  end
end

describe "a quote that remembers what it found" do
  # Predicted: the ids after the words are no part of what is looked for:
  # no mark, and the host is asked for the words alone, in a query and in
  # words, and the tokens still span the whole quote (slice 3, note 2892).
  it "is read without its ids" do
    thing, heading = "a" * 32, "b" * 32
    query = "\"h2[Costs] > table::#{thing}::#{heading}\""
    named = "heading named \"Costs::#{heading}\""
    [{query, "h2[Costs] > table"}, {named, "Costs"}].each do |place, words|
      find_marks("  Find #{place} in [[Plan]] as got").should be_empty
      host = FindHost.new
      find_run(host, "  Find #{place} in [[Plan]] as got")
      ask = host.asked[0][1]
      (ask.query || ask.words).not_nil!.text.should eq words
      reads = BurlRecipe::Calls.step_reads("Recipe: R\n  Find #{place} in [[Plan]] as got", find_vocabulary(host))
      token = reads[0].slots.map(&.[1]).find!(&.kind.quoted?)
      {token.text, token.ids.try(&.last)}.should eq({words, heading})
      (token.stop - token.start).should eq place.size - (place.index('"') || 0)
    end
  end

  # Predicted: two colons in a name are the name's own.
  it "keeps a name's own colons" do
    host = FindHost.new
    find_run(host, %(  Find heading named "Why:: now" in [[Plan]] as got))
    host.asked[0][1].words.not_nil!.text.should eq "Why:: now"
  end
end
