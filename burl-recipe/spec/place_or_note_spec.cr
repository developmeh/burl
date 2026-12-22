require "./spec_helper"

# Epic RECIPES 2, slice 2: a step that writes into a note takes the whole
# note or a place in it, by two patterns with the same words, `Add text
# {t} to {n: note}` and `Add text {t} to {p: text}`. The value after `to`
# says which: a link and a note path are a note, a type or a query with its
# note is a place, and a name is whichever kind it holds.

private PON_TITLES = {"Plan" => 10_i64, "Inbox" => 11_i64}

private def pon_signature(pattern : String, name : String, result : BurlRecipe::Kind? = nil,
                          shapes = {} of String => BurlRecipe::Shape) : BurlRecipe::Signature
  BurlRecipe::Signature.new(pattern, name, result, BurlRecipe::Origin::BuiltIn, shapes: shapes)
end

private def pon_vocabulary : BurlRecipe::Vocabulary
  place = {"p" => BurlRecipe::Shape::Place}
  under = {"t" => BurlRecipe::Shape::Under}
  built_ins = [
    pon_signature("Archive {id: note}", "note.archive", BurlRecipe::Kind::Note),
    pon_signature("Pick {id: note}", "spec.pick", BurlRecipe::Kind::Line),
    pon_signature("Add text {t: text} to {n: note}", "text.add_note"),
    pon_signature("Add text {t: text} to {p: text}", "text.add_place", shapes: place),
    pon_signature("Add text to {n: note} {t: text}", "text.add_note_below", shapes: under),
    pon_signature("Add text to {p: text} {t: text}", "text.add_place_below", shapes: place.merge(under)),
  ]
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { PON_TITLES[ref.target]? }
  BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, built_ins)
end

# The built-in each step of `body` was read as, by its registry name.
private def pon_reads(body : String) : Array(String)
  BurlRecipe::Calls.step_reads("Recipe: R\n#{body}", pon_vocabulary).map(&.signature.name)
end

private def pon_marks(body : String) : Array({Int32, String})
  vocabulary = pon_vocabulary
  BurlRecipe::Linter.new("Recipe: R\n#{body}", vocabulary, BurlRecipe::Graph.new(vocabulary), 1_i64, title: "R").run
    .reject(&.info).map { |p| {p.line, p.message} }
end

describe "a step that takes a note or a place in one" do
  it "reads a link and a note path as the whole note" do
    pon_reads(%(  Add text "x" to [[Plan]])).should eq ["text.add_note"]
    pon_reads(%(  Add text "x" to "Journal > {today}")).should eq ["text.add_note"]
    pon_marks(%(  Add text "x" to [[Plan]]\n  Add text "x" to "Journal > {today}")).should be_empty
  end

  it "reads a type, or a query, and its note as a place" do
    pon_reads(%(  Add text "x" to heading named "Log" in [[Plan]])).should eq ["text.add_place"]
    pon_reads(%(  Add text "x" to "h2[Log]" in [[Plan]])).should eq ["text.add_place"]
    pon_marks(%(  Add text "x" to heading named "Log" in [[Plan]])).should be_empty
  end

  it "reads a name by the kind it holds" do
    body = %(  Archive [[Inbox]] as page\n  Pick [[Inbox]] as draft\n  Add text "x" to page\n  Add text "x" to draft)
    pon_reads(body).last(2).should eq ["text.add_note", "text.add_place"]
    pon_marks(body).should be_empty
  end

  it "reads the text under the step the same way" do
    block = %(:\n    """\n    x\n    """)
    pon_reads("  Add text to [[Plan]]#{block}").should eq ["text.add_note_below"]
    pon_reads(%(  Add text to heading named "Log" in [[Plan]]#{block})).should eq ["text.add_place_below"]
  end

  # The words with the text last are for the text under the step alone.
  it "reads no quote where the text under the step goes" do
    pon_reads(%(  Add text to [[Plan]] "x")).should be_empty
    pon_marks(%(  Add text to [[Plan]] "x")).should_not be_empty
  end

  # Neither clause fits these two, so the linter has to pick the one to
  # explain rather than say the step reads as both.
  it "marks a name nothing bound as not bound" do
    pon_marks(%(  Add text "x" to nowhere)).should eq [{2, "nowhere is not bound."}]
  end

  it "reads a quote with one title as the note at the top level" do
    pon_reads(%(  Add text "x" to "Journal")).should eq ["text.add_note"]
    pon_marks(%(  Add text "x" to "Journal")).should be_empty
  end
end
