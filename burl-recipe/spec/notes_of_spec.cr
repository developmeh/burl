require "./spec_helper"

# Plan 430, RL8 unit 5c (plan 2767 Q6; REVIEW 2772 Q3): `Notes of` gives
# the notes directly under a note, in tree order, as a list, or filters a
# list it is given, chosen by kind as `Tasks of` is. Archived children
# are included (Paul: "Yes, with with status "archived" to pick them
# out"); `with status` takes "archived" or "live", and `with title` keeps
# the notes titled so, ignoring case. Each example says what was
# predicted.
#
# Archiving moves a note into the Archive section, so a live note never
# has an archived child: archived children are found under an archived
# note, or the Archive section. The host here also holds a note whose
# children are mixed, which a notebook never gives from one note, so the
# filter is seen picking per note.

# Notes by id: each with its title, whether it is archived and its
# children's ids, in tree order.
private class NotesOfHost < BurlRecipe::Run::Host
  NOTES = {
    10_i64 => {"Projects", false, [11_i64, 12_i64]},
    11_i64 => {"Alpha", false, [] of Int64},
    12_i64 => {"Beta", false, [] of Int64},
    20_i64 => {"Old", true, [21_i64, 22_i64]},
    21_i64 => {"Gamma", true, [] of Int64},
    22_i64 => {"Delta", true, [] of Int64},
    30_i64 => {"Mixed", false, [11_i64, 21_i64, 12_i64]},
  }

  def collection(note : Int64, kind : BurlRecipe::Kind) : BurlRecipe::Run::Value
    raise BurlRecipe::Refused.new("no notes here") unless kind.notes?
    _, _, children = NOTES[note]? || raise BurlRecipe::Refused.new("no note #{note}")
    BurlRecipe::Notes.new(children.map { |id| BurlRecipe::NoteItem.new(id, NOTES[id][0], NOTES[id][1]) })
  end

  def verb?(verb : String) : Bool
    false
  end

  def preview(verb : String, args : JSON::Any) : BurlRecipe::Preview
    raise BurlRecipe::Refused.new("no verbs")
  end

  def run(verb : String, args : JSON::Any) : BurlRecipe::Done
    raise BurlRecipe::Refused.new("no verbs")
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
    NOTES.find { |_, (title, _, _)| title == ref.target }.try(&.[0])
  end

  def title(note : Int64) : String?
    NOTES[note]?.try(&.[0])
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

private def notes_of_vocab : BurlRecipe::Vocabulary
  host = NotesOfHost.new
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { host.resolve(ref) }
  BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, [] of BurlRecipe::Signature)
end

private def notes_of_lint(body : String) : Array({Int32, String})
  vocabulary = notes_of_vocab
  BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), 9_i64, title: "R").run
    .reject(&.info).map { |p| {p.line, p.message} }
end

private def notes_of_kinds(body : String) : Hash(String, BurlRecipe::Kind)
  vocabulary = notes_of_vocab
  linter = BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), 9_i64, title: "R")
  linter.run
  linter.bindings.transform_values(&.kind)
end

private def notes_of_run(body : String) : BurlRecipe::Run
  vocabulary = notes_of_vocab
  reads = BurlRecipe::Calls.step_reads(body, vocabulary)
  top = BurlRecipe::Parser.note(body).export.not_nil!.line
  run = BurlRecipe::Run.new(NotesOfHost.new, BurlRecipe::Run.planned(reads.select(&.block.== top), reads, vocabulary, nil), Time.utc(2026, 12, 20))
  run.run!
  run
end

# The titles the recipe's steps bind as `got`.
private def notes_of_titles(steps : String) : Array(String)
  run = notes_of_run("Recipe: R\n#{steps}")
  failed = run.records.find(&.outcome.failed?)
  raise "failed: #{failed.reason}" if failed
  run.bindings["got"].as(BurlRecipe::Notes).item_labels
end

