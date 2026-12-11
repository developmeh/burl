require "spec"
require "../src/calc"

describe "Calc.add" do
  it "adds" do
    Calc.add(2, 3).should eq 5
  end
end
