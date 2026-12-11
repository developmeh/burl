require "spec"
require "../src/macro_sample"

it "exercises the GENERATED add only" do
  M.add(2, 3).should eq(5)
end
