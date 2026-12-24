require "./spec_helper"

# The recipes guide says the floor and the ceiling a triggered recipe is
# built with. The defaults are read from the file that sets them.

private def guide_limit(name : String) : String
  source = File.read(File.join(__DIR__, "..", "..", "backend", "src", "burl", "recipe", "trigger_limits.cr"))
  source.match!(/limit #{name}, "\w+", (\d+)/)[1]
end

describe "the guide on a recipe that runs when notes change" do
  it "says the floor and the ceiling burl is built with" do
    guide = File.read(File.join(__DIR__, "..", "..", "docs", "guide", "recipes.md"))
    guide.should contain "no more than once in #{guide_limit("FLOOR_SECONDS")} seconds"
    guide.should contain "#{guide_limit("DAY_CEILING")} times in one day"
  end
end
