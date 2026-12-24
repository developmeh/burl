require "./spec_helper"

# Note 2943: `or skip` at the end of a step is read off the line, so the
# step's words read as they do without it.

private def step(line : String) : BurlRecipe::Step
  BurlRecipe::Parser.fence([line], 1).blocks.first.lines.first.as(BurlRecipe::Step)
end

private def words(step : BurlRecipe::Step) : Array(String)
  step.tokens.map(&.text)
end

describe "or skip" do
  it "comes off the end of a step" do
    read = step(%(Delete heading named "Status" in [[Plan]] or skip))
    words(read).should eq ["Delete", "heading", "named", "Status", "in", "[[Plan]]"]
    read.skip.should_not be_nil
  end

  it "comes before the colon of a step that takes text" do
    read = step(%(Add text to [[Plan]] or skip:))
    words(read).should eq ["Add", "text", "to", "[[Plan]]"]
    read.skip.should_not be_nil
  end

  it "is only the two words together at the end" do
    step(%(Rows from pages taking "h2" or blank)).skip.should be_nil
    step(%(Add text "or skip" to [[Plan]])).skip.should be_nil
    step("or skip").skip.should be_nil
  end
end