describe "Notes of, for a note or a list (RL8 unit 5c)" do
  # Predicted: Notes of binds notes, and Decompose splits them into a
  # note and the rest.
  it "binds notes, which Decompose splits into notes" do
    body = "Recipe: R\n  Notes of [[Projects]] as all\n  Decompose all as first and rest"
    notes_of_lint(body).should be_empty
    kinds = notes_of_kinds(body)
    kinds["all"].should eq BurlRecipe::Kind::Notes
    kinds["first"].should eq BurlRecipe::Kind::Note
    kinds["rest"].should eq BurlRecipe::Kind::Notes
  end

  # Predicted (Q3, side a): a live note's children are its live
  # children, in tree order.
  it "gives a live note's children in tree order" do
    notes_of_titles("  Notes of [[Projects]] as got").should eq ["Alpha", "Beta"]
    notes_of_titles(%(  Notes of [[Projects]] with status "live" as got)).should eq ["Alpha", "Beta"]
    notes_of_titles(%(  Notes of [[Projects]] with status "archived" as got)).should be_empty
  end

  # Predicted (Q3, side b): an archived note's children are all given,
  # and all archived.
  it "includes archived children" do
    notes_of_titles("  Notes of [[Old]] as got").should eq ["Gamma", "Delta"]
    notes_of_titles(%(  Notes of [[Old]] with status "archived" as got)).should eq ["Gamma", "Delta"]
    notes_of_titles(%(  Notes of [[Old]] with status "live" as got)).should be_empty
  end

  # Predicted (Q3, side c): with status picks out the archived notes, or
  # the live ones, of a list that holds both.
  it "picks the archived or the live notes out of a mixed list" do
    notes_of_titles("  Notes of [[Mixed]] as got").should eq ["Alpha", "Gamma", "Beta"]
    notes_of_titles(%(  Notes of [[Mixed]] with status "archived" as got)).should eq ["Gamma"]
    notes_of_titles(%(  Notes of [[Mixed]] with status "live" as got)).should eq ["Alpha", "Beta"]
  end

  # Predicted (burl-coordinator, 2026-12-22): a note in Deleted is neither
  # live nor archived, whichever mark it had before; with no status it is
  # given, and without status "live" keeps it, not being live.
  it "takes a note in Deleted for neither live nor archived" do
    binned = BurlRecipe::Notes.new([
      BurlRecipe::NoteItem.new(1_i64, "Live", false),
      BurlRecipe::NoteItem.new(2_i64, "Archived", true),
      BurlRecipe::NoteItem.new(3_i64, "Binned", false, deleted: true),
      BurlRecipe::NoteItem.new(4_i64, "Archived, then binned", true, deleted: true),
    ])
    live = BurlRecipe::TaskSets.notes_with_status(binned, "live")
    live.item_labels.should eq ["Live"]
    BurlRecipe::TaskSets.notes_with_status(binned, "archived").item_labels.should eq ["Archived"]
    BurlRecipe::TaskSets.without(binned, live).item_labels.should eq ["Archived", "Binned", "Archived, then binned"]
  end

  # Predicted: with title keeps the notes titled so, ignoring case, and
  # two filters joined by and hold in either order.
  it "keeps the notes with a title, and joins filters with and" do
    notes_of_titles(%(  Notes of [[Mixed]] with title "beta" as got)).should eq ["Beta"]
    notes_of_titles(%(  Notes of [[Mixed]] with title "gamma" and status "live" as got)).should be_empty
    notes_of_titles(%(  Notes of [[Mixed]] with status "archived" and title "Gamma" as got)).should eq ["Gamma"]
    notes_of_lint(%(Recipe: R\n  Notes of [[Mixed]] with title "a" and status "live" as a\n) +
                  %(  Notes of a with status "live" and title "b" as b)).should be_empty
  end

  # Predicted: a list filters as a note does.
  it "filters a list as it filters a note" do
    notes_of_titles(%(  Notes of [[Mixed]] as all\n  Notes of all with status "live" as got))
      .should eq notes_of_titles(%(  Notes of [[Mixed]] with status "live" as got))
  end

  # Predicted: each item is a note, by its id, for the steps that take one.
  it "gives each item as its note" do
    run = notes_of_run("Recipe: R\n  Notes of [[Projects]] as all\n  Decompose all as first and rest")
    run.status.done?.should be_true
    run.bindings["first"].should eq 11_i64
    run.bindings["rest"].as(BurlRecipe::Notes).item_labels.should eq ["Beta"]
  end

  # Predicted: a status other than the two words is marked where it is
  # written; "open" is a task's word.
  it "marks a status that is not archived or live" do
    notes_of_lint(%(Recipe: R\n  Notes of [[Projects]] with status "open" as got))
      .should eq [{2, %(status is "archived" or "live".)}]
  end

  it "counts its items in notes" do
    BurlRecipe::Notes.new([BurlRecipe::NoteItem.new(1_i64, "A", false)]).noun.should eq "1 note"
  end
end
