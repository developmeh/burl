require "./spec_helper"
require "../src/burl/line_order"

# `LineOrder.merge` alone, over random notes. `line_order_merge_spec.cr`
# holds what a sync does with it.

# One copy's edit of `base`: some lines deleted, some added in runs, and
# none of base's moved. Added ids start with `side` after a random digit,
# so either side's can sort first.
private def lor_edit(random : Random, base : Array(String), side : String) : {Array(String), Array(Array(String))}
  runs = [] of Array(String)
  out = [] of String
  (0..base.size).each do |i|
    out << base[i - 1] if i > 0 && random.rand(4) > 0
    next unless random.rand(4) == 0
    first = "#{random.rand(10)}#{side}#{i}"
    runs << (1..random.rand(1..3)).map { |k| "#{first}.#{k}" }
    out.concat(runs.last)
  end
  {out, runs}
end

describe Burl::LineOrder do
  it "keeps each side's order and its added runs whole, the same from either side" do
    random = Random.new(2622)
    2000.times do |round|
      base = (0...random.rand(0..8)).map { |i| "base#{i}" }
      mine, my_runs = lor_edit(random, base, "m")
      theirs, their_runs = lor_edit(random, base, "t")
      order = Burl::LineOrder.merge(base, mine, theirs)
      context = "round #{round}: base #{base}, mine #{mine}, theirs #{theirs}, merged #{order}"
      fail "not the same from the other side, #{context}" unless Burl::LineOrder.merge(base, theirs, mine) == order
      fail "lines lost or doubled, #{context}" unless order.sort == (mine | theirs).sort
      fail "mine's order changed, #{context}" unless order.select { |id| mine.includes?(id) } == mine
      fail "theirs' order changed, #{context}" unless order.select { |id| theirs.includes?(id) } == theirs
      (my_runs + their_runs).each do |run|
        at = order.index!(run.first)
        fail "#{run} was split, #{context}" unless order[at, run.size] == run
      end
    end
  end

  it "takes the leading side's order, and the other side's added lines stay under a line that did not move" do
    base = %w[a b c d]
    moved = %w[a c d b]
    Burl::LineOrder.merge(base, %w[a b x y c d], moved, theirs_lead: true).should eq(%w[a x y c d b])
    Burl::LineOrder.merge(base, moved, %w[a b x y c d]).should eq(%w[a x y c d b])
  end

  it "puts lines that stand in for a deleted line under it when the other side kept it" do
    Burl::LineOrder.merge(%w[a b c], %w[a b c], %w[a x y c]).should eq(%w[a b x y c])
    Burl::LineOrder.merge(%w[a b c], %w[a x y c], %w[a b c]).should eq(%w[a b x y c])
  end

  it "reads how deep a line hangs on the one above it" do
    texts = ["| a |", "| 1 |", "text", "- [ ] task", "  - [ ] nested", "", "## Heading", "### Lower", "```", "# in a fence", "  indented", "```", "\ttab"]
    depths = Burl::LineOrder.depths(texts.map_with_index { |text, i| {i.to_s, text} })
    texts.map_with_index { |_, i| depths[i.to_s] }.should eq([0, 1000, 0, 0, 2, -8, -8, -7, 0, 0, 0, 0, 4])
  end

  # What each side added is cut only before a line less deep than all above
  # it, and the answer stays the same from either side.
  it "gives one order from either side with depths too" do
    500.times do |seed|
      random = Random.new(seed)
      base = (1..6).map { |i| "b#{i}" }
      sides = {"m", "t"}.map do |side|
        lines = base.reject { random.rand(5) == 0 }
        random.rand(1..4).times { |i| lines.insert(random.rand(lines.size + 1), "#{side}#{i}") }
        depths = lines.to_h { |id| {id, [0, 0, 2, 1000, -8, -7].sample(random)} }
        {lines, depths}
      end
      mine, my_depths = sides[0]
      theirs, their_depths = sides[1]
      order = Burl::LineOrder.merge(base, mine, theirs, false, my_depths, their_depths)
      order.should eq(Burl::LineOrder.merge(base, theirs, mine, true, their_depths, my_depths))
      order.sort.should eq((mine | theirs).sort)
      order.select { |id| mine.includes?(id) }.should eq(mine)
    end
  end
end
