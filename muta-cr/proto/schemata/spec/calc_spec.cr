require "spec"
require "../sample/calc_schematized"

# One spec binary, compiled ONCE, run once per mutant via MUTA_ACTIVE.
# Each `it` pins one original site's behaviour:
#   - combine / positive? kills are ASSERTION failures (should ... fails)
#   - nth kill is an EXCEPTION (mutant raises IndexError before any assert)
describe "calc" do
  it "combine adds" do
    combine(3, 4).should eq(7)
  end

  it "positive? is strict about zero" do
    positive?(0).should be_false
  end

  it "nth reads the element in bounds" do
    nth([10, 20, 30], 2).should eq(30)
  end
end
