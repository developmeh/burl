require "./spec_helper"

# Epic RECIPES 2 (note 2883), slice 1: a markdown query (SPEC 2, *Finding
# things in a note*), and a value in one, which is only ever text.

private def query_parts(*pieces : {String, Bool}) : Array(BurlRecipe::Query::Part)
  BurlRecipe::Query.read(BurlRecipe::Filled.new(pieces.to_a)).as(Array(BurlRecipe::Query::Part))
end

private def query_problem(*pieces : {String, Bool}) : String
  BurlRecipe::Query.read(BurlRecipe::Filled.new(pieces.to_a)).as(String)
end

describe BurlRecipe::Query do
  it "reads types, their brackets, and what is directly under" do
    parts = query_parts({"h1 h2[Costs] > table", false})
    parts.map { |p| {p.type, p.pattern.try(&.text), p.direct} }
      .should eq [{"h1", nil, false}, {"h2", "Costs", false}, {"table", nil, true}]
    BurlRecipe::Query.kind(parts).should eq BurlRecipe::Kind::Rows
  end

  it "nests brackets" do
    query_parts({"h2[What a run records [ruled]]", false})[0].pattern.try(&.text).should eq "What a run records [ruled]"
  end

  # The five titles a value could break out with (security read of WIRE).
  it "matches a value in brackets as text, whatever it holds" do
    ["a ] b", "a > h1", "*", "a? table", "h1[x]"].each do |title|
      parts = query_parts({"h2[", false}, {title, true}, {"]", false})
      parts.size.should eq 1
      glob = parts[0].pattern.not_nil!.glob
      glob.matches?(title).should be_true
      glob.matches?("anything else").should be_false
    end
  end

  it "says why one does not read" do
    query_problem({"q", true}).should contain "A value cannot stand where a type stands"
    query_problem({"h2[Costs", false}).should eq "Close the [ after h2 with a ]."
    query_problem({"table h2", false}).should eq "Nothing is under a table; only a heading holds other things."
    query_problem({"row", false}).should contain "row is no type of thing in a note"
    query_problem({"h1 >", false}).should contain "stands between two things"
    query_problem({" ", false}).should contain "This query is empty"
  end
end
