require "./spec_helper"
require "../src/raylib-widgets/three_way_merge"

alias Span = RaylibWidgets::ThreeWayMerge::Span

describe RaylibWidgets::ThreeWayMerge do
  describe ".row_runs" do
    it "gap-fills a single-line text with no spans as one :unchanged run" do
      runs = RaylibWidgets::ThreeWayMerge.row_runs("hello world", [] of Span)
      runs.size.should eq(1)
      runs[0].should eq([{0, 11, :unchanged}])
    end

    it "classifies a changed span in the middle of one line" do
      # "hello WORLD" -- "WORLD" (offsets 6..11) is :changed.
      runs = RaylibWidgets::ThreeWayMerge.row_runs("hello world", [Span.new(6, 11, :changed)])
      runs.size.should eq(1)
      runs[0].should eq([
        {0, 6, :unchanged},
        {6, 11, :changed},
      ])
    end

    it "classifies a conflict span distinctly from a changed span" do
      # base "a b c", mine "a X c" -- a hunk replacing "b" (offset 2..3)
      # with "X", marked :conflict rather than :changed the way an
      # Overlap's span would be in the Resolution pane.
      runs = RaylibWidgets::ThreeWayMerge.row_runs("a X c", [Span.new(2, 3, :conflict)])
      runs[0].should eq([
        {0, 2, :unchanged},
        {2, 3, :conflict},
        {3, 5, :unchanged},
      ])
    end

    it "splits spans across multiple lines by whole-text offset, counting the newline" do
      text = "line one\nline two\nline three"
      #        0........8 9.........18 19..........29
      # "two" starts at offset 14 (9 + "line ".size).
      runs = RaylibWidgets::ThreeWayMerge.row_runs(text, [Span.new(14, 17, :changed)])
      runs.size.should eq(3)
      runs[0].should eq([{0, 8, :unchanged}])
      # "two" runs to the exact end of its line (offset 17 == line_end),
      # so there is no trailing :unchanged sliver to gap-fill.
      runs[1].should eq([
        {0, 5, :unchanged},
        {5, 8, :changed},
      ])
      runs[2].should eq([{0, 10, :unchanged}])
    end

    it "handles a span exactly covering one whole line among several" do
      text = "a\nb\nc"
      # "b" is offset 2..3.
      runs = RaylibWidgets::ThreeWayMerge.row_runs(text, [Span.new(2, 3, :changed)])
      runs[0].should eq([{0, 1, :unchanged}])
      runs[1].should eq([{0, 1, :changed}])
      runs[2].should eq([{0, 1, :unchanged}])
    end

    it "handles an empty text" do
      runs = RaylibWidgets::ThreeWayMerge.row_runs("", [] of Span)
      runs.size.should eq(1)
      runs[0].should eq([] of {Int32, Int32, Symbol})
    end
  end

  describe "construction" do
    it "seeds three text editors with the given text and read-only-by-convention Mine/Theirs" do
      m = RaylibWidgets::ThreeWayMerge.new(
        "mine text", "theirs text", "resolution text",
        [] of Span, [] of Span, [] of Span)
      m.mine.text.should eq("mine text")
      m.theirs.text.should eq("theirs text")
      m.resolution.text.should eq("resolution text")
    end

    it "exposes each pane's row runs, computed from the spans given at construction" do
      m = RaylibWidgets::ThreeWayMerge.new(
        "mine X", "theirs Y", "resolved Z",
        [Span.new(5, 6, :changed)], [Span.new(7, 8, :changed)], [Span.new(9, 10, :conflict)])
      m.mine_row_runs[0].should eq([{0, 5, :unchanged}, {5, 6, :changed}])
      m.theirs_row_runs[0].should eq([{0, 7, :unchanged}, {7, 8, :changed}])
      m.resolution_row_runs[0].should eq([{0, 9, :unchanged}, {9, 10, :conflict}])
    end

    it "seeds the two splitters at even thirds of the given total width" do
      m = RaylibWidgets::ThreeWayMerge.new("a", "b", "c", [] of Span, [] of Span, [] of Span,
        total_width: 300, min_pane: 40)
      m.left_splitter.position.should eq(100)
      m.right_splitter.position.should eq(200)
    end
  end

  describe "#pane_widths" do
    it "splits evenly at the default splitter positions" do
      m = RaylibWidgets::ThreeWayMerge.new("a", "b", "c", [] of Span, [] of Span, [] of Span,
        total_width: 300, min_pane: 40)
      left, mid, right = m.pane_widths(300, divider_width: 0)
      left.should eq(100)
      mid.should eq(100)
      right.should eq(100)
      (left + mid + right).should eq(300)
    end

    it "reflects a dragged left splitter" do
      m = RaylibWidgets::ThreeWayMerge.new("a", "b", "c", [] of Span, [] of Span, [] of Span,
        total_width: 300, min_pane: 40)
      # A press has to land near the divider's *current* position to
      # grab it (`Splitter#near?`) -- exactly `splitter_spec.cr`'s own
      # two-step drag: grab, then move while still held.
      m.left_splitter.update(102, true, true)
      m.left_splitter.update(150, false, true)
      m.left_splitter.update(150, false, false)
      left, mid, right = m.pane_widths(300, divider_width: 0)
      left.should eq(150)
      (left + mid + right).should eq(300)
    end

    it "never lets a pane go narrower than min_pane, even with the dividers dragged past each other" do
      m = RaylibWidgets::ThreeWayMerge.new("a", "b", "c", [] of Span, [] of Span, [] of Span,
        total_width: 300, min_pane: 40)
      # Force both splitters to the same spot (as if a drag momentarily
      # crossed them, or a resize left both stale).
      m.left_splitter.update(102, true, true)
      m.left_splitter.update(250, false, true)
      m.left_splitter.update(250, false, false)
      m.right_splitter.update(202, true, true)
      m.right_splitter.update(250, false, true)
      m.right_splitter.update(250, false, false)
      left, mid, right = m.pane_widths(300, divider_width: 0)
      left.should be >= 40
      mid.should be >= 0
      right.should be >= 0
      (left + mid + right).should eq(300)
    end

    it "accounts for the two dividers' own width" do
      m = RaylibWidgets::ThreeWayMerge.new("a", "b", "c", [] of Span, [] of Span, [] of Span,
        total_width: 300, min_pane: 40)
      left, mid, right = m.pane_widths(300, divider_width: 6)
      (left + mid + right).should eq(300 - 12)
    end
  end

  describe "#update_scroll! and child_offset_px" do
    it "wires scroll offset into a negative pixel child_offset" do
      m = RaylibWidgets::ThreeWayMerge.new("a", "b", "c", [] of Span, [] of Span, [] of Span)
      m.update_scroll!(mine_lines: 50, theirs_lines: 10, resolution_lines: 10,
        mine_visible: 10, theirs_visible: 10, resolution_visible: 10)
      m.mine_scroll.scroll(5)
      m.mine_child_offset_px(18).should eq(-90)
      # Theirs never scrolled -- offset stays 0, so its own pixel offset
      # is 0 independently of Mine's, the "not synchronised" guarantee.
      m.theirs_child_offset_px(18).should eq(0)
    end

    it "clamps content shorter than the viewport to offset 0" do
      m = RaylibWidgets::ThreeWayMerge.new("a", "b", "c", [] of Span, [] of Span, [] of Span)
      m.update_scroll!(mine_lines: 3, theirs_lines: 3, resolution_lines: 3,
        mine_visible: 10, theirs_visible: 10, resolution_visible: 10)
      m.mine_scroll.scroll(50)
      m.mine_child_offset_px(18).should eq(0)
    end
  end
end
