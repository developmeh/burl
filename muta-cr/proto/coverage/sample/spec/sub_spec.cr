require "spec"
require "../src/calc"

describe "Calc.sub" do
  it "subtracts" do
    Calc.sub(5, 3).should eq 2
  end
end
