require "./spec_helper"

# Plan 430 RL3c1: what a verb does, now the library's, so a run in the
# library can keep it.
describe BurlRecipe::Done do
  it "reads each note a run wrote, with its hash right after" do
    done = BurlRecipe::Done.new(7_i64, JSON.parse(%({"wrote": {"7": "aa", "12": "bb"}, "data": {}})))
    done.wrote.should eq({7_i64 => "aa", 12_i64 => "bb"})
  end
end

describe BurlRecipe::Refused do
  it "is an exception whose message a caller shows" do
    expect_raises(BurlRecipe::Refused, "No note with id 3") { raise BurlRecipe::Refused.new("No note with id 3") }
  end
end
