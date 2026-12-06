require "./spec_helper"

# Plan 430 RL3e, backlog (e): an attachment a step names `as x` carries
# the note it is on (Paul, REVIEW 2139, frame re-02).

# Two notes, Inbox and Pictures; Inbox holds shot.png. One built-in,
# attachment.rename, which renames a file on a note.
private class AttachHost < BurlRecipe::Run::Host
  getter files = {1_i64 => ["shot.png"], 2_i64 => [] of String}
  getter titles = {1_i64 => "Inbox", 2_i64 => "Pictures"}

  def verb?(verb : String) : Bool
    verb == "attachment.rename"
  end

  def preview(verb : String, args : JSON::Any) : BurlRecipe::Preview
    note, file = args["note"].as_i64, args["file"].as_s
    raise BurlRecipe::Refused.new("Note #{note} has no attachments") if @files[note].empty?
    BurlRecipe::Preview.new([BurlRecipe::Change.new(note, "attachment", file, args["name"].as_s)], [] of String)
  end

  def run(verb : String, args : JSON::Any) : BurlRecipe::Done
    note = args["note"].as_i64
    @files[note] = @files[note].map { |f| f == args["file"].as_s ? args["name"].as_s : f }
    BurlRecipe::Done.new(note, JSON.parse(%({"wrote": {"#{note}": "h"}, "data": {}})))
  end

  def undo(verb : String, undo : JSON::Any) : Nil
  end

  def check!(wrote : JSON::Any) : Nil
  end

  def atomically(& : ->) : Nil
    yield
  end

  def result_slot(verb : String) : String?
    "name"
  end

  def resolve(ref : BurlMd::WikiLinks::Ref) : Int64?
    @titles.key_for?(ref.target)
  end

  def title(note : Int64) : String?
    @titles[note]?
  end

  def child(parent : Int64?, title : String) : Int64?
    nil
  end

  def attachment_slots(verb : String) : {String, String}?
    {"note", "note"}
  end

  def scratch(name : String, samples : Array(BurlRecipe::SampleNote)) : BurlRecipe::Run::Host
    raise "no throwaway notebook here"
  end
end

private def attach_plan(body : String) : Array(BurlRecipe::Run::Step)
  none = [] of {Int64, String, String}
  resolve = ->(_ref : BurlMd::WikiLinks::Ref) { nil.as(Int64?) }
  rename = BurlRecipe::Signature.new("Rename attachment {file: attachment} of {note: note} to {name: text}",
    "attachment.rename", BurlRecipe::Kind::Attachment, BurlRecipe::Origin::BuiltIn)
  vocab = BurlRecipe::Vocabulary.new(none, resolve, [rename])
  reads = BurlRecipe::Calls.step_reads(body, vocab)
  # The recipe's own steps; a verb note's run when it is called.
  top = BurlRecipe::Parser.note(body).export.not_nil!.line
  BurlRecipe::Run.planned(reads.select(&.block.== top), reads, vocab, nil)
end

# A recipe that renames shot.png on Inbox `as shot`, then hands shot to a
# verb note whose one step renames it on the note the call names.
private ATTACH_VERB = "\n\nVerb: Keep {shot: attachment} of {from: note}\n  Doc: d\n  shot: the file\n  from: its note\n" \
                      "  Rename attachment shot of from to \"kept.png\""

describe "RL3e: an attachment binding carries its note" do
  # Predicted: shot binds the new name on Inbox, the note line 2 named.
  it "binds the renamed file with the note it is on" do
    host = AttachHost.new
    body = "Recipe: R\n  Rename attachment \"shot.png\" of [[Inbox]] to \"{today}.png\" as shot"
    run = BurlRecipe::Run.new(host, attach_plan(body), Time.utc(2026, 8, 23))
    run.step!.should be_true
    run.records[0].bindings["shot"].should eq BurlRecipe::Run::Attached.new(1_i64, "2026-08-23.png")
  end

  # Predicted: line 3 fails before its verb runs, saying where the file is,
  # and Pictures is untouched. Before RL3e it failed with the verb's own
  # "Note 2 has no attachments".
  it "fails a step that names the binding on another note, saying where it is" do
    host = AttachHost.new
    body = "Recipe: R\n  Rename attachment \"shot.png\" of [[Inbox]] to \"{today}.png\" as shot\n" \
           "  Rename attachment shot of [[Pictures]] to \"kept.png\""
    run = BurlRecipe::Run.new(host, attach_plan(body), Time.utc(2026, 8, 23))
    run.run!
    run.records[1].outcome.failed?.should be_true
    run.records[1].reason.should eq "shot is on Inbox, not Pictures"
    host.files[2_i64].should be_empty
  end

  # Predicted: the control. On the note it is on, the step runs.
  it "runs a step that names the binding on the note it is on" do
    host = AttachHost.new
    body = "Recipe: R\n  Rename attachment \"shot.png\" of [[Inbox]] to \"{today}.png\" as shot\n" \
           "  Rename attachment shot of [[Inbox]] to \"kept.png\""
    run = BurlRecipe::Run.new(host, attach_plan(body), Time.utc(2026, 8, 23))
    run.run!
    run.status.done?.should be_true
    host.files[1_i64].should eq ["kept.png"]
  end

  # Predicted (RL3 backlog): passed into a verb, shot keeps its note, so
  # the verb's step on Pictures fails as line 3 above does, under the
  # call's "line N of <verb>:". Before, shot arrived as the bare name
  # "2026-08-23.png" and the verb failed with "Note 2 has no attachments".
  it "fails a step inside a verb that names the binding on another note" do
    host = AttachHost.new
    body = "Recipe: R\n  Rename attachment \"shot.png\" of [[Inbox]] to \"{today}.png\" as shot\n" \
           "  Keep shot of [[Pictures]]" + ATTACH_VERB
    run = BurlRecipe::Run.new(host, attach_plan(body), Time.utc(2026, 8, 23))
    run.run!
    run.records[1].outcome.failed?.should be_true
    run.records[1].reason.should eq "line 9 of Keep: shot is on Inbox, not Pictures"
    host.files[2_i64].should be_empty
  end

  # Predicted: the control. Passed with the note it is on, the verb runs.
  it "runs a verb given the binding with the note it is on" do
    host = AttachHost.new
    body = "Recipe: R\n  Rename attachment \"shot.png\" of [[Inbox]] to \"{today}.png\" as shot\n" \
           "  Keep shot of [[Inbox]]" + ATTACH_VERB
    run = BurlRecipe::Run.new(host, attach_plan(body), Time.utc(2026, 8, 23))
    run.run!
    run.status.done?.should be_true
    host.files[1_i64].should eq ["kept.png"]
  end
end
