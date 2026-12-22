require "./spec_helper"

# Epic RECIPES 2, the shared unit: a place in a step ("heading named
# "Log" in [[Plan]]"), a value written several times ("with columns "a"
# and "b"") and `with literal` (SPEC 2, *Places* and *Steps that write*).

private def shaped(pattern : String, shapes : Hash(String, BurlRecipe::Shape)) : BurlRecipe::Signature
  BurlRecipe::Signature.new(pattern, "spec.shaped", nil, BurlRecipe::Origin::BuiltIn, shapes: shapes)
end

private def slots(sig : BurlRecipe::Signature, line : String) : Array({String, String})?
  sig.read(BurlRecipe::Lexer.tokens(line)).try(&.map { |slot, token| {slot.part.try(&.role.to_s) || slot.name, token.text} })
end

private REPLACE = shaped("Replace {p: text} with {t: text}", {"p" => BurlRecipe::Shape::Place})
private TABLE   = shaped("Add table {name: text} to {n: note} with columns {c: text}", {"c" => BurlRecipe::Shape::Each})
private ROWS    = shaped("Rows from {x: tasks} taking {k: text}", {"k" => BurlRecipe::Shape::Taking})

describe BurlRecipe::ShapeRead do
  it "reads a place in words, a type alone, a query and a held name" do
    slots(REPLACE, %(Replace heading named "Log" in [[Plan]] with "x")).should eq [{"Words", "Log"}, {"Source", "[[Plan]]"}, {"t", "x"}]
    slots(REPLACE, %(Replace code in [[Plan]] with "x")).should eq [{"Source", "[[Plan]]"}, {"t", "x"}]
    slots(REPLACE, %(Replace "h2[Costs] table" in [[Plan]] with "x")).should eq [{"Query", "h2[Costs] table"}, {"Source", "[[Plan]]"}, {"t", "x"}]
    slots(REPLACE, %(Replace draft with "x")).should eq [{"Held", "draft"}, {"t", "x"}]
    slots(REPLACE, %(Replace heading with "x")).should eq [{"Held", "heading"}, {"t", "x"}]
    slots(REPLACE, %(Replace heading named "Log" with "x")).should be_nil
  end

  it "says each part's type and how it is told apart" do
    read = REPLACE.read(BurlRecipe::Lexer.tokens(%(Replace line like "Draft: *" in [[Plan]] with "x"))).not_nil!
    ask = BurlRecipe::Places.of(read, "p")
    {ask.type, ask.how, ask.words.try(&.[1].text), ask.source.try(&.[1].text)}.should eq({"line", "like", "Draft: *", "[[Plan]]"})
  end

  # Predicted: the step's own words are its verb's and its place's, so the
  # verb ink draws them and the longest reading wins.
  it "counts a place's words as the step's own" do
    tokens = BurlRecipe::Lexer.tokens(%(Replace heading named "Log" in [[Plan]] with "x"))
    REPLACE.word_indices(tokens).should eq [0, 1, 2, 4, 6]
    REPLACE.matched_literals(tokens).should eq 5
  end

  it "reads a value written several times, joined by and" do
    slots(TABLE, %(Add table "Hits" to [[Plan]] with columns "Note" and "Heading" and "At"))
      .should eq [{"name", "Hits"}, {"n", "[[Plan]]"}, {"c", "Note"}, {"c", "Heading"}, {"c", "At"}]
    slots(TABLE, %(Add table "Hits" to [[Plan]] with columns "Note" and)).should be_nil
  end

  it "reads fields, queries and counts after taking" do
    slots(ROWS, %(Rows from pages taking .link and "h2[Hi *]" and count "h2"))
      .should eq [{"x", "pages"}, {"Field", ".link"}, {"Query", "h2[Hi *]"}, {"Count", "h2"}]
    slots(ROWS, "Rows from pages taking link").should be_nil
  end

  # Predicted: the two words are the step's own, so the verb ink draws them.
  it "reads or blank after what is taken as the step's own words" do
    step = %(Rows from pages taking .link and "h2" or blank and count "h2")
    slots(ROWS, step).should eq [{"x", "pages"}, {"Field", ".link"}, {"Query", "h2"}, {"Count", "h2"}]
    ROWS.word_indices(BurlRecipe::Lexer.tokens(step)).should eq [0, 1, 3, 5, 7, 8, 9, 10]
  end

  it "takes text under the step alone, never a quote" do
    under = shaped("Add text to {n: note} {t: text}", {"t" => BurlRecipe::Shape::Under})
    slots(under, %(Add text to [[Plan]] "x")).should be_nil
    block = BurlRecipe::Token.new(BurlRecipe::TokenKind::Block, "x", 21, 21)
    under.read(BurlRecipe::Lexer.tokens("Add text to [[Plan]]") + [block]).try(&.last[0].literal).should be_false
    exact = shaped("Add text to {n: note} with literal {t: text}", {"t" => BurlRecipe::Shape::UnderLiteral})
    slots(exact, %(Add text to [[Plan]] with literal "x")).should be_nil
    exact.read(BurlRecipe::Lexer.tokens("Add text to [[Plan]] with literal") + [block]).try(&.last[0].literal).should be_true
  end

  it "marks a type told apart in a way it is not" do
    BurlRecipe::Places.problem("heading", "matching").should eq "heading takes named or like, not matching."
    BurlRecipe::Places.problem("line", "named").should eq "line takes like, not named."
    BurlRecipe::Places.problem("task", "matching").should be_nil
  end
end

describe "BurlRecipe::Attach, a code fence" do
  # Predicted: the fence's lines, its indentation taken off, with nothing
  # inside read; it closes as markdown's does.
  it "reads a code fence under a step as text copied exactly" do
    body = "Recipe: R\n  Do it:\n    ````crystal\n    ```\n      a {x}\n    # b\n    ````\n  Then this"
    lines = BurlRecipe::Parser.note(body).blocks[0].lines
    text = lines[0].as(BurlRecipe::Step).attached.as(BurlRecipe::DocString)
    {text.fence, text.format, text.text}.should eq({"````", "crystal", "```\n  a {x}\n# b"})
    text.written.should eq "````crystal\n```\n  a {x}\n# b\n````"
    lines.size.should eq 2
  end

  it "marks a fence the note ends inside" do
    BurlRecipe::Parser.note("Recipe: R\n  Do it:\n    ```\n    a").problems.map(&.message)
      .should eq ["Close this code fence with a line holding only ```"]
  end
end

describe BurlRecipe::Run::Spot do
  it "reaches a verb and comes back as it was" do
    spot = BurlRecipe::Run::Spot.new(3_i64, BurlRecipe::Kind::Heading, "a1", ["a1", "a2", "a3"], ["a2", "a3"])
    BurlRecipe::Run::Spot.from_json_any(spot.to_json_any).should eq spot
    BurlRecipe::Run::Spot.from_json_any(JSON.parse(%({"note": 3}))).should be_nil
  end
end
