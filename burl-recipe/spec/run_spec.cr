require "./spec_helper"

# Plan 430 RL3c2: the interpreter, run against a host with no notebook
# (AC 4), and the top-level step out that came with it from the backend
# (burl-coordinator's condition 2; mut2's owed test, recipe_verb_run_spec).

# A notebook of titles, and two built-ins: Rename, which retitles a note,
# and Archive, which marks one archived. Each write can be undone.
private class FakeHost < BurlRecipe::Run::Host
  getter titles = {} of Int64 => String
  getter archived = Set(Int64).new
  getter calls = [] of String

  def initialize(titles : Hash(String, Int64))
    titles.each { |title, id| @titles[id] = title }
  end

  def verb?(verb : String) : Bool
    {"note.retitle", "note.archive"}.includes?(verb)
  end

  def preview(verb : String, args : JSON::Any) : BurlRecipe::Preview
    id = args["id"].as_i64
    change = case verb
             when "note.retitle"
               @titles[id] == args["title"].as_s ? nil : BurlRecipe::Change.new(id, "title", @titles[id], args["title"].as_s)
             else
               @archived.includes?(id) ? nil : BurlRecipe::Change.new(id, "archived", "false", "true")
             end
    BurlRecipe::Preview.new(change ? [change] : [] of BurlRecipe::Change, [] of String)
  end

  def run(verb : String, args : JSON::Any) : BurlRecipe::Done
    id = args["id"].as_i64
    @calls << "#{verb} #{id}"
    before = @titles[id]
    if verb == "note.retitle"
      @titles[id] = args["title"].as_s
    else
      @archived << id
    end
    BurlRecipe::Done.new(id, JSON.parse({"wrote" => {id.to_s => "h"}, "data" => {"before" => before}}.to_json))
  end

  def undo(verb : String, undo : JSON::Any) : Nil
    id = undo["wrote"].as_h.keys.first.to_i64
    verb == "note.retitle" ? (@titles[id] = undo["data"]["before"].as_s) : @archived.delete(id)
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
    parent ? nil : @titles.key_for?(title)
  end

  def attachment_slots(verb : String) : {String, String}?
    nil
  end

  def scratch(name : String, samples : Array(BurlRecipe::SampleNote)) : BurlRecipe::Run::Host
    raise "no throwaway notebook here"
  end
end

private def run_vocab(verbs = [] of {Int64, String, String}) : BurlRecipe::Vocabulary
  built_ins = [
    BurlRecipe::Signature.new("Rename {id: note} to {title: text}", "note.retitle", BurlRecipe::Kind::Note, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Archive {id: note}", "note.archive", BurlRecipe::Kind::Note, BurlRecipe::Origin::BuiltIn),
  ]
  BurlRecipe::Vocabulary.new(verbs, ->(_ref : BurlMd::WikiLinks::Ref) { nil.as(Int64?) }, built_ins)
end

# The recipe's own steps, planned as the backend plans them.
private def run_plan(body : String, vocabulary : BurlRecipe::Vocabulary) : Array(BurlRecipe::Run::Step)
  reads = BurlRecipe::Calls.step_reads(body, vocabulary)
  top = BurlRecipe::Parser.note(body).export.not_nil!.line
  BurlRecipe::Run.planned(reads.select(&.block.== top), reads, vocabulary, nil)
end

private RUN_DAY = Time.utc(2026, 12, 4)

describe BurlRecipe::Run do
  # Predicted: line 2 binds x to A's id, line 3 retitles x and binds y to
  # the same note, and line 4 writes y's title into D's. Each record keeps
  # the bindings after its own step.
  it "runs a three-step recipe against a host, each binding after each step" do
    host = FakeHost.new({"A" => 1_i64, "D" => 2_i64})
    body = "Recipe: R\n  Rename [[A]] to \"A {today}\" as x\n  Rename x to \"C\" as y\n  Rename [[D]] to \"{y} and D\""
    run = BurlRecipe::Run.new(host, run_plan(body, run_vocab), RUN_DAY)
    run.step!.should be_true
    run.records[0].bindings["x"].should eq 1_i64
    host.titles[1_i64].should eq "A 2026-12-04"
    run.step!.should be_true
    run.records[1].bindings["y"].should eq 1_i64
    host.titles[1_i64].should eq "C"
    run.step!.should be_true
    run.records[2].bindings["x"].should eq 1_i64
    host.titles[2_i64].should eq "C and D"
    run.status.done?.should be_true
    run.records.map(&.outcome).all?(&.written?).should be_true
  end

  # Predicted: the undo takes every write back, last first, and the run
  # stops with each record back to not run.
  it "undoes every write, last first" do
    host = FakeHost.new({"A" => 1_i64})
    body = "Recipe: R\n  Rename [[A]] to \"B\" as x\n  Archive x"
    run = BurlRecipe::Run.new(host, run_plan(body, run_vocab), RUN_DAY)
    run.run!
    run.wrote?.should be_true
    run.undo!
    host.titles[1_i64].should eq "A"
    host.archived.should be_empty
    run.status.stopped?.should be_true
    run.records.map(&.outcome).all?(&.pending?).should be_true
  end

  # Predicted: with no call entered there is nothing to step out of, so a
  # step out is one step: the call runs whole and the run pauses before
  # the last line. Running the recipe's frame to its end instead would
  # rename D and finish the run.
  it "steps out in the recipe's own frame as one step, not the rest of the recipe" do
    host = FakeHost.new({"A" => 1_i64, "B" => 2_i64, "D" => 3_i64})
    body = "Recipe: R\n  Archive both [[A]] and [[B]]\n  Rename [[D]] to \"E\"\n\n" \
           "Verb: Archive both {a: note} and {b: note}\n  Doc: d\n  a: one\n  b: two\n  Archive a\n  Archive b"
    run = BurlRecipe::Run.new(host, run_plan(body, run_vocab), RUN_DAY)
    run.step_out!.should be_true
    run.status.paused?.should be_true
    run.frames.size.should eq 1
    run.next_index.should eq 1
    host.archived.should eq Set{1_i64, 2_i64}
    host.titles[3_i64].should eq "D"
  end

  # Predicted: inside a call, step out finishes the call's own steps only.
  it "steps out of a call it stepped into, and pauses after the call" do
    host = FakeHost.new({"A" => 1_i64, "B" => 2_i64, "D" => 3_i64})
    body = "Recipe: R\n  Archive both [[A]] and [[B]]\n  Rename [[D]] to \"E\"\n\n" \
           "Verb: Archive both {a: note} and {b: note}\n  Doc: d\n  a: one\n  b: two\n  Archive a\n  Archive b"
    run = BurlRecipe::Run.new(host, run_plan(body, run_vocab), RUN_DAY)
    run.step_into!.should be_true
    run.step!.should be_true
    host.calls.should eq ["note.archive 1"]
    run.step_out!.should be_true
    run.frames.size.should eq 1
    run.records[0].outcome.written?.should be_true
    run.next_index.should eq 1
    host.titles[3_i64].should eq "D"
  end
end
