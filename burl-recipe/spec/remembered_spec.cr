require "./spec_helper"

# Epic RECIPES 2, slice 3 (note 2892): what a quote remembers of the things
# it found, as text alone. Each example says what it predicted.

private T1 = "a" * 32
private T2 = "b" * 32
private H1 = "c" * 32
private H2 = "d" * 32

describe BurlRecipe::Remembered do
  # Predicted: things first, one heading for each name last, so a pin with
  # one id, as `table named` has today, is its heading's.
  it "keeps the ids after the words, the headings' last" do
    quote = BurlRecipe::Remembered.write("h2[Costs] > table", [T1, T2], [H1])
    quote.should eq "h2[Costs] > table::#{T1}::#{T2}::#{H1}"
    BurlRecipe::Remembered.split(quote).should eq({"h2[Costs] > table", [T1, T2, H1]})
    BurlRecipe::Remembered.split("Filed calls::#{H1}").should eq({"Filed calls", [H1]})
    BurlRecipe::Remembered.split("Why:: a name").should eq({"Why:: a name", [] of String})
    BurlRecipe::Remembered.write("Costs", [] of String, [] of String).should eq "Costs"
  end

  # Predicted: a type alone at the end is what is looked for, and any other
  # part has to be named in full.
  it "remembers a query with only exact names, and no other" do
    names = ->(query : String) { BurlRecipe::Remembered.names(query).try(&.map { |part| part.pattern.try(&.text) }) }
    names.call("h2[Costs] > table").should eq ["Costs"]
    names.call("h1[2026] h2[Costs] task").should eq ["2026", "Costs"]
    names.call("h2[Costs]").should eq ["Costs"]
    ["table", "h2", "h2[Hi *]", "h2[Who?] table", "h1 > h2[Costs]", "h2[{title}] table", "h2[Costs] line[Draft: *]", "nothing[a]"]
      .each { |query| names.call(query).should be_nil }
  end

  # Predicted: each name is written where it stood, and the rest as it was.
  it "writes a query again with the names its headings have now" do
    BurlRecipe::Remembered.renamed("h1[2026] h2[Costs] > table", ["2027", "Spend"]).should eq "h1[2027] h2[Spend] > table"
    BurlRecipe::Remembered.renamed("h2[Costs [old]] code[sh]", ["Costs [new]"]).should eq "h2[Costs [new]] code[sh]"
  end

  # Predicted: a name a query cannot hold gives none, so the step is marked.
  it "gives none for a name a query cannot hold" do
    ["All *", "Why?", "a ] b", "[a", "{x}", "say \"hi\"", "[[Plan]]", ""].each do |name|
      BurlRecipe::Remembered.renamed("h2[Costs] table", [name]).should be_nil
      BurlRecipe::Remembered.under("h2[Costs] table", 1, name).should be_nil
    end
    BurlRecipe::Remembered.renamed("h2[Costs] table", [] of String).should be_nil
  end

  it "puts one heading above a query" do
    BurlRecipe::Remembered.under("h2[Costs] > table", 1, "2026").should eq "h1[2026] > h2[Costs] > table"
  end
end
