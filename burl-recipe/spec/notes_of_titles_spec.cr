require "./spec_helper"

# Plan 430, RL8 unit 6c (REVIEW 2774 Q2, Paul: "A `without` word"; REVIEW
# 2488 questions 5 and 8): `Notes of` keeps notes by their whole title,
# ignoring case, as written (`with title`), by a pattern over the whole
# title where `?` is one character and `*` any run (`with title like
# "2026-??-??"`), or by a regular expression the whole title matches
# (`with title matching "Week [0-9]+ plan"`), as REVIEW 2488 ruled and
# SPEC 4 states it. `without` in place of `with` leaves out what
# `with` would keep, on every reader's fields, so Tasks of gains `without
# status` and `without project`. Each is a filter of its own, written at
# most once. Each example says what was predicted.

# A project's notes by id: its title and children, in tree order.
private class TitlesHost < BurlRecipe::Run::Host
  NOTES = {
    10_i64 => {"tutabridge", [11_i64, 12_i64, 13_i64, 14_i64, 15_i64]},
    11_i64 => {"2026-12-20", [] of Int64},
    12_i64 => {"Finish Day", [] of Int64},
    13_i64 => {"Week 51 plan", [] of Int64},
    14_i64 => {"2026-12-21", [] of Int64},
    15_i64 => {"Bridge notes", [] of Int64},
    20_i64 => {"Inbox", [] of Int64},
  }

  def collection(note : Int64, kind : BurlRecipe::Kind) : BurlRecipe::Run::Value
    if kind.tasks?
      lines = ["Buy stamps +home", "x 2026-12-20 Water plants +home", "Read a book +fun"]
      return BurlRecipe::Tasks.new(lines.compact_map { |raw| BurlRecipe::TaskSets.task(note, raw) })
    end
    _, children = NOTES[note]? || raise BurlRecipe::Refused.new("no note #{note}")
    BurlRecipe::Notes.new(children.map { |id| BurlRecipe::NoteItem.new(id, NOTES[id][0], false) })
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
    NOTES.find { |_, (title, _)| title == ref.target }.try(&.[0])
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

private def titles_vocab : BurlRecipe::Vocabulary
  host = TitlesHost.new
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { host.resolve(ref).as(Int64?) }
  BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, [] of BurlRecipe::Signature)
end

private def titles_lint(body : String) : Array({Int32, String})
  vocabulary = titles_vocab
  BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), 9_i64, title: "R").run
    .reject(&.info).map { |p| {p.line, p.message} }
end

# The labels the recipe's last step binds as `got`.
private def titles_got(steps : String) : Array(String)
  body = "Recipe: R\n#{steps}"
  vocabulary = titles_vocab
  reads = BurlRecipe::Calls.step_reads(body, vocabulary)
  top = BurlRecipe::Parser.note(body).export.not_nil!.line
  run = BurlRecipe::Run.new(TitlesHost.new, BurlRecipe::Run.planned(reads.select(&.block.== top), reads, vocabulary, nil), Time.utc(2026, 12, 21))
  run.run!
  failed = run.records.find(&.outcome.failed?)
  raise "failed: #{failed.reason}" if failed
  run.bindings["got"].as(BurlRecipe::SetValue).item_labels
end

describe "Notes of by title, and without (RL8 unit 6c)" do
  # Predicted: `?` is one character, so only the dated notes match.
  it "keeps the notes whose whole title a pattern matches" do
    titles_got(%(  Notes of [[tutabridge]] with title like "2026-??-??" as got)).should eq ["2026-12-20", "2026-12-21"]
    titles_got(%(  Notes of [[tutabridge]] with title like "*notes" as got)).should eq ["Bridge notes"]
    titles_got(%(  Notes of [[tutabridge]] with title like "week*" as got)).should eq ["Week 51 plan"]
    titles_got(%(  Notes of [[tutabridge]] with title like "notes" as got)).should be_empty
  end

  # Predicted: a regular expression the whole title matches, case ignored:
  # part of a title is not enough.
  it "keeps the notes whose whole title a regular expression matches" do
    titles_got(%(  Notes of [[tutabridge]] with title matching "Week [0-9]+ plan" as got)).should eq ["Week 51 plan"]
    titles_got(%(  Notes of [[tutabridge]] with title matching "[0-9-]+" as got)).should eq ["2026-12-20", "2026-12-21"]
    titles_got(%(  Notes of [[tutabridge]] with title matching "Week" as got)).should be_empty
  end

  # Predicted (Paul's Finish Day line, REVIEW 2774 Q2): every note but
  # Finish Day and the dated ones.
  it "leaves out what without names, as in Finish Day" do
    titles_got(%(  Notes of [[tutabridge]] without title "Finish Day" and without title like "????-??-??" as got))
      .should eq ["Week 51 plan", "Bridge notes"]
    titles_got(%(  Notes of [[tutabridge]] without title matching "[0-9].*" as got))
      .should eq ["Finish Day", "Week 51 plan", "Bridge notes"]
  end

  # Predicted: with and without the same field are two filters, and both
  # hold.
  it "holds a with and a without on one field" do
    titles_got(%(  Notes of [[tutabridge]] with title like "2026-*" and without title "2026-12-20" as got))
      .should eq ["2026-12-21"]
  end

  # Predicted: Tasks of's without status and without project.
  it "leaves out tasks by status and project" do
    titles_got(%(  Tasks of [[Inbox]] without status "done" as got))
      .should eq titles_got(%(  Tasks of [[Inbox]] with status "open" as got))
    titles_got(%(  Tasks of [[Inbox]] without project "home" as got)).should eq ["Read a book +fun"]
  end

  # Predicted: the marks: a filter written twice, a status other than the
  # two words after without, and a regular expression that does not read.
  it "marks a filter twice, a bad status and a bad regular expression" do
    titles_lint(%(Recipe: R\n  Notes of [[tutabridge]] without title like "a*" and without title like "b*" as got))
      .should eq [{2, "title like is written twice; write each filter once."}]
    titles_lint(%(Recipe: R\n  Tasks of [[Inbox]] without status "closed" as got))
      .should eq [{2, %(status is "open" or "done".)}]
    marks = titles_lint(%(Recipe: R\n  Notes of [[tutabridge]] with title matching "[a" as got))
    marks.size.should eq 1
    marks[0][1].should start_with %("[a" is no regular expression: )
  end

  # Predicted: the unknown-filter mark lists Notes of's filters.
  it "lists every filter of Notes of when one is not" do
    titles_lint(%(Recipe: R\n  Notes of [[tutabridge]] with color "red" as got))
      .should eq [{2, "color is no filter of Notes of; its filters are with status, with title, with title like, " \
                      "with title matching, without status, without title, without title like, without title matching."}]
  end
end
