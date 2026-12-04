require "./spec_helper"

# Plan 430 RL3b (ADR-0064, ruling 11): what accepting a recipe covers.
# The recipe and its own verbs are what runs, so they are accepted; an
# Example: or Background: block only illustrates, and editing one keeps
# the recipe accepted.

private def accept_vocab(verbs = [] of {Int64, String, String}) : BurlRecipe::Vocabulary
  built_ins = [
    BurlRecipe::Signature.new("Archive {id: note}", "note.archive", BurlRecipe::Kind::Note, BurlRecipe::Origin::BuiltIn),
  ]
  BurlRecipe::Vocabulary.new(verbs, ->(_ref : BurlMd::WikiLinks::Ref) { 5_i64.as(Int64?) }, built_ins)
end

private TIDY = {30_i64, "Tidy", "Verb: Tidy {x: note}\n  Doc: d\n  x: it\n  Archive x"}

describe BurlRecipe::Accept do
  it "covers a note with no example exactly as written, a final newline included" do
    {"Recipe: R\n  Archive [[A]]", "Recipe: R\n  Archive [[A]]\n", "Recipe: R\n  Archive [[A]]\n\nVerb: V {x: note}\n  Doc: d\n  x: it\n  Archive x"}.each do |body|
      BurlRecipe::Accept.text(body).should eq body
    end
  end

  it "leaves out an Example: block, so editing one or adding one changes nothing it covers" do
    plain = "Recipe: R\n  Archive [[A]]"
    BurlRecipe::Accept.text(plain + "\n\nExample: e\n  Run Archive [[A]]").should eq plain
    BurlRecipe::Accept.text(plain + "\n\nExample: other words\n  Run Archive [[B]]\n  Expect nothing").should eq plain
    BurlRecipe::Accept.text(plain + "\n\nBackground: b\n  Sample [[S]]").should eq plain
  end

  it "leaves out a run of examples at the end as one, so adding a second changes nothing" do
    one = "Recipe: R\n  Archive [[A]]\n\nVerb: V {x: note}\n  Doc: d\n  x: it\n  Archive x\n\nExample: e\n  Run V [[A]]"
    BurlRecipe::Accept.text(one + "\n\nExample: f\n  Run V [[B]]").should eq BurlRecipe::Accept.text(one)
  end

  it "keeps a private verb after an example, as it was before the example was added" do
    verb = "\n\nVerb: V {x: note}\n  Doc: d\n  x: it\n  Archive x"
    before = "Recipe: R\n  V [[A]]" + verb
    after = "Recipe: R\n  V [[A]]\n\nExample: e\n  Run V [[A]]" + verb
    BurlRecipe::Accept.text(after).should eq before
  end

  it "lists the verb notes the note's own steps call, never an example's, and not one its own verb shadows" do
    calls = BurlRecipe::Accept.calls("Recipe: R\n  Tidy [[A]]\n\nExample: e\n  Run Tidy [[B]]", accept_vocab([TIDY]))
    calls.map { |c| {c.line, c.callee} }.should eq [{2, 30_i64}]
    shadowed = "Recipe: R\n  Tidy [[A]]\n\nVerb: Tidy {x: note}\n  Doc: mine\n  x: it\n  Archive x"
    BurlRecipe::Accept.calls(shadowed, accept_vocab([TIDY])).should be_empty
  end

  it "lists a verb note a private verb's own steps call" do
    body = "Recipe: R\n  Mine [[A]]\n\nVerb: Mine {x: note}\n  Doc: d\n  x: it\n  Tidy x"
    BurlRecipe::Accept.calls(body, accept_vocab([TIDY])).map { |c| {c.line, c.callee} }.should eq [{7, 30_i64}]
  end
end
