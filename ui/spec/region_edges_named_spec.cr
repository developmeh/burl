require "./spec_helper"
require "../src/burl_ui/regions"

# Every promised edge is asserted by at least one render scenario
# (plan 1857, the ten borders; #250's AC 8, "ALL of its rectangles").
#
# `region-drawn-check` guarantees that some golden *draws* each promised
# name. It does not guarantee that anything *asserts* the rectangle, and
# an edge a golden draws but no `.rules` names can move or vanish with
# every rule still green. This spec closes that for edges: it reads the
# `region <name> ...` lines of every `.rules` file under `render/expect`
# and fails on a promised edge that none of them names.
#
# An edge here is a promised name that ends in `.border`, ends in
# `.rule` or `_rule`, or is the `divider`. `region_count` alone does not
# count as naming one: it says how many rectangles were drawn, not where.
#
# A border is set-valued (four rectangles), so the harness's own
# `region_counts` check is what makes one `region` line per rectangle
# mandatory once a file names it; this spec only needs the name to appear.
describe "Regions::PROMISED edges" do
  expect_dir = File.join(__DIR__, "render", "expect")

  asserted = Set(String).new
  Dir.glob(File.join(expect_dir, "*.rules")).each do |path|
    File.each_line(path) do |line|
      parts = line.split(' ')
      asserted << parts[1] if parts.size >= 2 && parts[0] == "region"
    end
  end

  edges = Burl::UI::Regions::PROMISED.select do |name|
    name == "divider" || name.ends_with?(".border") ||
      name.ends_with?(".rule") || name.ends_with?("_rule")
  end

  it "finds the edges and the rules files it is meant to read" do
    # The absence control: an empty list would pass the example below
    # for the wrong reason, so both inputs are required to be non-empty.
    edges.should_not be_empty
    asserted.should contain("panel.settings.border")
  end

  it "has a `region` line in some .rules file for every promised edge" do
    missing = edges.reject { |name| asserted.includes?(name) }
    missing.should eq([] of String)
  end
end
