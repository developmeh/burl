require "./spec_helper"

# Plan 430, slice NAMES (note 2884): the value of every name a recipe
# binds, read from the plan a preview compiles, writing nothing. The value
# card shows them. Two notes of tasks, a table, and two verbs that write:
# one whose result is known only once it has run.
private class NamesHost < BurlRecipe::Run::Host
  getter reads = 0
  getter wrote = 0
  property inbox = ["Buy stamps +home", "Call plumber +home", "Read a book +fun"]

  def collection(note : Int64, kind : BurlRecipe::Kind) : BurlRecipe::Run::Value
    @reads += 1
    raise BurlRecipe::Refused.new("Team is not a todo.txt note") if note == 3_i64
    lines = note == 1_i64 ? @inbox : [] of String
    BurlRecipe::Tasks.new(lines.compact_map { |raw| BurlRecipe::TaskSets.task(note, raw) })
  end

  def verb?(verb : String) : Bool
    {"note.retitle", "file.rename"}.includes?(verb)
  end

  def preview(verb : String, args : JSON::Any) : BurlRecipe::Preview
    BurlRecipe::Preview.new([BurlRecipe::Change.new(args["id"].as_i64, "title", nil, "x")], [] of String)
  end

  def run(verb : String, args : JSON::Any) : BurlRecipe::Done
    @wrote += 1
    raise BurlRecipe::Refused.new("nothing runs here")
  end

  def undo(verb : String, undo : JSON::Any) : Nil
  end

  def check!(wrote : JSON::Any) : Nil
  end

  def atomically(& : ->) : Nil
    yield
  end

  def result_slot(verb : String) : String?
    verb == "file.rename" ? "name" : nil
  end

  def resolve(ref : BurlMd::WikiLinks::Ref) : Int64?
    {"Inbox" => 1_i64, "Today" => 2_i64, "Team" => 3_i64}[ref.target]?
  end

  def title(note : Int64) : String?
    "note #{note}"
  end

  def child(parent : Int64?, title : String) : Int64?
    nil
  end

  def attachment_slots(verb : String) : {String, String}?
    nil
  end

  def scratch(name : String, samples : Array(BurlRecipe::SampleNote)) : BurlRecipe::Run::Host
    raise "no throwaway notebook here"
  end
end

private def names_run(host : NamesHost, steps : String) : BurlRecipe::Run
  built_ins = [
    BurlRecipe::Signature.new("Rename {id: note} to {title: text}", "note.retitle", BurlRecipe::Kind::Note, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Rename file of {id: note} to {name: text}", "file.rename", BurlRecipe::Kind::Text, BurlRecipe::Origin::BuiltIn),
  ]
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { host.resolve(ref) }
  vocabulary = BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, built_ins)
  reads = BurlRecipe::Calls.step_reads("Recipe: R\n#{steps}", vocabulary)
  BurlRecipe::Run.new(host, BurlRecipe::Run.planned(reads, reads, vocabulary, nil), Time.utc(2026, 8, 23))
end

private def known(host : NamesHost, steps : String) : Hash(String, BurlRecipe::Run::Known)
  names_run(host, steps).known_names.to_h { |k| {k.name, k} }
end

# `steps` as a recipe note with `verbs` under it, its private verbs: the
# recipe's own steps are planned, as a pass plans them.
private def called(host : NamesHost, steps : String, verbs : String) : {Hash(String, BurlRecipe::Run::Known), Int32}
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { host.resolve(ref) }
  built_ins = [
    BurlRecipe::Signature.new("Rename {id: note} to {title: text}", "note.retitle", BurlRecipe::Kind::Note, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Pin {t: task} to {n: note}", "tasks.pin", nil, BurlRecipe::Origin::BuiltIn),
  ]
  vocabulary = BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, built_ins)
  text = "Recipe: R\n#{steps}\n#{verbs}"
  reads = BurlRecipe::Calls.step_reads(text, vocabulary)
  own = reads.select(&.block.== 1)
  own.size.should eq steps.strip.lines.size
  asked = 0
  run = BurlRecipe::Run.new(host, BurlRecipe::Run.planned(own, reads, vocabulary, nil, body: text), Time.utc(2026, 8, 23))
  run.before_step = -> { asked += 1; nil }
  {run.known_names.to_h { |k| {k.name, k} }, asked}
