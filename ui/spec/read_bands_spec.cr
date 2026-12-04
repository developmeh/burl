require "./spec_helper"
require "../src/burl_ui/*"

# Plan 285, BUG READSEL: `App.read_bands` draws every range's bands for the
# rows in view in one pass. It replaced one whole-note walk per range
# (`#read_selection_rows` before the fix), and the bands must not move.
#
# An app with no window measures every glyph as 0 wide, so the app cannot
# show a band here. These examples feed made-up stops and chips straight to
# `App.read_bands` and compare it with that old walk, copied below as it
# stood on master 115a30151, then cut to the same rows.

private alias Stop = Burl::UI::App::ReadStop
private alias Chip = Burl::UI::App::ReadChip

# The old walk for one range: `#read_selection_rows`, with
# `#read_selection_chip_rects`'s test against each chip's interval and
# `#with_selected_chips`'s merge.
private def old_rows(stops : Array(Array(Stop)), chips : Array(Chip), from : Int32,
                     to : Int32) : Array({Int32, Int32, Int32})
  rects = [] of {Int32, Int32, Int32}
  return rects if to <= from
  stops.each_with_index do |row_stops, row|
    inside = row_stops.select { |s| s.w > 0 && s.offset >= from && s.offset < to }
    next if inside.empty?
    left = inside.min_of(&.x)
    right = inside.max_of { |s| s.x + s.w }
    rects << {row, left, right - left}
  end
  chip_rects = chips.select { |c| from < c.hi && to > c.lo }.map { |c| {c.row, c.x, c.w} }
  return rects if chip_rects.empty?
  spans = {} of Int32 => {Int32, Int32}
  (rects + chip_rects).each do |(row, x, w)|
    left, right = spans[row]? || {x, x + w}
    spans[row] = {Math.min(left, x), Math.max(right, x + w)}
  end
  rows = spans.keys
  rows.sort!
  rows.map { |row| {row, spans[row][0], spans[row][1] - spans[row][0]} }
end

# What the old draw put on screen for `ranges` on `rows`: each range in
# turn, its bands in row order, the ones off screen skipped.
private def old_bands(stops, chips, ranges : Array({Int32, Int32}), rows : Range(Int32, Int32)) : Array({Int32, Int32, Int32, Int32})
  out = [] of {Int32, Int32, Int32, Int32}
  ranges.each_with_index do |(from, to), i|
    old_rows(stops, chips, from, to).each do |(row, x, w)|
      out << {i, row, x, w} if rows.includes?(row)
    end
  end
  out
end

private def new_bands(stops, chips, ranges, rows) : Array({Int32, Int32, Int32, Int32})
  Burl::UI::App.read_bands(stops, chips, ranges, rows).map { |b| {b.index, b.row, b.x, b.w} }
end

# A laid-out note: rows of stops left to right, offsets mostly rising with
# the odd one out of order (a pinned table cell), some zero-width run ends,
# some empty rows, and chips with intervals from their neighbours or not.
private def random_note(rng : Random) : {Array(Array(Stop)), Array(Chip)}
  offset = 0
  stops = (0...rng.rand(1..40)).map do |row|
    x = rng.rand(0..20)
    (0...rng.rand(0..9)).map do
      w = rng.rand(4) == 0 ? 0 : rng.rand(1..12)
      offset += rng.rand(0..3)
      at = rng.rand(10) == 0 ? rng.rand(0..offset + 5) : offset
      stop = Stop.new(row, x, w, at)
      x += w + rng.rand(0..2)
      stop
    end
  end
  chips = (0...rng.rand(0..4)).map do
    lo = rng.rand(0..offset + 2)
    Chip.new(rng.rand(0...stops.size), rng.rand(0..200), rng.rand(1..40), lo, lo + rng.rand(0..6))
  end
  {stops, chips}
end

private def random_ranges(rng : Random, top : Int32) : Array({Int32, Int32})
  (0...rng.rand(0..12)).map do
    from = rng.rand(-2..top + 2)
    {from, from + rng.rand(-2..15)}
  end
end

describe "App.read_bands (BUG READSEL)" do
  it "draws what one walk per range drew, on 2,000 made-up notes" do
    rng = Random.new(2136)
    2000.times do |n|
      stops, chips = random_note(rng)
      top = stops.flatten.max_of?(&.offset) || 0
      ranges = random_ranges(rng, top)
      first = rng.rand(0..stops.size)
      rows = first...(first + rng.rand(0..stops.size + 3))
      got = new_bands(stops, chips, ranges, rows)
      want = old_bands(stops, chips, ranges, rows)
      fail "note #{n}: #{ranges} on #{rows}\n  got  #{got}\n  want #{want}" unless got == want
    end
  end

  it "draws every row when asked for every row" do
    rng = Random.new(285)
    200.times do
      stops, chips = random_note(rng)
      top = stops.flatten.max_of?(&.offset) || 0
      ranges = random_ranges(rng, top)
      new_bands(stops, chips, ranges, 0...stops.size).should eq old_bands(stops, chips, ranges, 0...stops.size)
    end
  end

  it "is not trivially empty" do
    stops = [[Stop.new(0, 0, 5, 0), Stop.new(0, 5, 5, 1), Stop.new(0, 10, 0, 2)],
             [Stop.new(1, 0, 5, 2), Stop.new(1, 5, 5, 3)]]
    chips = [Chip.new(1, 20, 30, 3, 9)]
    new_bands(stops, chips, [{1, 3}, {3, 4}], 0...2).should eq [{0, 0, 5, 5}, {0, 1, 0, 5}, {1, 1, 5, 45}]
  end
end
