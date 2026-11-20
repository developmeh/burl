require "./spec_helper"
require "../src/burl/recipe"

# Plan 430 backlog, the per-keystroke re-lint: `Recipe.fences` returns at
# once for a body without "```recipe", and that shortcut must never
# change the answer. Held to `.scan_fences`, the full scan, over random
# markdown bodies built from every line the opener rule has to tell
# apart: the recipe opener itself (bare, indented, with trailing space),
# each near miss (a tilde fence, a space before the info string, a longer
# run of backticks, another case, an info string with more after it),
# other fences and their closers, steps and prose.
private FG_LINES = [
  "```recipe", "  ```recipe", "```recipe  ", "\t```recipe",
  "~~~recipe", "``` recipe", "````recipe", "```Recipe", "```RECIPE", "```recipe extra",
  "```", "````", "~~~", "~~~~", "```python",
  "Archive [[X]]", "  Rename [[Y]] to \"Z\"", "Recipe: Tidy", "prose with ``` inside", "",
]

private def fg_shape(docs : Array(Burl::Recipe::Document)) : Array({Int32, Array(String), Burl::Recipe::Mode})
  docs.map { |doc| {doc.first, doc.lines, doc.mode} }
end

describe "Plan 430 backlog: Recipe.fences' shortcut for a body with no recipe opener" do
  # Predicted: the same fences as the full scan, for every body. The
  # counts say the fixture fired: some bodies held a recipe fence, and
  # some held only near misses, which is where a guard on a wrong or
  # shorter substring would part from the scan.
  it "finds the fences the full scan finds, over random bodies" do
    rng = Random.new(430)
    with_fence = 0
    near_miss_only = 0
    2000.times do
      body = Array.new(rng.rand(1..14)) { FG_LINES.sample(rng) }.join('\n')
      scanned = Burl::Recipe.scan_fences(body)
      fg_shape(Burl::Recipe.fences(body)).should eq(fg_shape(scanned))
      with_fence += 1 unless scanned.empty?
      near_miss_only += 1 if !body.includes?(Burl::Recipe::RECIPE_OPENER) && body.includes?("recipe")
    end
    with_fence.should be > 100
    near_miss_only.should be > 100
  end

  # The near misses named one by one, so a failure says which spelling
  # the rule and the guard disagree on.
  it "opens on ```recipe alone, as the full scan does" do
    {"```recipe" => 1, "  ```recipe" => 1, "~~~recipe" => 0, "``` recipe" => 0,
     "````recipe" => 0, "```Recipe" => 0, "```recipe extra" => 0}.each do |opener, count|
      body = "#{opener}\nArchive [[X]]\n```"
      Burl::Recipe.scan_fences(body).size.should eq(count)
      Burl::Recipe.fences(body).size.should eq(count)
    end
  end
end
