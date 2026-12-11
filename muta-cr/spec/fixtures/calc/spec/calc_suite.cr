require "spec"
require "../src/calc"

# Pins four sites; `scale` is deliberately unasserted so its mutant
# survives. The spec binary is compiled ONCE against the schematized
# source and re-run per mutant via the switch env var.
describe "Calc" do
  it "combine adds" do
    Calc.combine(3, 4).should eq(7)
  end

  it "positive? is strict about zero" do
    Calc.positive?(0).should be_false
  end

  it "nth reads the element in bounds" do
    Calc.nth([10, 20, 30], 2).should eq(30)
  end

  it "inc adds one" do
    Calc.inc(5).should eq(6)
  end
end
