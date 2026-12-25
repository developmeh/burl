require "spec"
require "../src/burl-recipe"

# Note 3044: `Limit: 500 found notes`, in any recipe, triggered or not.

private def found_note(*lines : String) : BurlRecipe::NoteModule
  BurlRecipe::Parser.note((["Recipe: r"] + lines.to_a).join('\n'))
end

describe "the Limit: line for found notes" do
  it "is read with no Trigger: line" do
    BurlRecipe::Trigger.found_of(found_note("  Limit: 500 found notes")).should eq(500)
    BurlRecipe::Trigger.found_of(found_note("  Limit: 1 found note")).should eq(1)
    BurlRecipe::Trigger.found_of(found_note("  Archive [[Inbox]]")).should be_nil
    BurlRecipe::Trigger.limit_of("500 found notes").should eq(BurlRecipe::Trigger::Found.new(500))
    BurlRecipe::Trigger.limit_of("0 found notes").should be_nil
    BurlRecipe::Trigger.limit_of("500 found").should be_nil
  end
end
