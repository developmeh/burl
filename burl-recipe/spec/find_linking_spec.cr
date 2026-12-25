require "./spec_helper"

# Note 3044, slice 1: the notes that link to a note, as a recipe writes it
# (Paul, note 3043: no words after it, and `in` narrows it).

private TITLES = {"Roadmap" => 1_i64, "Projects" => 2_i64}

private def linking_vocabulary : BurlRecipe::Vocabulary
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { TITLES[ref.target]? }
  BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, [] of BurlRecipe::Signature,
    formats: {1_i64 => "markdown", 2_i64 => "markdown"})
end

private def linking_marks(steps : String) : Array(String)
  vocabulary = linking_vocabulary
  BurlRecipe::Linter.new("Recipe: R\n#{steps}", vocabulary, BurlRecipe::Graph.new(vocabulary), 8_i64, title: "R").run
    .reject(&.info).map(&.message)
end

private def linking_kinds(steps : String) : Array(BurlRecipe::Kind?)
  BurlRecipe::Calls.step_reads("Recipe: R\n#{steps}", linking_vocabulary).map(&.signature.result)
end

describe "Find note linking to" do
  it "reads with no `in`, and with one note or a list after `in`" do
    {
      "  Find note linking to [[Roadmap]] as pages",
      "  Find note linking to [[Roadmap]] in [[Projects]] as pages",
      "  Notes of [[Projects]] as kids\n  Find note linking to [[Roadmap]] in kids as pages",
    }.each do |steps|
      linking_marks(steps).should be_empty
      linking_kinds(steps).last.should eq BurlRecipe::Kind::Notes
    end
  end

  it "is a list of notes for the step after it" do
    linking_marks("  Find note linking to [[Roadmap]] as pages\n  First of pages as one\n  Rows from one taking .link as found")
      .should be_empty
  end

  it "needs a note after `linking to`, and one this notebook has" do
    linking_marks("  Find note linking to as pages").should_not be_empty
    linking_marks("  Find note linking to [[Nowhere]] as pages").should_not be_empty
  end

  # The control: nothing else loses its `in`.
  it "leaves every other Find needing its `in`" do
    ["  Find note as pages", "  Find note like \"2026*\" as pages", "  Find heading named \"Log\" as h",
     "  Find line linking to [[Roadmap]] as l"].each do |steps|
      linking_marks(steps).should_not be_empty
    end
  end
end
