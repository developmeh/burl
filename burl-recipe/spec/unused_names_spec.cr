require "./spec_helper"

# Plan 430, slice NAMES (Paul, 2026-12-21: "linter should probably point out
# unused bindings and fix to this"; the rules are at the foot of note 2883).
# A name nothing reads gets a gray note, so the recipe still runs, and a
# fix: `_` in place of one of several names, or no `as` at all.

private UNUSED_TITLES = {"Inbox" => 1_i64, "Today" => 2_i64}

private def unused_linter(body : String, fence = false, first = 1) : BurlRecipe::Linter
  built_ins = [
    BurlRecipe::Signature.new("Rename {id: note} to {title: text}", "note.retitle", BurlRecipe::Kind::Note, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Move {t: task} to {n: note}", "tasks.move_one", nil, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Make {title: text} with {rows: rows}", "note.make", nil, BurlRecipe::Origin::BuiltIn),
  ]
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { UNUSED_TITLES[ref.target]? }
  vocabulary = BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, built_ins)
  BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), 9_i64, fence, first)
end

# The gray notes with a fix, which only an unused name has.
private def unused(body : String, fence = false, first = 1) : Array(BurlRecipe::Problem)
  unused_linter(body, fence, first).run.select { |problem| problem.info && problem.fix }
end

private def said(body : String) : Array({Int32, String})
  unused(body).map { |note| {note.line, note.message} }
end

# `body` after a click on the fix of the note at `k`.
private def clicked(body : String, k = 0) : String
  BurlRecipe::Fix.apply(body, [unused(body)[k].fix.not_nil!])
end

private OPEN = "Recipe: R\n  Tasks of [[Inbox]] with status \"open\" as late\n"

describe "a name nothing uses" do
  it "gets a gray note on the name, which is no problem" do
    body = OPEN + "  Decompose late as next and rest\n  Move next to [[Today]]"
    note = unused(body).first
    {note.line, note.message, note.info}.should eq({3, "rest is never used", true})
    body.split('\n')[2][note.start...note.stop].should eq "rest"
    unused_linter(body).run.reject(&.info).should be_empty
  end

  it "becomes _ when it is one of several names" do
    body = OPEN + "  Decompose late as next and rest\n  Move next to [[Today]]"
    clicked(body).should eq OPEN + "  Decompose late as next and _\n  Move next to [[Today]]"
  end

  it "is taken out with its as when it is the only name" do
    said(OPEN.rstrip).should eq [{2, "late is never used"}]
    clicked(OPEN.rstrip).should eq "Recipe: R\n  Tasks of [[Inbox]] with status \"open\""
  end

  # `as _ and _` says nothing, as `as _` does.
  it "is taken out with its as when no name of the step is used" do
    body = OPEN + "  Decompose late as next and rest"
    said(body).should eq [{3, "next is never used"}, {3, "rest is never used"}]
    clicked(body).should eq OPEN + "  Decompose late"
    clicked(body, 1).should eq OPEN + "  Decompose late"
  end

  # A task's parts go by name and not by place, so `_` has no use there.
  it "is left out of a task's parts" do
    body = OPEN + "  Decompose late as next and rest\n  Destructure next as words and due\n" \
                  "  Rename [[Today]] to \"{words} {rest}\""
    said(body).should eq [{4, "due is never used"}]
    clicked(body).lines[3].should eq "  Destructure next as words"
  end

  # Each is a use on its own: the control is the first example, where
  # nothing reads `late`.
  {
    "a slot"                   => "  Decompose late as next and rest\n  Move next to [[Today]]\n  Rename [[Inbox]] to \"{rest}\"",
    "braces in a quote"        => "  Rename [[Inbox]] to \"{late}\"",
    "the clause not in"        => "  Tasks of [[Today]] not in late as new\n  Rename [[Inbox]] to \"{new}\"",
    "a table under a step"     => "  Make \"x\" with:\n    | name |\n    | {late} |",
    "a line not read yet"      => "  Shove late",
    "an example that reads it" => "\nExample: one\n  Move late to [[Today]]",
  }.each do |what, rest|
    it "counts #{what} as a use" do
      said(OPEN + rest).select(&.[1].starts_with?("late")).should be_empty
    end
  end

  it "counts a field as a use of the name before its dot" do
    body = OPEN + "  Decompose late as next and rest\n  Rename [[Inbox]] to \"{next.due} {rest}\""
    said(body).should be_empty
  end

  # A verb does not see its caller's names, and its slots are not set by a
  # step, so an unused slot is not this note's to say.
  it "reads each block on its own, and says nothing of a verb's slots" do
    body = OPEN + "\nVerb: Tidy {late: tasks} into {to: note}\n  Doc: D\n  late: L\n  to: T\n  Rename to to \"{late}\"\n"
    said(body).should eq [{2, "late is never used"}]
    said("Verb: Tidy {late: tasks}\n  Doc: D\n  late: L\n  Rename [[Inbox]] to \"x\"").should be_empty
  end

  # A line is fixed or explained by its own mark first.
  it "says nothing on a line that has a problem" do
    said("Recipe: R\n  Tasks of [[Nowhere]] with status \"open\" as late").should be_empty
  end

  it "names the note's own line for a fence" do
    note = unused("Tasks of [[Inbox]] with status \"open\" as late", fence: true, first: 7).first
    {note.line, note.fix.not_nil!.line}.should eq({7, 7})
  end
end

describe "BurlRecipe::Unused.waiting" do
  # Predicted: while the caret is below the last step, or on a new last
  # line half typed, the step above it may still get its use.
  it "holds the note on the last step while the next one is written" do
    body = OPEN + "  Decompose late as next and rest\n"
    BurlRecipe::Unused.waiting(BurlRecipe::Parser.note(body), 4).should eq 3
    BurlRecipe::Unused.waiting(BurlRecipe::Parser.note(body + "  Mo"), 4).should eq 3
  end

  it "holds nothing when a step stands below the caret, or in another block" do
    body = OPEN + "\n  Decompose late as next and rest\n\nVerb: V\n  Doc: D\n"
    parsed = BurlRecipe::Parser.note(body)
    BurlRecipe::Unused.waiting(parsed, 3).should be_nil
    BurlRecipe::Unused.waiting(parsed, 7).should be_nil
    BurlRecipe::Unused.waiting(parsed, 1).should be_nil
  end
end
