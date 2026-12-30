require "./spec_helper"

# Plan 3233, slice 1: a `{review}` on a recipe fence's first line asks for a
# sign-off and leaves the fence a recipe.
describe "a recipe fence with a review mark" do
  it "is still a recipe fence, whatever the mark says" do
    code = "0123456789abcdef0123456789abcdef"
    ["{review}", "{review #{code}}", "{review stale #{code}}",
     "{approved on paul-desktop 2026-12-30 #{code}}"].each do |mark|
      fences = BurlRecipe::Fences.of("```recipe #{mark}\nx\n```\n")
      fences.map(&.lines).should eq [["x"]]
      fences.first.first.should eq 2
    end
  end

  it "is not one for other words after recipe" do
    BurlRecipe::Fences.of("```recipe now\nx\n```\n").should be_empty
    BurlRecipe::Fences.of("```recipe {review} now\nx\n```\n").should be_empty
    BurlRecipe::Fences.of("```recipe{review}\nx\n```\n").should be_empty
  end
end