end

private FILE_VERB = <<-TEXT
  Verb: File {items: tasks} into {dest: note}
    Doc: Files the first, then the rest.
    items: the tasks
    dest: where they go
    Decompose items as task and others
    Pin task to dest
    File others into dest

  Verb: File {items: no tasks} into {dest: note}
    Doc: Nothing is left.
    items: the tasks
    dest: where they go
  TEXT

private TIDY_VERB = "Verb: Tidy {x: note}\n  Doc: Tidies.\n  x: the note\n  Rename x to \"Done\""

private READ = "  Tasks of [[Inbox]] with status \"open\" as late\n"

describe "BurlRecipe::Run#known_names" do
  it "gives what a reading step read, and the line that read it" do
    host = NamesHost.new
    late = known(host, READ)["late"]
    late.line.should eq 2
    late.value.as(BurlRecipe::Tasks).items.map(&.text).should eq ["Buy stamps +home", "Call plumber +home", "Read a book +fun"]
    late.waits_on.should be_nil
    late.reason.should be_nil
    host.wrote.should eq 0
  end

  # What `Foresight` cannot say: it carries one name for a step.
  it "gives every name of a step that binds several" do
    names = known(NamesHost.new, READ + "  Decompose late as next and others")
    names["next"].value.as(BurlRecipe::Task).text.should eq "Buy stamps +home"
    names["others"].value.as(BurlRecipe::Tasks).count.should eq 2
    names["next"].line.should eq 3
  end

  # Predicted: the renamed note is known only once line 2 has run, and so
  # is nothing that reads it.
  it "gives a writing step's name no value, and the line it waits on" do
    box = known(NamesHost.new, "  Rename [[Inbox]] to \"Done\" as box")["box"]
    box.value.should be_nil
    box.waits_on.should eq 2
  end

  # As frame vn-verb-preview draws it: "shot = 2026-08-23.png".
  it "gives a writing step's name its value when its verb says which slot it is" do
    shot = known(NamesHost.new, "  Rename file of [[Inbox]] to \"{today}.png\" as shot")["shot"]
    shot.value.should eq "2026-08-23.png"
    shot.waits_on.should be_nil
  end

  # Line 2 writes Inbox, so line 3's read waits on line 2, not on itself.
  it "gives a read of a note an earlier step writes the line that writes it" do
    late = known(NamesHost.new, "  Rename [[Inbox]] to \"Done\"\n" + READ)["late"]
    late.value.should be_nil
    late.waits_on.should eq 2
  end

  it "gives a step that would fail its reason" do
    crew = known(NamesHost.new, "  Tasks of [[Team]] with status \"open\" as crew")["crew"]
    crew.value.should be_nil
    crew.reason.should eq "would fail: Team is not a todo.txt note"
  end

  # An empty list is a value: the card says "no tasks", not "not known".
  it "gives an empty list as a value" do
    none = known(NamesHost.new, "  Tasks of [[Today]] with status \"open\" as none")["none"]
    none.value.as(BurlRecipe::Tasks).count.should eq 0
  end

  it "gives the date words, which no line binds" do
    names = known(NamesHost.new, READ)
    names["today"].value.should eq "2026-08-23"
    names["yesterday"].value.should eq "2026-08-22"
    names["today"].line.should eq 0
  end

  # burl-coordinator, 2026-12-21: a pass gives way before each step.
  # Predicted: the block is asked before each of the three steps, and
  # raising at the second leaves the third unread.
  it "asks before each step, and stops where it is told to" do
    host = NamesHost.new
    asked = 0
    run = names_run(host, READ + READ.sub("late", "b") + READ.sub("late", "c"))
    run.before_step = -> { asked += 1; nil }
    run.known_names
    asked.should eq 3
    host.reads.should eq 3

    host = NamesHost.new
    asked = 0
    run = names_run(host, READ + READ.sub("late", "b") + READ.sub("late", "c"))
    run.before_step = -> { asked += 1; raise BurlRecipe::Run::GaveWay.new if asked == 2; nil }
    expect_raises(BurlRecipe::Run::GaveWay) { run.known_names }
    host.reads.should eq 1
  end

  # burl-coordinator, 2026-12-22, after a pass over 10000 open tasks
  # overflowed the stack: a list call nests one level per item, a stack
  # overflow cannot be rescued, and a pass runs with nobody asking. Before
  # the change this example ends the whole spec run. Predicted: the pass is
  # asked once for each of the recipe's own steps, so it entered no verb.
  it "does not go through a list, however long" do
    host = NamesHost.new
    host.inbox = Array.new(20_000) { |i| "Task #{i}" }
    names, asked = called(host, READ + "  File late into [[Today]]\n" + READ.sub("late", "after"), FILE_VERB)
    names["late"].value.as(BurlRecipe::Tasks).count.should eq 20_000
    names["after"].value.should be_nil
    names["after"].waits_on.should eq 3
    asked.should eq 3
    host.wrote.should eq 0
  end

  # Strict: the pass does not know what a verb writes, so any note may
  # have changed by then. What was read before the call stays known, and so
  # does what is taken from it, since neither reads a note again.
  it "gives every read of a note after a call the line of the call" do
    names, _ = called(NamesHost.new, READ + "  Tidy [[Today]]\n  Decompose late as next and others\n" + READ.sub("late", "again"), TIDY_VERB)
    names["late"].value.as(BurlRecipe::Tasks).count.should eq 3
    names["next"].value.as(BurlRecipe::Task).text.should eq "Buy stamps +home"
    names["again"].waits_on.should eq 3
  end

  # Count and Declare make a value from values and read no note.
  it "gives a count and a made row after a call their values" do
    names, _ = called(NamesHost.new, READ + "  Tidy [[Today]]\n  Count late as total\n  Declare \"home\" as place", TIDY_VERB)
    names["total"].value.should eq "3"
    names["place"].value.should be_a(BurlRecipe::Row)
  end

  # The last call above the read, not the first.
  it "names the nearest call when there are several" do
    names, _ = called(NamesHost.new, "  Tidy [[Today]]\n  Tidy [[Inbox]]\n" + READ, TIDY_VERB)
    names["late"].waits_on.should eq 3
  end

  # Line 3 waits on the name line 2 sets, and still writes what nobody knows.
  it "counts a call that is itself waiting on a name" do
    names, _ = called(NamesHost.new, "  Rename [[Today]] to \"Done\" as box\n  Tidy box\n" + READ, TIDY_VERB)
    names["late"].waits_on.should eq 3
  end

  # A step that would fail as the notes are now may pass once the call has
  # run, so its name waits and gives no reason.
  it "does not say a read after a call would fail" do
    names, _ = called(NamesHost.new, "  Tidy [[Today]]\n  Tasks of [[Team]] with status \"open\" as crew", TIDY_VERB)
    names["crew"].reason.should be_nil
    names["crew"].waits_on.should eq 2
  end

  # The skip is the pass's alone: a preview of the same run still goes in.
  it "leaves a later preview of the run whole" do
    host = NamesHost.new
    resolve = ->(ref : BurlMd::WikiLinks::Ref) { host.resolve(ref) }
    vocabulary = BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve,
      [BurlRecipe::Signature.new("Rename {id: note} to {title: text}", "note.retitle", BurlRecipe::Kind::Note, BurlRecipe::Origin::BuiltIn)])
    text = "Recipe: R\n  Tidy [[Today]]\n\n#{TIDY_VERB}"
    reads = BurlRecipe::Calls.step_reads(text, vocabulary)
    run = BurlRecipe::Run.new(host, BurlRecipe::Run.planned(reads.select(&.block.== 1), reads, vocabulary, nil, body: text), Time.utc(2026, 8, 23))
    run.known_names
    run.compile[0].should be_a(BurlRecipe::Run::Plan::Call)
  end
end
