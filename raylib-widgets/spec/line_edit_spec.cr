require "./spec_helper"
require "../src/raylib-widgets/line_edit"

# The whole point of this class living in a raylib-free shard: the
# editing model burl's three hand-built fields share is checkable here,
# with no GPU and no display, where the risk actually is -- every bug
# this class can have is an off-by-one in an index.
describe RaylibWidgets::LineEdit do
  describe "the caret" do
    it "starts at the end of whatever it was given" do
      f = RaylibWidgets::LineEdit.new("hello")
      f.caret.should eq 5
      f.selecting?.should be_false
    end

    it "moves one character at a time and stops at both ends" do
      f = RaylibWidgets::LineEdit.new("abc")
      f.move_left
      f.caret.should eq 2
      3.times { f.move_left }
      f.caret.should eq 0
      5.times { f.move_right }
      f.caret.should eq 3
    end

    it "goes home and end" do
      f = RaylibWidgets::LineEdit.new("abc")
      f.move_home
      f.caret.should eq 0
      f.move_end
      f.caret.should eq 3
    end

    it "hands over the prefix a caller measures the caret by" do
      f = RaylibWidgets::LineEdit.new("hello")
      f.move_home
      2.times { f.move_right }
      f.before_caret.should eq "he"
      f.prefix(4).should eq "hell"
      # Out of range rather than raising: a caller drawing a selection
      # band asks for both ends without checking either.
      f.prefix(99).should eq "hello"
      f.prefix(-1).should eq ""
    end
  end

  describe "editing at the caret" do
    it "inserts in the middle" do
      f = RaylibWidgets::LineEdit.new("ac")
      f.move_left
      f.insert_char('b').should be_true
      f.text.should eq "abc"
      f.caret.should eq 2
    end

    it "backspaces the character before the caret, not the last one" do
      f = RaylibWidgets::LineEdit.new("abcd")
      f.move_left
      f.move_left
      f.delete_backward.should be_true
      f.text.should eq "acd"
      f.caret.should eq 1
    end

    it "deletes forward at the caret" do
      f = RaylibWidgets::LineEdit.new("abcd")
      f.move_home
      f.delete_forward.should be_true
      f.text.should eq "bcd"
      f.caret.should eq 0
    end

    it "answers false rather than changing anything at the ends" do
      f = RaylibWidgets::LineEdit.new("ab")
      f.move_home
      f.delete_backward.should be_false
      f.move_end
      f.delete_forward.should be_false
      f.text.should eq "ab"
    end

    # The ticket's own worked example: twenty characters, a typo in the
    # third, and the fix is two keystrokes rather than seventeen.
    it "fixes a typo in the third character without touching the rest" do
      f = RaylibWidgets::LineEdit.new("thq quick brown fox!")
      f.move_home
      3.times { f.move_right }
      f.delete_backward
      f.insert_char('e')
      f.text.should eq "the quick brown fox!"
    end
  end

  describe "the selection" do
    it "is nothing at all until a move extends it" do
      f = RaylibWidgets::LineEdit.new("abc")
      f.selecting?.should be_false
      f.selection_range.should be_nil
      f.selected_text.should eq ""
      f.move_left(extending: true)
      f.selecting?.should be_true
      f.selection_range.should eq({2, 3})
      f.selected_text.should eq "c"
    end

    it "normalises the range whichever way it was swept" do
      f = RaylibWidgets::LineEdit.new("abcde")
      f.move_home
      3.times { f.move_right(extending: true) }
      f.selection_range.should eq({0, 3})
      f.selected_text.should eq "abc"
    end

    it "collapses to the near end on a plain arrow, keeping the text" do
      f = RaylibWidgets::LineEdit.new("title")
      f.select_all
      f.move_left
      f.caret.should eq 0
      f.selecting?.should be_false
      f.text.should eq "title"

      f.select_all
      f.move_right
      f.caret.should eq 5
      f.text.should eq "title"
    end

    it "is replaced by the next character typed" do
      f = RaylibWidgets::LineEdit.new("New note")
      f.select_all
      f.insert_char('x')
      f.text.should eq "x"
      f.selecting?.should be_false
    end

    it "is deleted by Backspace and by Delete alike" do
      f = RaylibWidgets::LineEdit.new("abcdef")
      f.move_home
      3.times { f.move_right(extending: true) }
      f.delete_backward.should be_true
      f.text.should eq "def"

      g = RaylibWidgets::LineEdit.new("abcdef")
      g.move_home
      3.times { g.move_right(extending: true) }
      g.delete_forward.should be_true
      g.text.should eq "def"
      g.caret.should eq 0
    end

    it "reports covering the whole field, and does not on an empty one" do
      f = RaylibWidgets::LineEdit.new("abc")
      f.all_selected?.should be_false
      f.select_all
      f.all_selected?.should be_true
      f.deselect
      f.all_selected?.should be_false

      RaylibWidgets::LineEdit.new("").tap do |e|
        e.select_all
        e.all_selected?.should be_false
      end
    end

    it "arrives selected when a caller asks for it" do
      f = RaylibWidgets::LineEdit.new
      f.set("Meeting notes", select_all: true)
      f.all_selected?.should be_true
      f.insert_char('M')
      f.text.should eq "M"
    end
  end

  describe "max_chars" do
    it "refuses the character that would overflow" do
      f = RaylibWidgets::LineEdit.new("abc", max_chars: 3)
      f.insert_char('d').should be_false
      f.text.should eq "abc"
    end

    it "truncates a paste rather than dropping it" do
      f = RaylibWidgets::LineEdit.new("ab", max_chars: 4)
      f.insert("cdef").should be_true
      f.text.should eq "abcd"
    end

    it "measures the room after the selection is gone, not before" do
      # A full field, entirely selected, replaced by one character: the
      # order this is done in is the difference between working and
      # being refused for being one over.
      f = RaylibWidgets::LineEdit.new("abcd", max_chars: 4)
      f.select_all
      f.insert_char('z').should be_true
      f.text.should eq "z"
    end

    it "caps whatever it is handed up front" do
      f = RaylibWidgets::LineEdit.new("abcdef", max_chars: 3)
      f.text.should eq "abc"
      f.caret.should eq 3
    end
  end

  describe "one line, always" do
    it "keeps the first line of a multi-line insert" do
      f = RaylibWidgets::LineEdit.new
      f.insert("first\nsecond")
      f.text.should eq "first"
    end

    it "normalises CRLF before deciding where the first line ends" do
      f = RaylibWidgets::LineEdit.new
      f.insert("first\r\nsecond")
      f.text.should eq "first"
    end

    it "drops control characters that are not line breaks" do
      f = RaylibWidgets::LineEdit.new
      f.insert("a\tb")
      f.text.should eq "ab"
    end
  end

  describe "the clipboard" do
    it "copies the selection and nothing when there is none" do
      RaylibWidgets::Clipboard.reset!
      f = RaylibWidgets::LineEdit.new("hello")
      f.copy.should be_false
      RaylibWidgets::Clipboard.read.should eq ""

      f.move_home
      3.times { f.move_right(extending: true) }
      f.copy.should be_true
      RaylibWidgets::Clipboard.read.should eq "hel"
      f.text.should eq "hello"
    end

    it "cuts the selection out" do
      RaylibWidgets::Clipboard.reset!
      f = RaylibWidgets::LineEdit.new("hello")
      3.times { f.move_left(extending: true) }
      f.cut.should be_true
      f.text.should eq "he"
      RaylibWidgets::Clipboard.read.should eq "llo"
    end
  end

  describe "word movement (#258)" do
    it "steps to the start of the word on the left and past the end on the right" do
      f = RaylibWidgets::LineEdit.new("alpha beta gamma")
      f.move_word_left
      f.caret.should eq 11
      f.move_word_left
      f.caret.should eq 6
      f.move_word_right
      f.caret.should eq 10
    end

    it "saturates at both ends instead of wrapping" do
      f = RaylibWidgets::LineEdit.new("one two")
      f.move_home
      f.move_word_left
      f.caret.should eq 0
      f.move_end
      f.move_word_right
      f.caret.should eq 7
    end

    it "extends a selection when asked" do
      f = RaylibWidgets::LineEdit.new("alpha beta")
      f.move_home
      f.move_word_right(extending: true)
      f.selection_range.should eq({0, 5})
      f.selected_text.should eq "alpha"
    end

    # The one place it deliberately differs from `#move_left`, which
    # collapses onto the selection's near boundary without moving at
    # all -- a chord that did that would visibly do nothing on a field
    # opened select-all, which is the state a rename arrives in.
    it "moves out of a full selection rather than collapsing onto its edge" do
      f = RaylibWidgets::LineEdit.new("alpha beta")
      f.select_all
      f.move_word_left
      f.caret.should eq 6
      f.selecting?.should be_false
    end
  end

  describe "#set" do
    it "puts the caret at the end and forgets any selection" do
      f = RaylibWidgets::LineEdit.new("abc")
      f.select_all
      f.set("longer")
      f.text.should eq "longer"
      f.caret.should eq 6
      f.selecting?.should be_false
    end
  end

  it "counts characters, not bytes" do
    f = RaylibWidgets::LineEdit.new("naïve")
    f.size.should eq 5
    f.move_left
    f.move_left
    f.delete_backward
    f.text.should eq "nave"
  end

  # Ten pixels a character, so every expected index below is arithmetic
  # on the width: 50 pixels hold five characters.
  describe "the view of a field narrower than its text (plan 285 backlog)" do
    measure = ->(s : String) { s.size * 10 }

    it "starts at the first character and stays there while the caret is in view" do
      f = RaylibWidgets::LineEdit.new("abc")
      f.scroll_to_caret(50) { |s| measure.call(s) }.should eq 0
      f.shown_text(50) { |s| measure.call(s) }.should eq "abc"
    end

    it "follows the caret off the right edge, by the least distance" do
      f = RaylibWidgets::LineEdit.new("abcdefghij")
      f.scroll_to_caret(50) { |s| measure.call(s) }.should eq 5
      f.shown_text(50) { |s| measure.call(s) }.should eq "fghij"
    end

    it "follows the caret off the left edge, and Home shows the start" do
      f = RaylibWidgets::LineEdit.new("abcdefghij")
      f.scroll_to_caret(50) { |s| measure.call(s) }
      f.move_left
      f.scroll_to_caret(50) { |s| measure.call(s) }.should eq 5
      3.times { f.move_left }
      f.scroll_to_caret(50) { |s| measure.call(s) }.should eq 5
      2.times { f.move_left }
      f.caret.should eq 4
      f.scroll_to_caret(50) { |s| measure.call(s) }.should eq 4
      f.move_home
      f.scroll_to_caret(50) { |s| measure.call(s) }.should eq 0
      f.shown_text(50) { |s| measure.call(s) }.should eq "abcde"
    end

    it "does not move while the caret walks inside the view" do
      f = RaylibWidgets::LineEdit.new("abcdefghij")
      f.move_home
      f.scroll_to_caret(50) { |s| measure.call(s) }
      5.times { f.move_right }
      f.scroll_to_caret(50) { |s| measure.call(s) }.should eq 0
      f.move_right
      f.scroll_to_caret(50) { |s| measure.call(s) }.should eq 1
      f.move_end
      f.scroll_to_caret(50) { |s| measure.call(s) }.should eq 5
    end

    it "pulls back when deleting leaves room on the right" do
      f = RaylibWidgets::LineEdit.new("abcdefghij")
      f.scroll_to_caret(50) { |s| measure.call(s) }
      3.times { f.delete_backward }
      f.text.should eq "abcdefg"
      f.scroll_to_caret(50) { |s| measure.call(s) }.should eq 2
      f.shown_text(50) { |s| measure.call(s) }.should eq "cdefg"
    end

    it "goes back to the start when the text is replaced by something that fits" do
      f = RaylibWidgets::LineEdit.new("abcdefghij")
      f.scroll_to_caret(50) { |s| measure.call(s) }
      f.set("xy")
      f.scroll_to_caret(50) { |s| measure.call(s) }.should eq 0
      f.shown_text(50) { |s| measure.call(s) }.should eq "xy"
    end

    it "cuts the shown text at a whole character, never past the width" do
      f = RaylibWidgets::LineEdit.new("abcdefghij")
      f.move_home
      f.scroll_to_caret(55) { |s| measure.call(s) }
      f.shown_text(55) { |s| measure.call(s) }.should eq "abcde"
    end
  end

  # burl-ff's pass on lane-lineedits: the view was found one character at a
  # time, measuring a substring each step, so a pasted 100,000-character
  # line in an uncapped field (note-find, a view's query) cost about 10^10
  # glyph measures on one frame. The predicate: placing the view and cutting
  # the shown text over a line that long costs at most `MEASURE_BOUND`
  # measures in each direction a caret can jump.
  describe "the view of a very long line" do
    long = "a" * 100_000
    width = 300

    it "is placed with a bounded number of measures, wherever the caret jumps" do
      f = RaylibWidgets::LineEdit.new(long)
      measures = 0
      count = ->(s : String) { measures += 1; s.size * 10 }
      [-> { }, -> { f.move_home }, -> { f.move_to(50_000) }, -> { f.move_end }].each do |jump|
        jump.call
        measures = 0
        f.scroll_to_caret(width) { |s| count.call(s) }
        f.shown_text(width) { |s| count.call(s) }
        measures.should be <= MEASURE_BOUND
      end
    end

    it "lands where the one-character-at-a-time search landed, for any widths" do
      rng = Random.new(42)
      500.times do
        text = String.build { |io| rng.rand(1..60).times { io << "ilmwW. "[rng.rand(7)] } }
        widths = {'i' => 4, 'l' => 5, 'm' => 13, 'w' => 12, 'W' => 16, '.' => 4, ' ' => 5}
        measure = ->(s : String) { s.chars.sum { |c| widths[c] } }
        box = rng.rand(10..120)
        f = RaylibWidgets::LineEdit.new(text)
        reference = ReferenceView.new
        rng.rand(1..6).times do
          f.move_to(rng.rand(0..text.size)) if rng.rand(2) == 0
          got = f.scroll_to_caret(box) { |s| measure.call(s) }
          want = reference.scroll(text, f.caret, box, measure)
          got.should eq want
          f.shown_text(box) { |s| measure.call(s) }.should eq reference.shown(text, box, measure)
        end
      end
    end
  end
end

# Three passes, one for each direction a caret can jump plus the cut:
# a binary search over 100,000 characters is about 17 measures, so each
# call is a few dozen. One character at a time was about 100,000.
MEASURE_BOUND = 200

# The one-character-at-a-time view as lane-lineedits wrote it (42ee737e),
# kept here as the reference the faster search must agree with.
private class ReferenceView
  @start = 0

  def scroll(text : String, caret : Int32, width : Int32, measure : String -> Int32) : Int32
    @start = @start.clamp(0, caret)
    while @start < caret && measure.call(text[@start...caret]) > width
      @start += 1
    end
    while @start > 0 && measure.call(text[(@start - 1)..]) <= width
      @start -= 1
    end
    @start
  end

  def shown(text : String, width : Int32, measure : String -> Int32) : String
    start = @start.clamp(0, text.size)
    stop = text.size
    while stop > start && measure.call(text[start...stop]) > width
      stop -= 1
    end
    text[start...stop]
  end
end
