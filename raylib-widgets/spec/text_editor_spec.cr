require "./spec_helper"

private alias Pos = RaylibWidgets::TextEditor::Pos

# An editor whose every line already carries an id -- `id0`, `id1`, ...
# in line order -- which is the state an owner that has stored this text
# hands back. Ids the *owner* invented: the editor never mints one.
private def ided(text : String) : RaylibWidgets::TextEditor
  ids = text.split('\n').map_with_index { |_, i| "id#{i}".as(String?) }
  RaylibWidgets::TextEditor.new(text, ids)
end

# Ticket #18's fixture, verbatim from the audit that found the bug's
# other two homes: at width 10 the first line fills a visual row
# exactly and the second wraps into segments starting at columns 0, 6
# and 12, so "one past this segment's last character" and "the next
# segment's first" are the same column twice over.
private def wrapped18 : RaylibWidgets::TextEditor
  RaylibWidgets::TextEditor.new("xxxxxxxxxx\nabcde fghij klmno")
end

# Ticket #209's proportional stand-in for a real font: `M` is three
# units wide, `i` is one, everything else is two. Top-level rather than
# inside the `describe` that uses them because Crystal cannot declare a
# method inside a block, and shared by every measured-wrap example so
# that "what this font thinks is wide" is stated exactly once.
#
# No inter-character spacing, so the arithmetic in each example stays
# readable. A real owner's measure function (burl's) adds raylib's
# per-glyph spacing and consults two font atlases; nothing in
# `TextEditor` cares which.
def wrap_units(text : String) : Int32
  text.chars.sum { |c| c == 'M' ? 3 : (c == 'i' ? 1 : 2) }
end

def wrap_width_px(px : Int32, key : Int32 = 0) : RaylibWidgets::TextEditor::WrapWidth
  RaylibWidgets::TextEditor::WrapWidth.pixels(px, key,
    ->(wl : RaylibWidgets::TextEditor::WrappedLine) { wrap_units(wl.text) })
end

describe RaylibWidgets::TextEditor do
  it "round-trips text through lines" do
    ed = RaylibWidgets::TextEditor.new("first\nsecond\nthird")
    ed.line_count.should eq(3)
    ed.line(1).should eq("second")
    ed.text.should eq("first\nsecond\nthird")
  end

  it "starts with the cursor at the very beginning" do
    ed = RaylibWidgets::TextEditor.new("abc")
    ed.cursor.should eq(Pos.new(0, 0))
  end

  describe "movement" do
    it "moves left and right within and across lines" do
      ed = RaylibWidgets::TextEditor.new("ab\ncd")
      ed.move_right
      ed.move_right
      ed.cursor.should eq(Pos.new(0, 2))
      ed.move_right # crosses into line 1
      ed.cursor.should eq(Pos.new(1, 0))
      ed.move_left # back across the boundary
      ed.cursor.should eq(Pos.new(0, 2))
    end

    it "does nothing moving left at the very start or right at the very end" do
      ed = RaylibWidgets::TextEditor.new("ab")
      ed.move_left
      ed.cursor.should eq(Pos.new(0, 0))
      ed.move_right
      ed.move_right
      ed.move_right
      ed.cursor.should eq(Pos.new(0, 2))
    end

    it "moves home and end" do
      ed = RaylibWidgets::TextEditor.new("hello")
      ed.move_right
      ed.move_right
      ed.move_end(80)
      ed.cursor.should eq(Pos.new(0, 5))
      ed.move_home(80)
      ed.cursor.should eq(Pos.new(0, 0))
    end

    it "moves word-wise over the same boundary rule Ctrl+D uses (#258)" do
      ed = RaylibWidgets::TextEditor.new("alpha beta gamma")
      ed.move_end(999)
      ed.move_word_left
      ed.cursor.should eq(Pos.new(0, 11))
      ed.move_word_left
      ed.cursor.should eq(Pos.new(0, 6))
      ed.move_word_right
      ed.cursor.should eq(Pos.new(0, 10))
    end

    # A line boundary is a stop, one word at a time exactly as the plain
    # arrows cross one character at a time. An editor that ran straight
    # into the next line's first word would be unusable in a list.
    it "stops at a line boundary rather than skipping into the next line's word" do
      ed = RaylibWidgets::TextEditor.new("one two\nthree four")
      ed.move_end(999)
      ed.move_word_right
      ed.cursor.should eq(Pos.new(1, 0))
      ed.move_word_right
      ed.cursor.should eq(Pos.new(1, 5))
      ed.move_word_left
      ed.cursor.should eq(Pos.new(1, 0))
      ed.move_word_left
      ed.cursor.should eq(Pos.new(0, 7))
    end

    it "does nothing word-wise at the very start or the very end" do
      ed = RaylibWidgets::TextEditor.new("solo")
      ed.move_word_left
      ed.cursor.should eq(Pos.new(0, 0))
      ed.move_end(999)
      ed.move_word_right
      ed.cursor.should eq(Pos.new(0, 4))
    end

    it "extends a selection word-wise" do
      ed = RaylibWidgets::TextEditor.new("alpha beta")
      ed.move_word_right(extending: true)
      ed.selected_text.should eq("alpha")
    end

    it "moves every cursor word-wise" do
      ed = RaylibWidgets::TextEditor.new("alpha beta\ngamma delta")
      ed.add_cursor_at(Pos.new(1, 0))
      ed.move_word_right
      ed.cursors.map(&.cursor).should eq([Pos.new(0, 5), Pos.new(1, 5)])
    end

    it "move_to jumps directly to an arbitrary position" do
      ed = RaylibWidgets::TextEditor.new("abc\ndef")
      ed.move_to(Pos.new(1, 2))
      ed.cursor.should eq(Pos.new(1, 2))
    end

    it "move_to clamps row and col into range" do
      ed = RaylibWidgets::TextEditor.new("ab\ncdef")
      ed.move_to(Pos.new(99, 99))
      ed.cursor.should eq(Pos.new(1, 4)) # last row, clamped to its length
      ed.move_to(Pos.new(0, 99))
      ed.cursor.should eq(Pos.new(0, 2)) # row 0 clamped to its own length
    end

    it "move_to with extending: true extends the selection" do
      ed = RaylibWidgets::TextEditor.new("hello world")
      3.times { ed.move_right }
      ed.move_to(Pos.new(0, 8), extending: true)
      ed.selected_text.should eq("lo wo")
    end

    # The three below are what Shift+click is, once the pixel has become
    # a `Pos` (burl #232). Asserted here rather than at the App level
    # because this is where the behaviour actually lives and where it
    # can be read without a window -- and because "the anchor is kept"
    # was an assumption about `#set_cursor` before it was a test.
    it "move_to with extending: true keeps the anchor an existing selection already had" do
      # Shift+click after a double-click. `#select_word_at_primary`
      # leaves the caret at the word's *end* and the anchor at its
      # start, so re-anchoring at the caret here would silently drop the
      # word from the result -- the difference between extending a
      # selection and starting a new one from its far edge.
      ed = RaylibWidgets::TextEditor.new("alpha beta gamma")
      ed.move_to(Pos.new(0, 8))
      ed.select_word_at_primary
      ed.selected_text.should eq("beta")
      ed.move_to(Pos.new(0, 16), extending: true)
      ed.selected_text.should eq("beta gamma")
    end

    it "move_to with extending: true can extend back across its own anchor" do
      # Shift+click *before* the selection rather than after it. The
      # anchor does not move, so the range simply flips sides -- there
      # is no separate "extend backwards" rule to get wrong.
      ed = RaylibWidgets::TextEditor.new("alpha beta gamma")
      ed.move_to(Pos.new(0, 8))
      ed.select_word_at_primary
      ed.move_to(Pos.new(0, 0), extending: true)
      ed.selected_text.should eq("alpha ")
    end

    it "move_to with extending: false drops the anchor a previous extend left" do
      # The other half of the same decision: an *unmodified* click after
      # a Shift+click must land a bare caret, not keep growing the
      # selection the Shift+click started.
      ed = RaylibWidgets::TextEditor.new("alpha beta gamma")
      ed.move_to(Pos.new(0, 6))
      ed.move_to(Pos.new(0, 10), extending: true)
      ed.selected_text.should eq("beta")
      ed.move_to(Pos.new(0, 2))
      ed.selection_range.should be_nil
    end

    it "moves up/down across wrapped visual lines, not just logical ones" do
      # "one two three" wrapped at width 8 -> "one two " / "three" (see
      # the wrapping spec below for the exact split); moving down from
      # inside the first visual segment should land in the second.
      ed = RaylibWidgets::TextEditor.new("one two three")
      3.times { ed.move_right } # cursor at col 3, inside "one "
      ed.move_down(8)
      ed.cursor.row.should eq(0)  # still logical row 0 -- one long wrapped line
      ed.cursor.col.should be > 7 # moved into the second visual segment
    end

    it "keeps a sticky desired column across multiple vertical moves" do
      ed = RaylibWidgets::TextEditor.new("longer line\nhi\nlonger line")
      5.times { ed.move_right } # col 5 on "longer line"
      ed.move_down(80)
      ed.cursor.should eq(Pos.new(1, 2)) # clamped to "hi"'s length
      ed.move_down(80)
      ed.cursor.col.should eq(5) # restored on the next long-enough line
    end
  end

  describe "selection" do
    it "has no selection until movement extends it" do
      ed = RaylibWidgets::TextEditor.new("hello")
      ed.selecting?.should be_false
      ed.selection_range.should be_nil
    end

    it "extends a selection across characters and reports it normalized" do
      ed = RaylibWidgets::TextEditor.new("hello world")
      5.times { ed.move_right }
      3.times { ed.move_right(extending: true) }
      ed.selected_text.should eq(" wo")
      range = ed.selection_range.not_nil!
      range[0].should eq(Pos.new(0, 5))
      range[1].should eq(Pos.new(0, 8))
    end

    it "clears the selection on a plain (non-extending) move" do
      ed = RaylibWidgets::TextEditor.new("hello world")
      3.times { ed.move_right(extending: true) }
      ed.selecting?.should be_true
      ed.move_right
      ed.selecting?.should be_false
    end

    it "spans multiple lines" do
      ed = RaylibWidgets::TextEditor.new("abc\ndef")
      2.times { ed.move_right }
      # From (0,2): ->(0,3) ->(1,0) [crossing the newline is one step] ->(1,1)
      3.times { ed.move_right(extending: true) }
      ed.selected_text.should eq("c\nd")
    end
  end

  describe "editing" do
    it "inserts typed characters at the cursor" do
      ed = RaylibWidgets::TextEditor.new("ac")
      ed.move_right
      ed.insert_char('b')
      ed.text.should eq("abc")
      ed.cursor.should eq(Pos.new(0, 2))
    end

    it "splits a line on newline and moves the cursor to the new line's start" do
      ed = RaylibWidgets::TextEditor.new("abcd")
      2.times { ed.move_right }
      ed.insert_newline
      ed.text.should eq("ab\ncd")
      ed.cursor.should eq(Pos.new(1, 0))
    end

    it "pastes multi-line text, splicing it into the current line" do
      ed = RaylibWidgets::TextEditor.new("start-end")
      5.times { ed.move_right } # after "start"
      ed.insert_text("1\n2\n3")
      ed.text.should eq("start1\n2\n3-end")
      ed.cursor.should eq(Pos.new(2, 1))
    end

    it "deletes backward, joining lines at a line start" do
      ed = RaylibWidgets::TextEditor.new("ab\ncd")
      ed.move_down(80)
      ed.delete_backward
      ed.text.should eq("abcd")
      ed.cursor.should eq(Pos.new(0, 2))
    end

    it "deletes forward, joining lines at a line end" do
      ed = RaylibWidgets::TextEditor.new("ab\ncd")
      ed.move_end(80)
      ed.delete_forward
      ed.text.should eq("abcd")
      ed.cursor.should eq(Pos.new(0, 2))
    end

    it "deletes an active selection instead of a single character" do
      ed = RaylibWidgets::TextEditor.new("hello world")
      5.times { ed.move_right }
      6.times { ed.move_right(extending: true) }
      ed.delete_backward
      ed.text.should eq("hello")
      ed.selecting?.should be_false
    end

    it "typing over a selection replaces it" do
      ed = RaylibWidgets::TextEditor.new("hello world")
      6.times { ed.move_right }
      5.times { ed.move_right(extending: true) }
      ed.insert_char('!')
      ed.text.should eq("hello !")
    end
  end

  describe "undo/redo" do
    it "coalesces a run of typed characters into a single undo step" do
      ed = RaylibWidgets::TextEditor.new("")
      "abc".each_char { |c| ed.insert_char(c) }
      ed.text.should eq("abc")
      ed.undo
      ed.text.should eq("")
    end

    it "does not coalesce typing across a cursor move" do
      ed = RaylibWidgets::TextEditor.new("")
      ed.insert_char('a')
      ed.move_left
      ed.insert_char('b')
      ed.text.should eq("ba")
      ed.undo
      ed.text.should eq("a")
      ed.undo
      ed.text.should eq("")
    end

    it "gives delete its own undo boundary, separate from typing" do
      ed = RaylibWidgets::TextEditor.new("")
      ed.insert_char('a')
      ed.insert_char('b')
      ed.delete_backward
      ed.text.should eq("a")
      ed.undo
      ed.text.should eq("ab")
      ed.undo
      ed.text.should eq("")
    end

    it "redoes after an undo, and drops redo history on a new edit" do
      ed = RaylibWidgets::TextEditor.new("")
      ed.insert_char('a')
      ed.undo
      ed.can_redo?.should be_true
      ed.redo
      ed.text.should eq("a")

      ed.undo
      ed.insert_char('z')
      ed.can_redo?.should be_false
      ed.text.should eq("z")
    end
  end

  describe "wrapping" do
    it "keeps a short line as a single segment" do
      ed = RaylibWidgets::TextEditor.new("hi")
      wrapped = ed.wrapped_lines(10)
      wrapped.size.should eq(1)
      wrapped[0].text.should eq("hi")
    end

    it "wraps at the last space within the width, keeping the space in the earlier segment" do
      ed = RaylibWidgets::TextEditor.new("one two three")
      wrapped = ed.wrapped_lines(8)
      wrapped.map(&.text).should eq(["one two ", "three"])
      # Segments must tile the line exactly: concatenation round-trips.
      wrapped.map(&.text).join.should eq("one two three")
    end

    it "hard-breaks a single word longer than the width" do
      ed = RaylibWidgets::TextEditor.new("supercalifragilistic")
      wrapped = ed.wrapped_lines(6)
      wrapped.map(&.text).join.should eq("supercalifragilistic")
      wrapped.first.text.size.should eq(6)
    end

    it "maps a screen row/col back to the right logical position" do
      ed = RaylibWidgets::TextEditor.new("one two three")
      pos = ed.position_at(8, 1, 2) # second visual row ("three"), col 2
      pos.should eq(Pos.new(0, 8 + 2))
    end
  end

  # Burl ticket #209. Every editor before this one had exactly one
  # notion of "too wide": more than N characters. A proportional font
  # has no such N, and the specs below are written against a font that
  # is deliberately, crudely proportional -- `M` is three units wide,
  # `i` is one, everything else is two -- because that is the only kind
  # of font for which the two answers differ at all.
  describe "wrapping on a measured width" do
    it "fills the same pixel budget whatever the glyphs are worth" do
      # The bug in one example. Both lines are 12 characters; at any
      # single column count they wrap identically, and they must not:
      # one is 36 units wide and the other is 12.
      wide = RaylibWidgets::TextEditor.new("MM MM MM MM MM MM")
      narrow = RaylibWidgets::TextEditor.new("ii ii ii ii ii ii")

      budget = 20
      wide.wrapped_lines(wrap_width_px(budget)).each { |wl| wrap_units(wl.text.rstrip(' ')).should be <= budget }
      narrow.wrapped_lines(wrap_width_px(budget)).each { |wl| wrap_units(wl.text.rstrip(' ')).should be <= budget }

      # ...and the narrow one uses the budget it was given rather than
      # stopping where the wide one had to. This is the gutter, stated
      # as an assertion: a column count cannot make both of these true.
      wide.wrapped_lines(wrap_width_px(budget)).size.should eq(3)   # "MM MM " is 15, a third "MM" would be 24
      narrow.wrapped_lines(wrap_width_px(budget)).size.should eq(2) # "ii ii ii ii " fits in 20
    end

    it "moves a break point one pixel at a time, not one column at a time" do
      # The other half of #209: a column count is a step function of the
      # pane width, so dragging a splitter re-wraps every paragraph at
      # once or does nothing at all. Sweeping the budget one unit at a
      # time, the number of visual rows must never jump by more than the
      # width actually justifies -- and must change *somewhere* in the
      # sweep rather than only at column boundaries.
      ed = RaylibWidgets::TextEditor.new("Mi Mi Mi Mi Mi Mi Mi Mi")
      counts = (8..40).map { |px| ed.wrapped_lines(wrap_width_px(px)).size }
      counts.first.should be > counts.last
      # Monotonic: a wider pane never needs more rows.
      counts.each_cons(2) { |(a, b)| b.should be <= a }
      # And it moves in more places than a column count could: the
      # 8..40 sweep is 33 widths and 4 characters' worth of columns.
      counts.uniq.size.should be > 4
    end

    it "still tiles each logical row exactly" do
      ed = RaylibWidgets::TextEditor.new("MMi one Mii two iiiM three")
      wrapped = ed.wrapped_lines(wrap_width_px(14))
      wrapped.map(&.text).join.should eq("MMi one Mii two iiiM three")
      wrapped.each { |wl| wl.logical_row.should eq(0) }
      wrapped.each_cons(2) do |(a, b)|
        b.start_col.should eq(a.start_col + a.text.size)
      end
    end

    it "hard-breaks a word too wide for any line, and always makes progress" do
      ed = RaylibWidgets::TextEditor.new("MMMMMM")
      # A budget narrower than a single glyph: every segment is one
      # character, and the loop terminates.
      wrapped = ed.wrapped_lines(wrap_width_px(1))
      wrapped.map(&.text).should eq(["M", "M", "M", "M", "M", "M"])
    end

    it "leaves an empty line as one empty segment" do
      ed = RaylibWidgets::TextEditor.new("Mi\n\nMi")
      ed.wrapped_lines(wrap_width_px(10)).map(&.text).should eq(["Mi", "", "Mi"])
    end

    it "puts the caret where the measured wrap put the break" do
      # Home/End/Up/Down and the click hit-test all take the same width
      # the layout did, so a measured wrap moves them together with it.
      ed = RaylibWidgets::TextEditor.new("MM MM MM MM")
      w = wrap_width_px(20)
      ed.wrapped_lines(w).map(&.text).should eq(["MM MM ", "MM MM"])
      ed.move_to(Pos.new(0, 2))
      ed.move_end(w)
      ed.cursor.should eq(Pos.new(0, 5)) # before the space the wrap absorbed
      ed.move_to(Pos.new(0, 8))
      ed.move_home(w)
      ed.cursor.should eq(Pos.new(0, 6))
      ed.position_at(w, 1, 1).should eq(Pos.new(0, 7))
    end

    it "columns and pixels are the same wrap when the font is not proportional" do
      # A measure function of one unit per character is a column count
      # spelled in pixels, and the two paths must agree exactly --
      # which is what makes `Settings#wrap_columns` a short-circuit
      # rather than a second wrapper.
      flat = RaylibWidgets::TextEditor::WrapWidth.pixels(8, 0,
        ->(wl : RaylibWidgets::TextEditor::WrappedLine) { wl.text.size })
      ed = RaylibWidgets::TextEditor.new("one two three\nsupercalifragilistic\na    bbbbbb")
      ed.wrapped_lines(flat).map(&.text).should eq(ed.wrapped_lines(8).map(&.text))
    end
  end

  # The cache `#wrapped_lines` grew in #209, asserted rather than
  # assumed: a memo that quietly recomputes is still correct and is
  # exactly the failure worth catching, because the whole reason
  # measured wrapping is affordable is that it does not happen twice.
  describe "wrap caching" do
    it "computes once for repeated asks and recomputes after an edit" do
      calls = 0
      measure = ->(wl : RaylibWidgets::TextEditor::WrappedLine) { calls += 1; wl.text.size }
      w = RaylibWidgets::TextEditor::WrapWidth.pixels(8, 1, measure)

      ed = RaylibWidgets::TextEditor.new("one two three")
      first = ed.wrapped_lines(w)
      after_first = calls
      after_first.should be > 0

      3.times { ed.wrapped_lines(w) }
      calls.should eq(after_first)
      ed.wrapped_lines(w).should be(first)

      ed.insert_char('x')
      ed.wrapped_lines(w)
      calls.should be > after_first
    end

    it "recomputes when the width or the owner's key moves" do
      calls = 0
      measure = ->(wl : RaylibWidgets::TextEditor::WrappedLine) { calls += 1; wl.text.size }
      ed = RaylibWidgets::TextEditor.new("one two three")

      ed.wrapped_lines(RaylibWidgets::TextEditor::WrapWidth.pixels(8, 1, measure))
      a = calls
      ed.wrapped_lines(RaylibWidgets::TextEditor::WrapWidth.pixels(9, 1, measure))
      b = calls
      b.should be > a
      # Same width, different key -- a font size change, say. The struct
      # is otherwise identical and the cache must still miss.
      ed.wrapped_lines(RaylibWidgets::TextEditor::WrapWidth.pixels(9, 2, measure))
      calls.should be > b
    end

    it "never serves a column wrap for a pixel width of the same number" do
      ed = RaylibWidgets::TextEditor.new("one two three")
      by_columns = ed.wrapped_lines(6).map(&.text)
      by_pixels = ed.wrapped_lines(
        RaylibWidgets::TextEditor::WrapWidth.pixels(6, 0,
          ->(wl : RaylibWidgets::TextEditor::WrappedLine) { wl.text.size * 2 })).map(&.text)
      by_pixels.should_not eq(by_columns)
    end
  end

  # Ticket #9. "one two three" at width 8 wraps to ["one two ",
  # "three"], so the logical line's ends (0 and 13) and the first
  # visual row's ends are genuinely different places -- which is the
  # whole bug.
  describe "wrap-aware home/end" do
    it "leaves an unwrapped line exactly where logical Home/End did" do
      ed = RaylibWidgets::TextEditor.new("hello\nworld")
      ed.move_to(Pos.new(1, 2))
      ed.move_end(80)
      ed.cursor.should eq(Pos.new(1, 5))
      ed.move_home(80)
      ed.cursor.should eq(Pos.new(1, 0))
    end

    it "goes to the ends of the caret's own visual row, not the line's" do
      ed = RaylibWidgets::TextEditor.new("one two three")
      ed.move_to(Pos.new(0, 2))
      ed.move_end(8)
      # After "two", not after "three" -- and before the space the wrap
      # broke after, which is drawn on this row but is not text.
      ed.cursor.should eq(Pos.new(0, 7))
      ed.move_home(8)
      ed.cursor.should eq(Pos.new(0, 0))
    end

    it "uses the second visual row's ends when the caret is on it" do
      ed = RaylibWidgets::TextEditor.new("one two three")
      ed.move_to(Pos.new(0, 10))
      ed.move_home(8)
      ed.cursor.should eq(Pos.new(0, 8))
      ed.move_end(8)
      ed.cursor.should eq(Pos.new(0, 13))
    end

    it "keeps End's landing spot on the row it was pressed on" do
      # The column one past a wrapped segment's last character is also
      # the next segment's first, and `visual_index_of` resolves that
      # shared column to the *later* row -- so an End that landed there
      # would draw the caret at the start of the row below. This is the
      # assertion that the caret stays put visually, in the same terms
      # a renderer asks the question.
      ed = RaylibWidgets::TextEditor.new("one two three")
      wrapped = ed.wrapped_lines(8)
      ed.move_to(Pos.new(0, 2))
      ed.move_end(8)
      ed.visual_index_of(ed.cursor, wrapped).should eq(0)
    end

    it "keeps a hard-broken segment's End on its own row too" do
      # No space to break after, so there is no trailing space to drop
      # -- only the "strictly before the next segment" bound keeps this
      # caret on its row.
      ed = RaylibWidgets::TextEditor.new("supercalifragilistic")
      wrapped = ed.wrapped_lines(6)
      wrapped.map(&.text).should eq(["superc", "alifra", "gilist", "ic"])
      ed.move_to(Pos.new(0, 2))
      ed.move_end(6)
      ed.cursor.should eq(Pos.new(0, 5))
      ed.visual_index_of(ed.cursor, wrapped).should eq(0)
      ed.move_home(6)
      ed.cursor.should eq(Pos.new(0, 0))
    end

    it "drops every trailing space a word wrap absorbed, not just one" do
      ed = RaylibWidgets::TextEditor.new("a    bbbbbb")
      ed.wrapped_lines(6).map(&.text).should eq(["a    ", "bbbbbb"])
      ed.move_to(Pos.new(0, 3))
      ed.move_end(6)
      ed.cursor.should eq(Pos.new(0, 1)) # just after the "a"
    end

    it "is a no-op at a visual row boundary the caret already sits on" do
      # Col 8 is both "one past the first segment" and "the start of
      # the second"; the caret renders on the second, so Home must
      # leave it alone rather than pulling it back to col 0.
      ed = RaylibWidgets::TextEditor.new("one two three")
      ed.move_to(Pos.new(0, 8))
      ed.move_home(8)
      ed.cursor.should eq(Pos.new(0, 8))
      ed.move_end(8)
      ed.move_end(8)
      ed.cursor.should eq(Pos.new(0, 13))
    end

    it "wraps the right logical line when there are several" do
      ed = RaylibWidgets::TextEditor.new("short\none two three\nalso short")
      ed.move_to(Pos.new(1, 10))
      ed.move_home(8)
      ed.cursor.should eq(Pos.new(1, 8))
      ed.move_end(8)
      ed.cursor.should eq(Pos.new(1, 13))
    end

    it "extends the selection to the visual row's end" do
      ed = RaylibWidgets::TextEditor.new("one two three")
      ed.move_to(Pos.new(0, 4))
      ed.move_end(8, extending: true)
      ed.selection_range.should eq({Pos.new(0, 4), Pos.new(0, 7)})
      ed.selected_text.should eq("two")
      ed.move_home(8, extending: true)
      ed.selection_range.should eq({Pos.new(0, 0), Pos.new(0, 4)})
    end

    it "forgets the sticky column, like every other horizontal move" do
      ed = RaylibWidgets::TextEditor.new("aaaaa\nx\naaaaa")
      ed.move_to(Pos.new(0, 4))
      ed.move_down(80) # clamped onto the short line, remembering col 4
      ed.move_home(80)
      ed.move_down(80) # ...which Home must have dropped
      ed.cursor.should eq(Pos.new(2, 0))
    end

    it "moves every cursor to its own visual row's ends" do
      ed = RaylibWidgets::TextEditor.new("one two three")
      ed.move_to(Pos.new(0, 2))
      ed.add_cursor_at(Pos.new(0, 10))
      ed.move_end(8)
      ed.cursors.map(&.cursor).should eq([Pos.new(0, 7), Pos.new(0, 13)])
      ed.move_home(8)
      ed.cursors.map(&.cursor).should eq([Pos.new(0, 0), Pos.new(0, 8)])
    end
  end

  # Ticket #18. The bound `#visual_end_col` computes for End is the
  # bound *every* caller that puts a caret on a nominated visual row
  # needs, and three of them were clamping to `start_col + text.size`
  # on their own -- which is exactly the next segment's `start_col`, so
  # each of them could draw the caret one row below the row it asked
  # for.
  #
  # The fixture is the audit's: width 10 over `"xxxxxxxxxx\nabcde fghij
  # klmno"`, whose second line wraps into segments starting at columns
  # 0, 6 and 12. Every assertion below asks `#visual_index_of` which
  # row the caret ended up on, because that -- not the `{row, col}`
  # pair -- is the question a renderer asks and the one the bug got
  # wrong.
  describe "keeping a caret on the visual row it was aimed at" do
    seg_starts = [0, 6, 12]

    it "wraps the fixture the way the bug report describes" do
      ed = wrapped18
      wrapped = ed.wrapped_lines(10)
      wrapped.map(&.text).should eq(["xxxxxxxxxx", "abcde ", "fghij ", "klmno"])
      wrapped[1..].map(&.start_col).should eq(seg_starts)
    end

    describe "move_up / move_down" do
      it "lands Down inside the segment below, not on the row after it" do
        ed = wrapped18
        ed.move_to(Pos.new(0, 6))
        ed.move_down(10)
        # Col 6 of the row below is "abcde "'s end, which is also
        # "fghij "'s start: the caret has to stop before it.
        ed.cursor.should eq(Pos.new(1, 5))
        ed.visual_index_of(ed.cursor, ed.wrapped_lines(10)).should eq(1)
      end

      it "lands Up inside the segment above, not on the row it came from" do
        # A separate fixture because Up only meets the bound when the
        # segment above is *shorter* than the one below: "ab " over
        # "cdefghij ".
        ed = RaylibWidgets::TextEditor.new("xxxxxxxxxx\nab cdefghij klmno")
        ed.wrapped_lines(10).map(&.text).should eq(["xxxxxxxxxx", "ab ", "cdefghij ", "klmno"])
        ed.move_to(Pos.new(1, 11)) # col 8 of "cdefghij "
        ed.move_up(10)
        ed.cursor.should eq(Pos.new(1, 2))
        ed.visual_index_of(ed.cursor, ed.wrapped_lines(10)).should eq(1)
      end

      it "keeps the sticky column across a run of clamped Downs" do
        # Col 9 survives being clamped to 5 on "abcde " and is asked
        # for again on "fghij " -- where it is clamped again, to that
        # row's own end rather than to the next row's start.
        ed = wrapped18
        ed.move_to(Pos.new(0, 9))
        ed.move_down(10)
        ed.cursor.should eq(Pos.new(1, 5))
        ed.move_down(10)
        ed.cursor.should eq(Pos.new(1, 11))
        ed.visual_index_of(ed.cursor, ed.wrapped_lines(10)).should eq(2)
      end

      it "extends a selection to the clamped column, not past it" do
        ed = wrapped18
        ed.move_to(Pos.new(0, 6))
        ed.move_down(10, extending: true)
        ed.selection_range.should eq({Pos.new(0, 6), Pos.new(1, 5)})
      end

      it "is unchanged onto a final segment, where the two bounds agree" do
        # "klmno" ends its logical row, so `start_col + text.size` *is*
        # the line's end and there is no later row to be confused with.
        ed = wrapped18
        ed.move_to(Pos.new(1, 11))
        ed.move_down(10)
        ed.cursor.should eq(Pos.new(1, 17))
        ed.visual_index_of(ed.cursor, ed.wrapped_lines(10)).should eq(3)
      end

      it "is unchanged on lines short enough not to wrap" do
        ed = RaylibWidgets::TextEditor.new("aaaaaaa\nbb\naaaaaaa")
        ed.move_to(Pos.new(0, 7))
        ed.move_down(80)
        ed.cursor.should eq(Pos.new(1, 2))
        ed.move_down(80)
        ed.cursor.should eq(Pos.new(2, 7))
      end
    end

    describe "add_cursor_below / add_cursor_above" do
      it "puts the new caret one visual row down, not two" do
        ed = wrapped18
        ed.move_to(Pos.new(0, 6))
        ed.add_cursor_below(10)
        wrapped = ed.wrapped_lines(10)
        ed.cursors.map(&.cursor).should eq([Pos.new(0, 6), Pos.new(1, 5)])
        ed.cursors.map { |c| ed.visual_index_of(c.cursor, wrapped) }.should eq([0, 1])
      end

      it "puts the new caret one visual row up, not on its own row" do
        ed = RaylibWidgets::TextEditor.new("xxxxxxxxxx\nab cdefghij klmno")
        ed.move_to(Pos.new(1, 11))
        ed.add_cursor_above(10)
        wrapped = ed.wrapped_lines(10)
        # Appended, so the primary stays first: rows 2 then 1.
        ed.cursors.map(&.cursor).should eq([Pos.new(1, 11), Pos.new(1, 2)])
        ed.cursors.map { |c| ed.visual_index_of(c.cursor, wrapped) }.should eq([2, 1])
      end

      it "still chains down a paragraph one row per press" do
        ed = wrapped18
        ed.move_to(Pos.new(0, 6))
        ed.add_cursor_below(10)
        ed.add_cursor_below(10)
        wrapped = ed.wrapped_lines(10)
        ed.cursors.map { |c| ed.visual_index_of(c.cursor, wrapped) }.should eq([0, 1, 2])
      end

      it "is unchanged onto a final segment" do
        ed = wrapped18
        ed.move_to(Pos.new(1, 11))
        ed.add_cursor_below(10)
        ed.cursors.map(&.cursor).should eq([Pos.new(1, 11), Pos.new(1, 17)])
      end
    end

    describe "position_at" do
      it "keeps a click past a wrapped segment's end on that segment's row" do
        # The audit's own call, on the line without the filler row
        # above it: col 6 of "abcde " is "fghij "'s col 0.
        ed = RaylibWidgets::TextEditor.new("abcde fghij klmno")
        pos = ed.position_at(10, 0, 6)
        pos.should eq(Pos.new(0, 5))
        ed.visual_index_of(pos, ed.wrapped_lines(10)).should eq(0)
      end

      it "does the same for a segment part-way down the document" do
        ed = wrapped18
        pos = ed.position_at(10, 1, 6)
        pos.should eq(Pos.new(1, 5))
        ed.visual_index_of(pos, ed.wrapped_lines(10)).should eq(1)
      end

      it "keeps a click on a hard-broken segment on its own row" do
        # No trailing space to drop, so only the "strictly before the
        # next segment" half of the bound is holding this one.
        ed = RaylibWidgets::TextEditor.new("supercalifragilistic")
        pos = ed.position_at(6, 0, 6)
        pos.should eq(Pos.new(0, 5))
        ed.visual_index_of(pos, ed.wrapped_lines(6)).should eq(0)
      end

      it "is unchanged inside a segment" do
        ed = wrapped18
        ed.position_at(10, 1, 3).should eq(Pos.new(1, 3))
        ed.position_at(10, 2, 2).should eq(Pos.new(1, 8))
      end

      it "is unchanged past the end of a final segment" do
        ed = wrapped18
        ed.position_at(10, 3, 9).should eq(Pos.new(1, 17))
        ed.position_at(10, 0, 40).should eq(Pos.new(0, 10))
      end

      it "still clamps a row and a column outside the document" do
        ed = wrapped18
        ed.position_at(10, 99, 99).should eq(Pos.new(1, 17))
        ed.position_at(10, 1, -5).should eq(Pos.new(1, 0))
      end

      it "returns the origin for an empty document" do
        ed = RaylibWidgets::TextEditor.new("")
        ed.position_at(10, 0, 0).should eq(Pos.new(0, 0))
      end
    end
  end

  describe "clipboard" do
    # Every editor shares one `Clipboard`, so a spec that leaves text
    # in it would leak into the next one.
    before_each { RaylibWidgets::Clipboard.reset! }
    after_each { RaylibWidgets::Clipboard.reset! }

    it "copies the selection without deleting it" do
      ed = RaylibWidgets::TextEditor.new("hello world")
      6.times { ed.move_right }
      5.times { ed.move_right(extending: true) }
      ed.copy
      ed.text.should eq("hello world")
      ed.move_left # collapse selection
      ed.paste
      ed.text.should eq("hello worldworld")
    end

    it "cuts the selection, removing it and storing it for paste" do
      ed = RaylibWidgets::TextEditor.new("hello world")
      6.times { ed.move_right }
      5.times { ed.move_right(extending: true) }
      ed.cut
      ed.text.should eq("hello ")
      ed.move_home(80)
      ed.paste
      ed.text.should eq("worldhello ")
    end

    it "copies and pastes between two editors" do
      # The gesture burl's own per-note editors need: the instance the
      # copy happened in is gone by the time the paste happens.
      src = RaylibWidgets::TextEditor.new("hello world")
      6.times { src.move_right }
      5.times { src.move_right(extending: true) }
      src.copy

      dst = RaylibWidgets::TextEditor.new("say ")
      dst.move_end(80)
      dst.paste
      dst.text.should eq("say world")
    end

    it "pastes text carried in from outside, line endings and all" do
      RaylibWidgets::Clipboard.provide(-> { "one\r\ntwo".as(String?) }, ->(_t : String) { })
      ed = RaylibWidgets::TextEditor.new
      ed.paste
      ed.line_count.should eq(2)
      ed.text.should eq("one\ntwo")
    end

    it "leaves the clipboard alone when nothing is selected" do
      RaylibWidgets::Clipboard.write("from another window")
      ed = RaylibWidgets::TextEditor.new("hello")
      ed.copy
      ed.cut
      ed.text.should eq("hello")
      RaylibWidgets::Clipboard.read.should eq("from another window")
    end

    it "pastes at every cursor" do
      RaylibWidgets::Clipboard.write("X")
      ed = RaylibWidgets::TextEditor.new("ab\ncd")
      ed.add_cursor_below(80)
      ed.paste
      ed.text.should eq("Xab\nXcd")
    end
  end

  # Everything above this line is the single-cursor contract, unchanged
  # by multi-cursor and deliberately left alone: `#cursor`,
  # `#selecting?`, `#selection_range` and `#selected_text` all still
  # report the primary cursor alone, so no existing caller had to
  # change. What follows is the new surface.
  describe "multi-cursor" do
    it "starts with exactly one cursor, which is the primary" do
      ed = RaylibWidgets::TextEditor.new("abc")
      ed.cursors.size.should eq(1)
      ed.cursors[0].cursor.should eq(ed.cursor)
    end

    it "adds a cursor at an arbitrary position without moving the primary" do
      ed = RaylibWidgets::TextEditor.new("abc\ndef")
      ed.add_cursor_at(Pos.new(1, 2))
      ed.cursors.map(&.cursor).should eq([Pos.new(0, 0), Pos.new(1, 2)])
      ed.cursor.should eq(Pos.new(0, 0)) # primary is still index 0
    end

    it "clamps an out-of-range added cursor into the text" do
      ed = RaylibWidgets::TextEditor.new("ab\ncdef")
      ed.add_cursor_at(Pos.new(99, 99))
      ed.cursors[1].cursor.should eq(Pos.new(1, 4))
    end

    it "refuses to stack a second cursor on an occupied position" do
      ed = RaylibWidgets::TextEditor.new("abc")
      ed.add_cursor_at(Pos.new(0, 0)) # where the primary already is
      ed.cursors.size.should eq(1)
    end

    it "collapses back to the primary" do
      ed = RaylibWidgets::TextEditor.new("abc\ndef")
      ed.add_cursor_at(Pos.new(1, 1))
      ed.add_cursor_at(Pos.new(1, 2))
      ed.collapse_to_primary
      ed.cursors.size.should eq(1)
      ed.cursor.should eq(Pos.new(0, 0))
    end

    describe "add_cursor_below / add_cursor_above" do
      it "adds a caret on the next visual line at the same column" do
        ed = RaylibWidgets::TextEditor.new("hello\nworld")
        3.times { ed.move_right }
        ed.add_cursor_below(80)
        ed.cursors.map(&.cursor).should eq([Pos.new(0, 3), Pos.new(1, 3)])
      end

      it "chains downward on repeated presses rather than fighting over one row" do
        ed = RaylibWidgets::TextEditor.new("one\ntwo\nsix\nten")
        2.times { ed.move_right }
        ed.add_cursor_below(80)
        ed.add_cursor_below(80)
        ed.add_cursor_below(80)
        ed.cursors.map(&.cursor).should eq([
          Pos.new(0, 2), Pos.new(1, 2), Pos.new(2, 2), Pos.new(3, 2),
        ])
      end

      it "clamps to a shorter line below" do
        ed = RaylibWidgets::TextEditor.new("longer\nhi")
        5.times { ed.move_right }
        ed.add_cursor_below(80)
        ed.cursors[1].cursor.should eq(Pos.new(1, 2))
      end

      it "does nothing at the last visual line" do
        ed = RaylibWidgets::TextEditor.new("only")
        ed.add_cursor_below(80)
        ed.cursors.size.should eq(1)
      end

      it "grows upward from the top-most caret" do
        ed = RaylibWidgets::TextEditor.new("aaa\nbbb\nccc")
        ed.move_to(Pos.new(2, 1))
        ed.add_cursor_above(80)
        ed.add_cursor_above(80)
        ed.cursors.map(&.cursor).should eq([Pos.new(2, 1), Pos.new(1, 1), Pos.new(0, 1)])
      end

      it "walks visual rows, not logical ones, on a wrapped line" do
        # "one two three" at width 8 wraps to "one two " / "three", so
        # a caret added below stays on logical row 0.
        ed = RaylibWidgets::TextEditor.new("one two three")
        2.times { ed.move_right }
        ed.add_cursor_below(8)
        ed.cursors[1].cursor.should eq(Pos.new(0, 10)) # start_col 8 + 2
      end
    end

    describe "select_next_occurrence" do
      it "selects the word under the primary cursor on the first press" do
        ed = RaylibWidgets::TextEditor.new("foo bar foo")
        ed.move_to(Pos.new(0, 1)) # inside "foo"
        ed.select_next_occurrence
        ed.cursors.size.should eq(1)
        ed.selected_text.should eq("foo")
        ed.selection_range.should eq({Pos.new(0, 0), Pos.new(0, 3)})
      end

      it "selects the word when the cursor rests just past its end" do
        ed = RaylibWidgets::TextEditor.new("foo bar")
        ed.move_to(Pos.new(0, 3)) # right after "foo"
        ed.select_next_occurrence
        ed.selected_text.should eq("foo")
      end

      it "does nothing on whitespace with no word to grab" do
        ed = RaylibWidgets::TextEditor.new("a  b")
        ed.move_to(Pos.new(0, 2))
        ed.select_next_occurrence
        ed.selecting?.should be_false
        ed.cursors.size.should eq(1)
      end

      it "adds a second cursor at the next occurrence on the second press" do
        ed = RaylibWidgets::TextEditor.new("foo bar foo")
        ed.select_next_occurrence # selects "foo" at 0
        ed.select_next_occurrence # adds one at 8
        ed.cursors.size.should eq(2)
        ed.cursors[1].cursor.should eq(Pos.new(0, 11))
        ed.cursors[1].anchor.should eq(Pos.new(0, 8))
        ed.cursor.should eq(Pos.new(0, 3)) # primary untouched
      end

      it "walks forward through every occurrence on repeated presses" do
        ed = RaylibWidgets::TextEditor.new("x\nfoo\nfoo\nfoo")
        ed.move_to(Pos.new(1, 0))
        4.times { ed.select_next_occurrence }
        ed.cursors.map(&.cursor).should eq([Pos.new(1, 3), Pos.new(2, 3), Pos.new(3, 3)])
        ed.cursors.size.should eq(3) # the fourth press found nothing free
      end

      it "wraps around to an earlier occurrence" do
        ed = RaylibWidgets::TextEditor.new("foo bar foo")
        ed.move_to(Pos.new(0, 8)) # the *second* "foo"
        ed.select_next_occurrence # selects it
        ed.select_next_occurrence # only the first one is left, before it
        ed.cursors.map { |c| {c.anchor, c.cursor} }.should eq([
          {Pos.new(0, 8), Pos.new(0, 11)},
          {Pos.new(0, 0), Pos.new(0, 3)},
        ])
      end

      it "finds a match across a line boundary" do
        ed = RaylibWidgets::TextEditor.new("ab\ncd\nab\ncd")
        ed.move_to(Pos.new(0, 0))
        3.times { ed.move_right(extending: true) } # "ab\n"
        ed.selected_text.should eq("ab\n")
        ed.select_next_occurrence
        ed.cursors[1].anchor.should eq(Pos.new(2, 0))
        ed.cursors[1].cursor.should eq(Pos.new(3, 0))
      end

      it "does nothing when the word occurs only where a cursor already is" do
        ed = RaylibWidgets::TextEditor.new("unique word")
        ed.select_next_occurrence # selects "unique"
        ed.select_next_occurrence
        ed.cursors.size.should eq(1)
      end

      # An owner with a region a caret may not enter -- burl's bound
      # wiki links, ticket #63 -- refuses the occurrences inside it and
      # gets the next one that is reachable, rather than a caret it then
      # has to rescue.
      it "skips an occurrence the block refuses and takes the next one" do
        ed = RaylibWidgets::TextEditor.new("foo <foo> foo")
        ed.select_next_occurrence # selects "foo" at 0
        ed.select_next_occurrence { |from, _to| from.col != 5 }
        ed.cursors.size.should eq(2)
        ed.cursors[1].anchor.should eq(Pos.new(0, 10))
        ed.cursors[1].cursor.should eq(Pos.new(0, 13))
      end

      it "adds no cursor at all when every remaining occurrence is refused" do
        ed = RaylibWidgets::TextEditor.new("foo <foo>")
        ed.select_next_occurrence # selects "foo" at 0
        ed.select_next_occurrence { |from, _to| from.col != 5 }
        ed.cursors.size.should eq(1)
        ed.cursor.should eq(Pos.new(0, 3))
      end

      # The wrap-around pass re-scans what the first pass already
      # refused, so a block that says no to everything has to terminate
      # rather than cycle -- the same property "every occurrence is
      # already taken" needs, reached the other way.
      it "terminates when the block refuses everything, wrap-around included" do
        ed = RaylibWidgets::TextEditor.new("foo foo foo")
        ed.move_to(Pos.new(0, 4))
        ed.select_next_occurrence # selects the middle one
        ed.select_next_occurrence { false }
        ed.cursors.size.should eq(1)
      end

      it "hands the block the occurrence's whole span, not just its start" do
        ed = RaylibWidgets::TextEditor.new("ab\nab")
        ed.select_next_occurrence # selects "ab" at 0
        seen = [] of {Pos, Pos}
        ed.select_next_occurrence { |from, to| seen << {from, to}; true }
        seen.should eq([{Pos.new(1, 0), Pos.new(1, 2)}])
      end

      it "is unchanged with no block: every occurrence is acceptable" do
        ed = RaylibWidgets::TextEditor.new("foo <foo> foo")
        ed.select_next_occurrence
        ed.select_next_occurrence
        ed.cursors[1].anchor.should eq(Pos.new(0, 5))
      end
    end

    describe "move_each" do
      # The whole point: `#move_to` collapses (which is right for a
      # click), so an owner enforcing a rule about where a caret may
      # rest could not enforce it at all once a second caret existed.
      it "moves each cursor to its own destination and keeps them all" do
        ed = RaylibWidgets::TextEditor.new("abcdef\nabcdef")
        ed.move_to(Pos.new(0, 2))
        ed.add_cursor_at(Pos.new(1, 4))
        ed.move_each { |c| RaylibWidgets::TextEditor::CursorState.new(Pos.new(c.cursor.row, 0)) }
        ed.cursors.map(&.cursor).should eq([Pos.new(0, 0), Pos.new(1, 0)])
      end

      it "leaves a cursor the block returns unchanged exactly where it was" do
        ed = RaylibWidgets::TextEditor.new("abcdef\nabcdef")
        ed.move_to(Pos.new(0, 2))
        ed.add_cursor_at(Pos.new(1, 4))
        ed.move_each { |c| c }
        ed.cursors.map(&.cursor).should eq([Pos.new(0, 2), Pos.new(1, 4)])
      end

      # A single cursor is the case every pre-#63 caller has, and the
      # one that must look identical to the `#move_to` it replaced.
      it "moves a lone cursor the same as move_to does" do
        a = RaylibWidgets::TextEditor.new("hello world")
        b = RaylibWidgets::TextEditor.new("hello world")
        a.move_to(Pos.new(0, 6))
        b.move_each { |_| RaylibWidgets::TextEditor::CursorState.new(Pos.new(0, 6)) }
        b.cursors.map { |c| {c.cursor, c.anchor} }.should eq(a.cursors.map { |c| {c.cursor, c.anchor} })
      end

      it "can keep one cursor's selection while correcting another's caret" do
        ed = RaylibWidgets::TextEditor.new("hello world")
        ed.move_to(Pos.new(0, 0))
        ed.move_to(Pos.new(0, 5), extending: true) # primary selects "hello"
        ed.add_cursor_at(Pos.new(0, 8))
        ed.move_each do |c|
          next c if c.anchor
          RaylibWidgets::TextEditor::CursorState.new(Pos.new(0, 11), c.anchor, c.desired_col)
        end
        ed.selection_range.should eq({Pos.new(0, 0), Pos.new(0, 5)})
        ed.cursors[1].cursor.should eq(Pos.new(0, 11))
        ed.cursors[1].anchor.should be_nil
      end

      it "clamps a destination past the end of a line" do
        ed = RaylibWidgets::TextEditor.new("ab\ncd")
        ed.move_each { |_| RaylibWidgets::TextEditor::CursorState.new(Pos.new(99, 99)) }
        ed.cursor.should eq(Pos.new(1, 2))
      end

      it "dedupes two cursors the block sent to the same place, keeping the primary" do
        ed = RaylibWidgets::TextEditor.new("abcdef")
        ed.move_to(Pos.new(0, 1))
        ed.add_cursor_at(Pos.new(0, 4))
        ed.move_each { |_| RaylibWidgets::TextEditor::CursorState.new(Pos.new(0, 3)) }
        ed.cursors.size.should eq(1)
        ed.cursor.should eq(Pos.new(0, 3))
      end

      it "carries a cursor's sticky column when the block hands it back" do
        ed = RaylibWidgets::TextEditor.new("abcdef\nab\nabcdef")
        ed.move_to(Pos.new(0, 5))
        ed.move_down(80) # sticks at 5, lands on the short line's end
        ed.move_each { |c| RaylibWidgets::TextEditor::CursorState.new(c.cursor, c.anchor, c.desired_col) }
        ed.move_down(80)
        ed.cursor.should eq(Pos.new(2, 5)) # the sticky column survived
      end

      it "breaks typing coalescence, so an undo stops at the correction" do
        ed = RaylibWidgets::TextEditor.new("ab")
        ed.move_to(Pos.new(0, 2))
        ed.insert_char('c')
        ed.move_each { |c| c }
        ed.insert_char('d')
        ed.undo
        ed.text.should eq("abc")
      end

      # The shape burl uses this for, stated in the editor's own terms
      # rather than in links: an owner has a run of columns no caret may
      # rest strictly inside, and applies it to every caret at once.
      # Columns 4..9 of "word [[hidden]] word" stand in for the token.
      describe "an owner's protected run" do
        protect = ->(ed : RaylibWidgets::TextEditor) do
          ed.move_each do |c|
            col = c.cursor.col
            next c unless c.cursor.row == 0 && col > 4 && col < 9
            at = (col - 4) <= (9 - col) ? 4 : 9
            RaylibWidgets::TextEditor::CursorState.new(Pos.new(0, at), c.anchor, c.desired_col)
          end
        end

        it "leaves a lone caret outside the run alone" do
          ed = RaylibWidgets::TextEditor.new("abcd efghi jklm")
          ed.move_to(Pos.new(0, 2))
          protect.call(ed)
          ed.cursors.size.should eq(1)
          ed.cursor.should eq(Pos.new(0, 2))
        end

        it "pulls a secondary caret out of the run without losing the primary" do
          ed = RaylibWidgets::TextEditor.new("abcd efghi jklm")
          ed.move_to(Pos.new(0, 13))
          ed.add_cursor_at(Pos.new(0, 7))
          protect.call(ed)
          ed.cursors.size.should eq(2)
          ed.cursor.should eq(Pos.new(0, 13))
          ed.cursors[1].cursor.should eq(Pos.new(0, 9))
        end

        it "leaves a secondary caret sitting on either boundary untouched" do
          [4, 9].each do |edge|
            ed = RaylibWidgets::TextEditor.new("abcd efghi jklm")
            ed.move_to(Pos.new(0, 0))
            ed.add_cursor_at(Pos.new(0, edge))
            protect.call(ed)
            ed.cursors.map(&.cursor).should eq([Pos.new(0, 0), Pos.new(0, edge)])
          end
        end

        it "corrects every caret in the run, not only one of them" do
          ed = RaylibWidgets::TextEditor.new("abcd efghi jklm")
          ed.move_to(Pos.new(0, 5))
          ed.add_cursor_at(Pos.new(0, 8))
          protect.call(ed)
          ed.cursors.map(&.cursor).should eq([Pos.new(0, 4), Pos.new(0, 9)])
        end
      end
    end

    describe "editing at every cursor" do
      it "inserts at two cursors on the same line, keeping both correct" do
        # The case bottom-up ordering alone gets wrong: the lower
        # cursor is edited first, and the *upper* cursor's insert then
        # shifts it one more column right. Expect 3 and 7, not 3 and 6.
        ed = RaylibWidgets::TextEditor.new("ab cd")
        ed.move_to(Pos.new(0, 2))
        ed.add_cursor_at(Pos.new(0, 5))
        ed.insert_char('X')
        ed.text.should eq("abX cdX")
        ed.cursors.map(&.cursor).should eq([Pos.new(0, 3), Pos.new(0, 7)])
      end

      it "keeps three cursors on one line correct through a run of typing" do
        ed = RaylibWidgets::TextEditor.new("a.b.c")
        ed.move_to(Pos.new(0, 1))
        ed.add_cursor_at(Pos.new(0, 3))
        ed.add_cursor_at(Pos.new(0, 5))
        "12".each_char { |c| ed.insert_char(c) }
        ed.text.should eq("a12.b12.c12")
        ed.cursors.map(&.cursor).should eq([Pos.new(0, 3), Pos.new(0, 7), Pos.new(0, 11)])
      end

      it "inserts at cursors on different lines" do
        ed = RaylibWidgets::TextEditor.new("one\ntwo\nthree")
        ed.move_to(Pos.new(0, 0))
        ed.add_cursor_at(Pos.new(1, 0))
        ed.add_cursor_at(Pos.new(2, 0))
        ed.insert_char('-')
        ed.text.should eq("-one\n-two\n-three")
        ed.cursors.map(&.cursor).should eq([Pos.new(0, 1), Pos.new(1, 1), Pos.new(2, 1)])
      end

      it "splits a line at every cursor on insert_newline" do
        ed = RaylibWidgets::TextEditor.new("abcd")
        ed.move_to(Pos.new(0, 1))
        ed.add_cursor_at(Pos.new(0, 3))
        ed.insert_newline
        ed.text.should eq("a\nbc\nd")
        ed.cursors.map(&.cursor).should eq([Pos.new(1, 0), Pos.new(2, 0)])
      end

      it "pastes multi-line text at every cursor, keeping row offsets right" do
        ed = RaylibWidgets::TextEditor.new("one\ntwo")
        ed.move_to(Pos.new(0, 3))
        ed.add_cursor_at(Pos.new(1, 3))
        ed.insert_text("X\nY")
        ed.text.should eq("oneX\nY\ntwoX\nY")
        ed.cursors.map(&.cursor).should eq([Pos.new(1, 1), Pos.new(3, 1)])
      end

      it "deletes backward at every cursor" do
        ed = RaylibWidgets::TextEditor.new("aXbXc")
        ed.move_to(Pos.new(0, 2))
        ed.add_cursor_at(Pos.new(0, 4))
        ed.delete_backward
        ed.text.should eq("abc")
        ed.cursors.map(&.cursor).should eq([Pos.new(0, 1), Pos.new(0, 2)])
      end

      it "deletes forward at every cursor" do
        ed = RaylibWidgets::TextEditor.new("aXbXc")
        ed.move_to(Pos.new(0, 1))
        ed.add_cursor_at(Pos.new(0, 3))
        ed.delete_forward
        ed.text.should eq("abc")
        ed.cursors.map(&.cursor).should eq([Pos.new(0, 1), Pos.new(0, 2)])
      end

      it "joins lines correctly when a lower cursor backspaces at column 0" do
        ed = RaylibWidgets::TextEditor.new("ab\ncd\nef")
        ed.move_to(Pos.new(1, 0))
        ed.add_cursor_at(Pos.new(2, 0))
        ed.delete_backward
        ed.text.should eq("abcdef")
        ed.cursors.map(&.cursor).should eq([Pos.new(0, 2), Pos.new(0, 4)])
      end

      it "replaces each cursor's own selection when typing over them" do
        ed = RaylibWidgets::TextEditor.new("foo bar foo")
        ed.select_next_occurrence # "foo" at 0..3
        ed.select_next_occurrence # "foo" at 8..11
        ed.insert_char('Z')
        ed.text.should eq("Z bar Z")
        ed.cursors.map(&.cursor).should eq([Pos.new(0, 1), Pos.new(0, 7)])
      end

      it "deletes every cursor's selection at once" do
        ed = RaylibWidgets::TextEditor.new("foo bar foo baz")
        ed.select_next_occurrence
        ed.select_next_occurrence
        ed.delete_selection
        ed.text.should eq(" bar  baz")
      end

      it "clamps a bystander cursor swallowed by another cursor's selection delete" do
        # Cursor 1 sits at (0,6), inside the selection cursor 2 is about
        # to delete (0,2)..(0,9). It must land somewhere inside the
        # resulting text -- at the edit point -- not dangle past the new
        # end of the line.
        ed = RaylibWidgets::TextEditor.new("ab-------cd")
        ed.move_to(Pos.new(0, 6))
        ed.add_cursor_at(Pos.new(0, 2))
        ed.cursors[1] = RaylibWidgets::TextEditor::CursorState.new(Pos.new(0, 9), Pos.new(0, 2))
        ed.delete_selection
        ed.text.should eq("abcd")
        ed.cursors.each do |c|
          c.cursor.row.should eq(0)
          c.cursor.col.should be <= 4
        end
        # Both ended up at the edit point and merged into one cursor.
        ed.cursors.map(&.cursor).should eq([Pos.new(0, 2)])
      end

      it "clamps a bystander cursor past the new end of a shortened line" do
        ed = RaylibWidgets::TextEditor.new("abcdefgh")
        ed.move_to(Pos.new(0, 7))
        ed.add_cursor_at(Pos.new(0, 0))
        # Cursor 1 (the one at 7) selects the whole line and deletes it.
        ed.cursors[0] = RaylibWidgets::TextEditor::CursorState.new(Pos.new(0, 8), Pos.new(0, 0))
        ed.delete_selection
        ed.text.should eq("")
        ed.cursors.map(&.cursor).should eq([Pos.new(0, 0)])
      end

      it "merges two cursors that collide into one, so typing is not doubled" do
        ed = RaylibWidgets::TextEditor.new("ab")
        ed.move_to(Pos.new(0, 1))
        ed.add_cursor_at(Pos.new(0, 2))
        ed.delete_backward # (0,1) -> (0,0) deleting "a"; (0,2) -> (0,1) deleting "b"
        ed.text.should eq("")
        ed.cursors.size.should eq(1)
        ed.insert_char('z')
        ed.text.should eq("z") # not "zz"
      end

      it "leaves cursor indices stable across an edit, so add_cursor_below chains" do
        ed = RaylibWidgets::TextEditor.new("aaa\nbbb\nccc")
        ed.move_to(Pos.new(0, 1))
        ed.add_cursor_below(80)
        ed.insert_char('!')
        # Index 1 is still the second row's caret after the edit, so the
        # next press extends the chain to row 2 rather than restarting.
        ed.add_cursor_below(80)
        ed.text.should eq("a!aa\nb!bb\nccc")
        ed.cursors.map(&.cursor).should eq([Pos.new(0, 2), Pos.new(1, 2), Pos.new(2, 2)])
      end
    end

    describe "movement with several cursors" do
      it "moves every cursor" do
        ed = RaylibWidgets::TextEditor.new("abcd\nefgh")
        ed.move_to(Pos.new(0, 1))
        ed.add_cursor_at(Pos.new(1, 1))
        ed.move_right
        ed.cursors.map(&.cursor).should eq([Pos.new(0, 2), Pos.new(1, 2)])
      end

      it "gives each cursor its own sticky column on vertical moves" do
        # One shared desired_col would drag both carets to the same
        # column the moment either passed over a short line.
        ed = RaylibWidgets::TextEditor.new("aaaaa\nx\naaaaa\nbbbbb\ny\nbbbbb")
        ed.move_to(Pos.new(0, 4))
        ed.add_cursor_at(Pos.new(3, 2))
        ed.move_down(80) # both land on their short line, clamped
        ed.cursors.map(&.cursor).should eq([Pos.new(1, 1), Pos.new(4, 1)])
        ed.move_down(80) # both restore their own remembered column
        ed.cursors.map(&.cursor).should eq([Pos.new(2, 4), Pos.new(5, 2)])
      end

      it "collapses to one cursor on a click (move_to)" do
        ed = RaylibWidgets::TextEditor.new("abc\ndef")
        ed.add_cursor_at(Pos.new(1, 1))
        ed.move_to(Pos.new(1, 2))
        ed.cursors.size.should eq(1)
        ed.cursor.should eq(Pos.new(1, 2))
      end
    end

    describe "selection_ranges" do
      it "reports every selecting cursor's range while selection_range stays primary-only" do
        ed = RaylibWidgets::TextEditor.new("foo bar foo")
        ed.select_next_occurrence
        ed.select_next_occurrence
        ed.selection_ranges.should eq([
          {Pos.new(0, 0), Pos.new(0, 3)},
          {Pos.new(0, 8), Pos.new(0, 11)},
        ])
        ed.selection_range.should eq({Pos.new(0, 0), Pos.new(0, 3)})
        ed.selected_text.should eq("foo")
      end

      it "skips cursors that are not selecting" do
        ed = RaylibWidgets::TextEditor.new("foo bar")
        ed.select_next_occurrence # primary selects "foo"
        ed.add_cursor_at(Pos.new(0, 6))
        ed.selection_ranges.size.should eq(1)
      end
    end

    describe "undo/redo with several cursors" do
      it "restores the whole cursor list, not just the primary" do
        ed = RaylibWidgets::TextEditor.new("aa\nbb")
        ed.move_to(Pos.new(0, 1))
        ed.add_cursor_at(Pos.new(1, 1))
        ed.insert_char('X')
        ed.text.should eq("aXa\nbXb")
        ed.cursors.size.should eq(2)

        ed.undo
        ed.text.should eq("aa\nbb")
        ed.cursors.map(&.cursor).should eq([Pos.new(0, 1), Pos.new(1, 1)])

        ed.redo
        ed.text.should eq("aXa\nbXb")
        ed.cursors.map(&.cursor).should eq([Pos.new(0, 2), Pos.new(1, 2)])
      end

      it "restores the cursors' selections too" do
        ed = RaylibWidgets::TextEditor.new("foo bar foo")
        ed.select_next_occurrence
        ed.select_next_occurrence
        ed.insert_char('Z')
        ed.undo
        ed.selection_ranges.should eq([
          {Pos.new(0, 0), Pos.new(0, 3)},
          {Pos.new(0, 8), Pos.new(0, 11)},
        ])
      end

      it "treats one multi-cursor keystroke as one undo step" do
        # Not one step per cursor: undoing a two-caret insert has to
        # remove both characters, or the buffer lands in a state the
        # user never typed.
        ed = RaylibWidgets::TextEditor.new("aa\nbb")
        ed.move_to(Pos.new(0, 1))
        ed.add_cursor_at(Pos.new(1, 1))
        ed.insert_char('X')
        ed.undo
        ed.text.should eq("aa\nbb")
        ed.can_undo?.should be_false
      end

      it "coalesces a multi-cursor run of typing into one undo step" do
        ed = RaylibWidgets::TextEditor.new("aa\nbb")
        ed.move_to(Pos.new(0, 1))
        ed.add_cursor_at(Pos.new(1, 1))
        "XY".each_char { |c| ed.insert_char(c) }
        ed.text.should eq("aXYa\nbXYb")
        ed.undo
        ed.text.should eq("aa\nbb")
      end

      it "records no undo step for an edit that changed nothing" do
        # Every cursor already at the very start of the document, so
        # Backspace is a no-op -- and a no-op must not leave a history
        # entry that makes the *next* undo a surprise.
        ed = RaylibWidgets::TextEditor.new("abc")
        ed.delete_backward
        ed.can_undo?.should be_false
      end
    end
  end

  # A parallel array of ids, one per logical line, carried through every
  # operation that touches `@lines` so that an owner can tell which line
  # is which after an arbitrary editing session without matching text.
  #
  # Two rules do all the work and both are decisions rather than
  # deductions, so they are specced at every column they can be reached
  # from: **a split keeps the id on the upper half**, and **a join keeps
  # the upper line's id**.
  describe "line identity" do
    describe "the owner's side of it" do
      it "starts every line with no id at all" do
        # A line with no id is a line the owner has never seen. Nothing
        # here invents one -- this shard has no dependencies and gains
        # none for this feature.
        RaylibWidgets::TextEditor.new("a\nb\nc").line_ids.should eq([nil, nil, nil])
      end

      it "gives even an empty document its one line's slot" do
        RaylibWidgets::TextEditor.new("").line_ids.should eq([nil])
      end

      it "takes ids from its owner and reports them back" do
        ed = ided("alpha\nbeta")
        ed.line_ids.should eq(["id0", "id1"])
        ed.line_id(1).should eq("id1")
      end

      it "refuses a constructor id list that does not match the line count" do
        expect_raises(ArgumentError, /2 entries for 3 lines/) do
          RaylibWidgets::TextEditor.new("a\nb\nc", ["x".as(String?), "y".as(String?)])
        end
      end

      it "refuses a write-back that does not match the line count" do
        # The case this exists for: the owner read the ids, went away to
        # save, and the user pressed Enter in the meantime. Writing the
        # short array back would attach every id below the split to the
        # wrong line, permanently and in silence.
        ed = ided("alpha\nbeta")
        ed.move_to(Pos.new(0, 2))
        ed.insert_newline
        expect_raises(ArgumentError, /2 entries for 3 lines/) do
          ed.line_ids = ["id0".as(String?), "id1".as(String?)]
        end
      end

      it "hands out a copy an owner cannot desynchronise it with" do
        ed = ided("alpha\nbeta")
        stolen = ed.line_ids
        stolen << "not-a-line"
        stolen[0] = "clobbered"
        ed.line_ids.should eq(["id0", "id1"])
      end

      it "sets one line's id without disturbing the others" do
        ed = RaylibWidgets::TextEditor.new("a\nb\nc")
        ed.set_line_id(1, "fresh")
        ed.line_ids.should eq([nil, "fresh", nil])
      end
    end

    describe "editing a line's text" do
      it "keeps the id when a character is typed into it" do
        ed = ided("alpha\nbeta")
        ed.move_to(Pos.new(0, 2))
        ed.insert_char('X')
        ed.text.should eq("alXpha\nbeta")
        ed.line_ids.should eq(["id0", "id1"])
      end

      it "keeps the id when a character is deleted from it" do
        ed = ided("alpha\nbeta")
        ed.move_to(Pos.new(1, 2))
        ed.delete_backward
        ed.delete_forward
        ed.text.should eq("alpha\nba")
        ed.line_ids.should eq(["id0", "id1"])
      end

      it "keeps the id when a single-line paste rewrites most of it" do
        ed = ided("alpha\nbeta")
        ed.move_to(Pos.new(0, 0))
        ed.move_to(Pos.new(0, 5), extending: true)
        ed.insert_text("something else entirely")
        ed.text.should eq("something else entirely\nbeta")
        # Identity is not the text: not one character survived and it is
        # still the same line.
        ed.line_ids.should eq(["id0", "id1"])
      end
    end

    describe "splitting a line" do
      it "keeps the id on the upper half and gives the lower half none" do
        ed = ided("alpha\nbeta")
        ed.move_to(Pos.new(0, 2))
        ed.insert_newline
        ed.text.should eq("al\npha\nbeta")
        ed.line_ids.should eq(["id0", nil, "id1"])
      end

      it "keeps the id on the finished line when Enter ends a line" do
        # The overwhelmingly common keystroke -- "this block is done,
        # start the next" -- and the case the rule is chosen for. The
        # upper half is the entire original text and keeps its id; the
        # new empty line below is new.
        ed = ided("alpha\nbeta")
        ed.move_to(Pos.new(0, 5))
        ed.insert_newline
        ed.text.should eq("alpha\n\nbeta")
        ed.line_ids.should eq(["id0", nil, "id1"])
      end

      it "moves the id down with the text when Enter is pressed at column 0" do
        # The mirror case. This was once specced the other way, the id
        # staying on the new empty line above, as the accepted cost of a
        # rule that did not switch on the column. Paul ruled it (plan 185,
        # REMARKFOLLOW, 2026-12-08): the id, and the remark on it, go
        # with the text.
        ed = ided("alpha\nbeta")
        ed.move_to(Pos.new(0, 0))
        ed.insert_newline
        ed.text.should eq("\nalpha\nbeta")
        ed.line_ids.should eq([nil, "id0", "id1"])
      end

      it "gives every line a multi-line paste creates no id" do
        ed = ided("alpha\nbeta")
        ed.move_to(Pos.new(0, 2))
        ed.insert_text("1\n2\n3")
        ed.text.should eq("al1\n2\n3pha\nbeta")
        # The last inserted line carries the original line's tail and is
        # still a new line: a paste is a split with lines dropped in.
        ed.line_ids.should eq(["id0", nil, nil, "id1"])
      end
    end

    describe "joining two lines" do
      it "keeps the upper line's id when Backspace joins at column 0" do
        ed = ided("ab\ncd")
        ed.move_to(Pos.new(1, 0))
        ed.delete_backward
        ed.text.should eq("abcd")
        ed.line_ids.should eq(["id0"])
      end

      it "keeps the upper line's id when Delete joins at end of line" do
        # The same join reached by the other key, and the rule is about
        # which line survives rather than which key was pressed.
        ed = ided("ab\ncd")
        ed.move_to(Pos.new(0, 2))
        ed.delete_forward
        ed.text.should eq("abcd")
        ed.line_ids.should eq(["id0"])
      end

      it "keeps the first line's id when a multi-line selection is deleted" do
        ed = ided("alpha\nbeta\ngamma\ndelta")
        ed.move_to(Pos.new(0, 2))
        ed.move_to(Pos.new(2, 3), extending: true)
        ed.delete_selection
        ed.text.should eq("alma\ndelta")
        ed.line_ids.should eq(["id0", "id3"])
      end

      it "gives the lower line's id when none of the upper line's text survives" do
        # `id0`'s text is gone entirely and the surviving line is made of
        # `id2`'s tail, so `id2` survives: the id goes with the text
        # (REMARKFOLLOW). It was `id0` while "the upper line keeps its
        # id" did not look at how much of each line the join consumed.
        ed = ided("alpha\nbeta\ngamma")
        ed.move_to(Pos.new(0, 0))
        ed.move_to(Pos.new(2, 2), extending: true)
        ed.delete_selection
        ed.text.should eq("mma")
        ed.line_ids.should eq(["id2"])
      end

      it "keeps the upper line's id when the selection takes every character of both lines" do
        # No text survives to say whose line this is, so it stays the
        # upper one, as it always was. Select-all then paste depends on
        # it: the first line keeps its id (TAKEBOTH finds its line so).
        ed = ided("alpha\nbeta\ngamma")
        ed.move_to(Pos.new(0, 0))
        ed.move_to(Pos.new(1, 4), extending: true)
        ed.delete_selection
        ed.text.should eq("\ngamma")
        ed.line_ids.should eq(["id0", "id2"])
      end

      it "keeps the first line's id through select-all and a multi-line paste" do
        ed = ided("base line\nafter")
        ed.select_all
        RaylibWidgets::Clipboard.write("mine at the desk\nafter")
        ed.paste
        ed.text.should eq("mine at the desk\nafter")
        ed.line_ids.should eq(["id0", nil])
        RaylibWidgets::Clipboard.reset!
      end
    end

    describe "split and join as inverses" do
      it "returns the original id after Enter then Backspace" do
        # The single most common accident there is, and the reason the
        # split and the join rules have to agree on *which* half: Enter
        # leaves the id above and `nil` below, Backspace keeps what is
        # above and drops what is below, so the pair mints nothing and
        # loses nothing.
        ed = ided("alpha\nbeta")
        ed.move_to(Pos.new(0, 2))
        ed.insert_newline
        ed.delete_backward
        ed.text.should eq("alpha\nbeta")
        ed.line_ids.should eq(["id0", "id1"])
      end

      it "never duplicates an id across a split" do
        ed = ided("alpha\nbeta\ngamma")
        [Pos.new(0, 1), Pos.new(2, 2), Pos.new(1, 0)].each do |p|
          ed.move_to(p)
          ed.insert_newline
        end
        real = ed.line_ids.compact
        real.uniq.size.should eq(real.size)
      end
    end

    describe "undo and redo" do
      it "restores the ids a join dropped" do
        # Without ids in the snapshot, undoing this would give the text
        # back as two lines and leave the second with no identity -- so
        # the owner would mint a second id for a line it had already
        # stored, and to anything comparing two versions the line would
        # look deleted and recreated.
        ed = ided("ab\ncd")
        ed.move_to(Pos.new(1, 0))
        ed.delete_backward
        ed.line_ids.should eq(["id0"])
        ed.undo
        ed.text.should eq("ab\ncd")
        ed.line_ids.should eq(["id0", "id1"])
      end

      it "removes the slot a split added" do
        ed = ided("alpha\nbeta")
        ed.move_to(Pos.new(0, 2))
        ed.insert_newline
        ed.undo
        ed.text.should eq("alpha\nbeta")
        ed.line_ids.should eq(["id0", "id1"])
      end

      it "redoes to the ids the owner assigned, not to fresh nils" do
        # Split, let the owner name the new line the way a save would,
        # then undo and redo. Redo restores the state as it was when
        # undo left it -- ids included -- so the owner's assignment is
        # not quietly thrown away.
        ed = ided("alpha\nbeta")
        ed.move_to(Pos.new(0, 2))
        ed.insert_newline
        ed.set_line_id(1, "id-saved")
        ed.undo
        ed.line_ids.should eq(["id0", "id1"])
        ed.redo
        ed.text.should eq("al\npha\nbeta")
        ed.line_ids.should eq(["id0", "id-saved", "id1"])
      end
    end

    describe "multi-cursor" do
      # Ids need no equivalent of `#shift_pos`: they live *inside* the
      # array and are re-indexed by the same `insert`/`delete_at` that
      # re-indexes the text, where a cursor is a position stored outside
      # it. What they do need is for both arrays to be touched by the
      # same operation at the same index, which is what these check.
      it "splits at every cursor keeping each upper half's id" do
        ed = ided("aa\nbb\ncc")
        ed.move_to(Pos.new(0, 1))
        ed.add_cursor_at(Pos.new(1, 1))
        ed.add_cursor_at(Pos.new(2, 1))
        ed.insert_newline
        ed.text.should eq("a\na\nb\nb\nc\nc")
        ed.line_ids.should eq(["id0", nil, "id1", nil, "id2", nil])
      end

      it "joins at every cursor back to exactly the original ids" do
        ed = ided("aa\nbb\ncc")
        ed.move_to(Pos.new(0, 1))
        ed.add_cursor_at(Pos.new(1, 1))
        ed.add_cursor_at(Pos.new(2, 1))
        ed.insert_newline
        ed.cursors.map(&.cursor).should eq([Pos.new(1, 0), Pos.new(3, 0), Pos.new(5, 0)])
        ed.delete_backward
        ed.text.should eq("aa\nbb\ncc")
        ed.line_ids.should eq(["id0", "id1", "id2"])
      end

      it "joins forward at every cursor keeping each upper line's id" do
        # Delete-at-end-of-line reaches the join through the other
        # branch, so it gets its own multi-cursor case rather than
        # relying on Backspace's: two joins in one sweep, far enough
        # apart that a rule keeping the *lower* id would leave two
        # visibly wrong ones rather than one.
        ed = ided("a\nb\nc\nd")
        ed.move_to(Pos.new(0, 1))
        ed.add_cursor_at(Pos.new(2, 1))
        ed.delete_forward
        ed.text.should eq("ab\ncd")
        ed.line_ids.should eq(["id0", "id2"])
      end

      it "types at every cursor without disturbing an id" do
        ed = ided("aa\nbb\ncc")
        ed.move_to(Pos.new(0, 1))
        ed.add_cursor_at(Pos.new(1, 1))
        ed.add_cursor_at(Pos.new(2, 1))
        "XY".each_char { |c| ed.insert_char(c) }
        ed.text.should eq("aXYa\nbXYb\ncXYc")
        ed.line_ids.should eq(["id0", "id1", "id2"])
      end

      it "deletes a multi-line selection at every cursor, each surviving line keeping its own id" do
        # Each selection is a whole line, column 0 to column 0, so what
        # is left at each cursor is the next line, untouched: `b` and `d`
        # keep `id1` and `id3` (REMARKFOLLOW). Before, they took the
        # deleted lines' `id0` and `id2`.
        ed = ided("a\nb\nc\nd")
        ed.move_to(Pos.new(0, 0))
        ed.add_cursor_at(Pos.new(2, 0))
        ed.move_down(80, extending: true)
        ed.delete_selection
        ed.text.should eq("b\nd")
        ed.line_ids.should eq(["id1", "id3"])
      end

      it "undoes a multi-cursor split back to the original ids" do
        ed = ided("aa\nbb\ncc")
        ed.move_to(Pos.new(0, 1))
        ed.add_cursor_at(Pos.new(1, 1))
        ed.add_cursor_at(Pos.new(2, 1))
        ed.insert_newline
        ed.undo
        ed.text.should eq("aa\nbb\ncc")
        ed.line_ids.should eq(["id0", "id1", "id2"])
      end

      it "keeps a paste at several cursors aligned" do
        ed = ided("aa\nbb")
        ed.move_to(Pos.new(0, 1))
        ed.add_cursor_at(Pos.new(1, 1))
        ed.insert_text("1\n2")
        ed.text.should eq("a1\n2a\nb1\n2b")
        ed.line_ids.should eq(["id0", nil, "id1", nil])
      end
    end

    # REMARKFOLLOW (plan 185; Paul, 2026-12-08: "If I am on a line at the
    # start and hit enter the line should be the same anchor and just
    # move", and "So move is what I mean cut and paste"). A burl remark
    # hangs on a line id, so where the id goes is where the remark goes.
    describe "an id goes with its line's text (REMARKFOLLOW)" do
      before_each { RaylibWidgets::Clipboard.reset! }
      after_each { RaylibWidgets::Clipboard.reset! }

      it "moves the id down with the text when Enter is pressed at column 0" do
        ed = ided("alpha\nbeta")
        ed.move_to(Pos.new(0, 0))
        ed.insert_newline
        ed.text.should eq("\nalpha\nbeta")
        ed.line_ids.should eq([nil, "id0", "id1"])
      end

      it "keeps the id on the upper half when Enter splits mid-line" do
        ed = ided("alpha\nbeta")
        ed.move_to(Pos.new(0, 2))
        ed.insert_newline
        ed.line_ids.should eq(["id0", nil, "id1"])
      end

      it "mints nothing and loses nothing for Enter at column 0 then Backspace" do
        ed = ided("alpha\nbeta")
        ed.move_to(Pos.new(1, 0))
        ed.insert_newline
        ed.delete_backward
        ed.text.should eq("alpha\nbeta")
        ed.line_ids.should eq(["id0", "id1"])
      end

      it "mints nothing for Enter then Backspace on an empty line" do
        ed = ided("alpha\n\nbeta")
        ed.move_to(Pos.new(1, 0))
        ed.insert_newline
        ed.delete_backward
        ed.text.should eq("alpha\n\nbeta")
        ed.line_ids.should eq(["id0", "id1", "id2"])
      end

      it "undoes Enter at column 0 back to the original ids" do
        ed = ided("alpha\nbeta")
        ed.move_to(Pos.new(0, 0))
        ed.insert_newline
        ed.undo
        ed.line_ids.should eq(["id0", "id1"])
      end

      it "keeps the lower line's id when Backspace removes an empty line above it" do
        ed = ided("alpha\n\nbeta")
        ed.move_to(Pos.new(2, 0))
        ed.delete_backward
        ed.text.should eq("alpha\nbeta")
        ed.line_ids.should eq(["id0", "id2"])
      end

      it "leaves the line below a cut its own id, not the cut line's" do
        ed = ided("a\nb\nc\nd")
        ed.move_to(Pos.new(1, 0))
        ed.move_to(Pos.new(2, 0), extending: true)
        ed.cut
        ed.text.should eq("a\nc\nd")
        ed.line_ids.should eq(["id0", "id2", "id3"])
      end

      it "brings a cut line's id to where it is pasted" do
        ed = ided("a\nb\nc\nd")
        ed.move_to(Pos.new(1, 0))
        ed.move_to(Pos.new(2, 0), extending: true)
        ed.cut
        ed.move_to(Pos.new(2, 0))
        ed.paste
        ed.text.should eq("a\nc\nb\nd")
        ed.line_ids.should eq(["id0", "id2", "id1", "id3"])
      end

      it "brings every id of a cut block of whole lines" do
        ed = ided("a\nb\nc\nd\ne")
        ed.move_to(Pos.new(0, 0))
        ed.move_to(Pos.new(2, 0), extending: true)
        ed.cut
        ed.move_to(Pos.new(2, 0))
        ed.paste
        ed.text.should eq("c\nd\na\nb\ne")
        ed.line_ids.should eq(["id2", "id3", "id0", "id1", "id4"])
      end

      it "brings only the lower ids of lines cut with no newline after them" do
        # Cutting `b` and `c` to the end of `c`, with no newline, leaves
        # an empty line where they were, and that line keeps `b`'s id:
        # no text survives to say otherwise, and select-all and paste
        # needs the upper id kept. So `c`'s id moves and `b`'s does not.
        # Cutting whole lines with their newline (the cases above) moves
        # every id.
        ed = ided("a\nb\nc")
        ed.move_to(Pos.new(1, 0))
        ed.move_to(Pos.new(2, 1), extending: true)
        ed.cut
        ed.text.should eq("a\n")
        ed.line_ids.should eq(["id0", "id1"])
        ed.move_to(Pos.new(0, 0))
        ed.insert_newline
        ed.move_to(Pos.new(0, 0))
        ed.paste
        ed.text.should eq("b\nc\na\n")
        ed.line_ids.should eq([nil, "id2", "id0", "id1"])
      end

      it "leaves a copied line's id on the original and gives the pasted copy none" do
        ed = ided("a\nb\nc\nd")
        ed.move_to(Pos.new(1, 0))
        ed.move_to(Pos.new(2, 0), extending: true)
        ed.copy
        ed.move_to(Pos.new(3, 0))
        ed.paste
        ed.text.should eq("a\nb\nc\nb\nd")
        ed.line_ids.should eq(["id0", "id1", "id2", nil, "id3"])
      end

      it "gives the id to the first paste only, never to two lines" do
        ed = ided("a\nb\nc")
        ed.move_to(Pos.new(1, 0))
        ed.move_to(Pos.new(2, 0), extending: true)
        ed.cut
        ed.move_to(Pos.new(0, 0))
        ed.paste
        ed.paste
        ed.text.should eq("b\nb\na\nc")
        ed.line_ids.compact.should eq(["id1", "id0", "id2"])
      end

      it "carries nothing once the clipboard holds something else" do
        ed = ided("a\nb\nc")
        ed.move_to(Pos.new(1, 0))
        ed.move_to(Pos.new(2, 0), extending: true)
        ed.cut
        RaylibWidgets::Clipboard.write("x\n")
        ed.move_to(Pos.new(0, 0))
        ed.paste
        ed.text.should eq("x\na\nc")
        ed.line_ids.should eq([nil, "id0", "id2"])
      end

      it "carries nothing into another editor" do
        ed = ided("a\nb\nc")
        ed.move_to(Pos.new(1, 0))
        ed.move_to(Pos.new(2, 0), extending: true)
        ed.cut
        other = RaylibWidgets::TextEditor.new("x", ["other0".as(String?)])
        other.move_to(Pos.new(0, 0))
        other.paste
        other.text.should eq("b\nx")
        other.line_ids.should eq([nil, "other0"])
      end

      it "undoes the paste and then the cut back to every original id" do
        ed = ided("a\nb\nc\nd")
        ed.move_to(Pos.new(1, 0))
        ed.move_to(Pos.new(2, 0), extending: true)
        ed.cut
        ed.move_to(Pos.new(2, 0))
        ed.paste
        ed.undo
        ed.line_ids.should eq(["id0", "id2", "id3"])
        ed.undo
        ed.text.should eq("a\nb\nc\nd")
        ed.line_ids.should eq(["id0", "id1", "id2", "id3"])
      end

      it "hands a cut over to a rebuilt editor on the same text" do
        ed = ided("a\nb\nc")
        ed.move_to(Pos.new(1, 0))
        ed.move_to(Pos.new(2, 0), extending: true)
        ed.cut
        rebuilt = RaylibWidgets::TextEditor.new(ed.text, ed.line_ids)
        rebuilt.adopt_cut(ed)
        rebuilt.move_to(Pos.new(0, 0))
        rebuilt.paste
        rebuilt.line_ids.should eq(["id1", "id0", "id2"])
      end
    end

    describe "the invariant, over a long session" do
      # The property everything above is a named case of: after every
      # single operation there is exactly one id slot per line, and the
      # editor has invented no id of its own.
      it "keeps one id slot per line through an arbitrary edit session" do
        ed = RaylibWidgets::TextEditor.new("alpha\nbeta\ngamma\ndelta")
        steps = [
          -> { ed.move_to(Pos.new(1, 2)) },
          -> { ed.insert_newline },
          -> { ed.insert_char('X') },
          -> { ed.add_cursor_at(Pos.new(3, 1)) },
          -> { ed.insert_char('Y') },
          -> { ed.insert_text("one\ntwo\nthree") },
          -> { ed.collapse_to_primary },
          -> { ed.move_to(Pos.new(0, 0)) },
          -> { ed.move_to(Pos.new(4, 2), extending: true) },
          -> { ed.delete_selection },
          -> { ed.delete_forward },
          -> { ed.delete_backward },
          -> { ed.move_to(Pos.new(0, 0)) },
          -> { ed.insert_newline },
          -> { ed.undo },
          -> { ed.undo },
          -> { ed.redo },
          -> { ed.move_to(Pos.new(0, 0)) },
          -> { ed.insert_text("p\nq\nr") },
          -> { ed.undo },
        ]
        steps.each_with_index do |step, i|
          step.call
          # `#line_ids` is the owner's only view, and an owner zipping it
          # against the lines is the thing that breaks if it drifts.
          ed.line_ids.size.should eq(ed.line_count), "drifted at step #{i}"
          ed.line_ids.all?(&.nil?).should be_true, "invented an id at step #{i}"
        end
      end

      it "keeps supplied ids attached to their own text through the same session" do
        # The same walk with real ids, checked against what an owner
        # actually cares about: the line an id names still holds the text
        # that line held, or the id is gone. Never a different line's.
        ed = ided("alpha\nbeta\ngamma\ndelta")
        ed.move_to(Pos.new(2, 2))
        ed.insert_newline   # gamma splits: ga / mma, id2 stays above
        ed.insert_char('Z') # types into the new lower half
        ed.line_ids.should eq(["id0", "id1", "id2", nil, "id3"])
        ed.line(2).should eq("ga")
        ed.move_to(Pos.new(1, 0))
        ed.delete_backward # joins beta up into alpha; id1 goes
        ed.text.should eq("alphabeta\nga\nZmma\ndelta")
        ed.line_ids.should eq(["id0", "id2", nil, "id3"])
      end
    end

    # --- ticket #99: select all, and the word under the caret ---------
    describe "#select_all" do
      it "selects the whole buffer, anchor at the start and caret at the end" do
        ed = RaylibWidgets::TextEditor.new("alpha\nbeta\ngamma")
        ed.select_all
        ed.selected_text.should eq("alpha\nbeta\ngamma")
        from, to = ed.selection_range.not_nil!
        from.should eq(Pos.new(0, 0))
        to.should eq(Pos.new(2, 5))
      end

      it "collapses several carets to one" do
        # Not tidiness: "select all" names a single range, and three
        # carets each holding a copy of it would edit at three places
        # inside one selection on the very next keystroke.
        ed = RaylibWidgets::TextEditor.new("alpha\nbeta")
        ed.add_cursor_at(Pos.new(1, 0))
        ed.cursors.size.should eq(2)
        ed.select_all
        ed.cursors.size.should eq(1)
      end

      it "leaves the caret where Shift+Left can shrink the selection" do
        ed = RaylibWidgets::TextEditor.new("alpha")
        ed.select_all
        ed.move_left(extending: true)
        ed.selected_text.should eq("alph")
      end

      it "selects nothing in an empty buffer" do
        # A zero-width range at {0,0} would make `#selecting?` true with
        # nothing selected, and every consumer would have to know.
        ed = RaylibWidgets::TextEditor.new("")
        ed.select_all
        ed.selection_range.should be_nil
        ed.selecting?.should be_false
      end

      it "selects a one-line buffer including its last character" do
        ed = RaylibWidgets::TextEditor.new("hi")
        ed.select_all
        ed.selected_text.should eq("hi")
      end
    end

    describe "#select_word_at_primary" do
      it "selects the word the caret is inside" do
        ed = RaylibWidgets::TextEditor.new("alpha beta gamma")
        ed.move_to(Pos.new(0, 8))
        ed.select_word_at_primary
        ed.selected_text.should eq("beta")
      end

      it "selects the word the caret is resting just past" do
        # Where a double-click leaves the caret, and the reason the scan
        # expands in both directions.
        ed = RaylibWidgets::TextEditor.new("alpha beta gamma")
        ed.move_to(Pos.new(0, 10))
        ed.select_word_at_primary
        ed.selected_text.should eq("beta")
      end

      it "selects nothing between two words" do
        ed = RaylibWidgets::TextEditor.new("alpha  beta")
        ed.move_to(Pos.new(0, 6))
        ed.select_word_at_primary
        ed.selection_range.should be_nil
      end
    end

    # Tab and Shift+Tab over a selection (burl #187). The key that
    # reaches these is `App#update_edit_body`'s and is unreachable from
    # any harness, so what is asserted here is everything except the
    # chord: which lines move, by how much, where the selection lands,
    # and that the whole sweep is one undo step.
    describe "#indent_lines / #outdent_lines" do
      it "indents every line a selection touches, once each" do
        ed = RaylibWidgets::TextEditor.new("one\ntwo\nthree")
        ed.move_to(Pos.new(0, 1))
        ed.move_to(Pos.new(2, 2), extending: true)
        ed.indent_lines("  ").should eq([{0, 2}, {1, 2}, {2, 2}])
        ed.text.should eq("  one\n  two\n  three")
      end

      it "leaves out a last row the selection only reaches the start of" do
        # `App#reflow_body!`'s convention: a selection ending at column
        # 0 stopped short of that line rather than entering it.
        ed = RaylibWidgets::TextEditor.new("one\ntwo\nthree")
        ed.move_to(Pos.new(0, 0))
        ed.move_to(Pos.new(2, 0), extending: true)
        ed.indent_lines("    ")
        ed.text.should eq("    one\n    two\nthree")
      end

      it "indents the caret's own line when nothing is selected" do
        ed = RaylibWidgets::TextEditor.new("one\ntwo")
        ed.move_to(Pos.new(1, 3))
        ed.indent_lines("  ").should eq([{1, 2}])
        ed.text.should eq("one\n  two")
      end

      it "indents a line two cursors share exactly once" do
        # The difference from `#edit_all`, which applies its edit at
        # every cursor: this one is per *line*.
        ed = RaylibWidgets::TextEditor.new("alpha beta")
        ed.move_to(Pos.new(0, 2))
        ed.add_cursor_at(Pos.new(0, 8))
        ed.indent_lines("  ").should eq([{0, 2}])
        ed.text.should eq("  alpha beta")
      end

      it "keeps the selection over the same text" do
        ed = RaylibWidgets::TextEditor.new("one\ntwo\nthree")
        ed.move_to(Pos.new(0, 1))
        ed.move_to(Pos.new(2, 3), extending: true)
        ed.indent_lines("    ")
        ed.selection_range.should eq({Pos.new(0, 5), Pos.new(2, 7)})
        ed.selected_text.should eq("ne\n    two\n    thr")
      end

      it "keeps a whole-line selection whole" do
        # Column 0 stays at column 0, so the indent it just added is
        # inside the highlight and a second Tab acts on the same lines.
        ed = RaylibWidgets::TextEditor.new("one\ntwo")
        ed.move_to(Pos.new(0, 0))
        ed.move_to(Pos.new(1, 3), extending: true)
        ed.indent_lines("  ")
        ed.selection_range.should eq({Pos.new(0, 0), Pos.new(1, 5)})
      end

      it "is one undo step for the whole selection" do
        # The ticket's first named failure: forty lines indented,
        # Ctrl+Z pressed forty times.
        ed = RaylibWidgets::TextEditor.new("one\ntwo\nthree\nfour")
        ed.select_all
        ed.indent_lines("    ")
        ed.undo
        ed.text.should eq("one\ntwo\nthree\nfour")
        ed.can_undo?.should be_false
      end

      it "returns the buffer and the selection to where they were" do
        # The round trip, which is the property worth a spec rather
        # than a screenshot.
        ed = RaylibWidgets::TextEditor.new("one\ntwo\nthree")
        ed.move_to(Pos.new(0, 1))
        ed.move_to(Pos.new(2, 3), extending: true)
        was = ed.selection_range
        ed.indent_lines("    ")
        ed.outdent_lines(4)
        ed.text.should eq("one\ntwo\nthree")
        ed.selection_range.should eq(was)
      end

      it "takes what leading whitespace there is when it is less than a full indent" do
        ed = RaylibWidgets::TextEditor.new("  one\n      two")
        ed.select_all
        ed.outdent_lines(4).should eq([{0, -2}, {1, -4}])
        ed.text.should eq("one\n  two")
      end

      it "leaves a line with no leading whitespace alone" do
        ed = RaylibWidgets::TextEditor.new("one\n    two")
        ed.select_all
        ed.outdent_lines(4).should eq([{1, -4}])
        ed.text.should eq("one\ntwo")
      end

      it "does nothing at all when no line has any indent to lose" do
        # No undo entry either: a Shift+Tab that changed nothing must
        # not cost the previous edit its place in the history.
        ed = RaylibWidgets::TextEditor.new("one\ntwo")
        ed.insert_char('!')
        ed.select_all
        ed.outdent_lines(4).should eq([] of {Int32, Int32})
        ed.text.should eq("!one\ntwo")
        ed.undo
        ed.text.should eq("one\ntwo")
      end

      it "takes a leading tab as one whole indent" do
        # Nothing here writes a tab into a buffer; a paste or an import
        # can, and Shift+Tab has to be able to get it back out.
        ed = RaylibWidgets::TextEditor.new("\tone")
        ed.outdent_lines(4).should eq([{0, -1}])
        ed.text.should eq("one")
      end

      it "clamps a caret standing inside the whitespace it removed" do
        ed = RaylibWidgets::TextEditor.new("    one")
        ed.move_to(Pos.new(0, 2))
        ed.outdent_lines(4)
        ed.cursor.should eq(Pos.new(0, 0))
      end

      it "skips an empty line rather than filling it with spaces" do
        # A run of trailing spaces on a blank line is invisible on
        # screen and permanent in the file.
        ed = RaylibWidgets::TextEditor.new("one\n\ntwo")
        ed.select_all
        ed.indent_lines("  ").should eq([{0, 2}, {2, 2}])
        ed.text.should eq("  one\n\n  two")
      end

      it "indents a whitespace-only line, which is not an empty one" do
        ed = RaylibWidgets::TextEditor.new("one\n \ntwo")
        ed.select_all
        ed.indent_lines("  ").map(&.[0]).should eq([0, 1, 2])
      end

      it "does nothing for a selection of nothing but blank lines" do
        ed = RaylibWidgets::TextEditor.new("\n\n")
        ed.select_all
        ed.indent_lines("    ").should eq([] of {Int32, Int32})
        ed.can_undo?.should be_false
      end

      it "indents nothing for an empty indent string" do
        ed = RaylibWidgets::TextEditor.new("one")
        ed.indent_lines("").should eq([] of {Int32, Int32})
        ed.text.should eq("one")
      end
    end
  end

  describe "#replace_lines" do
    # Plan 308: a `{single}` answer writes two rows and is one gesture,
    # so it is one entry. `#can_undo?` false after one undo is "the stack
    # held exactly one", as in `#replace_line`'s examples below.
    it "writes several rows as one undo entry, and one undo restores them all" do
      ed = RaylibWidgets::TextEditor.new("## Q {single}\n\n- [x] A\n- [ ] B")
      ed.replace_lines([{2, "- [ ] A"}, {3, "- [x] B"}]).should be_true
      ed.text.should eq("## Q {single}\n\n- [ ] A\n- [x] B")
      ed.undo
      ed.text.should eq("## Q {single}\n\n- [x] A\n- [ ] B")
      ed.can_undo?.should be_false
    end

    it "keeps each row's identity" do
      ed = ided("alpha\nbeta\ngamma")
      ed.replace_lines([{0, "ALPHA"}, {2, "GAMMA"}])
      ed.line_ids.should eq(["id0", "id1", "id2"])
    end

    it "refuses the whole write when any row is out of range or carries a newline" do
      ed = RaylibWidgets::TextEditor.new("alpha\nbeta")
      ed.replace_lines([{0, "ALPHA"}, {7, "nowhere"}]).should be_false
      ed.replace_lines([{0, "ALPHA"}, {1, "two\nlines"}]).should be_false
      ed.text.should eq("alpha\nbeta")
      ed.can_undo?.should be_false
    end

    it "skips rows already saying their text, and pushes nothing when none change" do
      ed = RaylibWidgets::TextEditor.new("alpha\nbeta")
      ed.replace_lines([{0, "alpha"}, {1, "beta"}]).should be_false
      ed.can_undo?.should be_false
      ed.replace_lines([{0, "alpha"}, {1, "BETA"}]).should be_true
      ed.cursor.should eq(Pos.new(1, 4))
    end
  end

  describe "#move_line" do
    # Plan 1009, TABLE-DRAG: a dragged table row is one line moved, with
    # its identity, as one undo entry.
    it "moves a line up, keeping every line's identity, as one undo entry" do
      ed = ided("alpha\nbeta\ngamma\ndelta")
      ed.move_line(2, 0).should be_true
      ed.text.should eq("gamma\nalpha\nbeta\ndelta")
      ed.line_ids.should eq(["id2", "id0", "id1", "id3"])
      ed.cursor.should eq(Pos.new(0, 5))
      ed.undo
      ed.text.should eq("alpha\nbeta\ngamma\ndelta")
      ed.line_ids.should eq(["id0", "id1", "id2", "id3"])
      ed.can_undo?.should be_false
    end

    it "moves a line down to the index it ends at" do
      ed = ided("alpha\nbeta\ngamma\ndelta")
      ed.move_line(0, 2).should be_true
      ed.text.should eq("beta\ngamma\nalpha\ndelta")
      ed.line_ids.should eq(["id1", "id2", "id0", "id3"])
    end

    it "refuses an index out of range, or a move to where the line already is" do
      ed = RaylibWidgets::TextEditor.new("alpha\nbeta")
      ed.move_line(0, 0).should be_false
      ed.move_line(0, 2).should be_false
      ed.move_line(-1, 0).should be_false
      ed.text.should eq("alpha\nbeta")
      ed.can_undo?.should be_false
    end
  end

  describe "#move_lines" do
    # Plan 1009, BOARD-VIEW: a card reordered in its column is its line and
    # its subtasks' lines moved together, with their identities, as one
    # undo entry.
    it "moves a block up, keeping every line's identity, as one undo entry" do
      ed = ided("alpha\nbeta\ngamma\ndelta")
      ed.move_lines(2, 2, 0).should be_true
      ed.text.should eq("gamma\ndelta\nalpha\nbeta")
      ed.line_ids.should eq(["id2", "id3", "id0", "id1"])
      ed.cursor.should eq(Pos.new(0, 5))
      ed.undo
      ed.text.should eq("alpha\nbeta\ngamma\ndelta")
      ed.line_ids.should eq(["id0", "id1", "id2", "id3"])
      ed.can_undo?.should be_false
    end

    it "moves a block down to the index its first line ends at" do
      ed = ided("alpha\nbeta\ngamma\ndelta")
      ed.move_lines(0, 2, 1).should be_true
      ed.text.should eq("gamma\nalpha\nbeta\ndelta")
      ed.line_ids.should eq(["id2", "id0", "id1", "id3"])
    end

    it "refuses a block or a place out of range, an empty block, or no move" do
      ed = RaylibWidgets::TextEditor.new("alpha\nbeta\ngamma")
      ed.move_lines(0, 2, 0).should be_false
      ed.move_lines(0, 2, 2).should be_false
      ed.move_lines(2, 2, 0).should be_false
      ed.move_lines(0, 0, 1).should be_false
      ed.move_lines(-1, 1, 0).should be_false
      ed.text.should eq("alpha\nbeta\ngamma")
      ed.can_undo?.should be_false
    end
  end

  describe "#rewrite_and_move_lines" do
    # Plan 1009, BOARD-VIEW (Paul, review 1098 item 1): a card dropped in
    # another column has its pair rewritten and its lines moved under the
    # pointer, as one gesture and so one undo entry.
    it "rewrites a row and moves the block, keeping every id, as one undo entry" do
      ed = ided("alpha\nbeta col:A\n  sub\ngamma\ndelta")
      ed.rewrite_and_move_lines([{1, "beta col:B"}], 1, 2, 3).should be_true
      ed.text.should eq("alpha\ngamma\ndelta\nbeta col:B\n  sub")
      ed.line_ids.should eq(["id0", "id3", "id4", "id1", "id2"])
      ed.cursor.should eq(Pos.new(3, 10))
      ed.undo
      ed.text.should eq("alpha\nbeta col:A\n  sub\ngamma\ndelta")
      ed.line_ids.should eq(["id0", "id1", "id2", "id3", "id4"])
      ed.can_undo?.should be_false
    end

    it "writes the rows when the block is already where it goes" do
      ed = ided("alpha\nbeta col:A\ngamma")
      ed.rewrite_and_move_lines([{1, "beta col:B"}], 1, 1, 1).should be_true
      ed.text.should eq("alpha\nbeta col:B\ngamma")
      ed.line_ids.should eq(["id0", "id1", "id2"])
    end

    it "refuses a bad row, a bad block, or nothing to do, writing and pushing nothing" do
      ed = RaylibWidgets::TextEditor.new("alpha\nbeta\ngamma")
      ed.rewrite_and_move_lines([{3, "x"}], 0, 1, 1).should be_false
      ed.rewrite_and_move_lines([{0, "a\nb"}], 0, 1, 1).should be_false
      ed.rewrite_and_move_lines([{0, "x"}], 2, 2, 0).should be_false
      ed.rewrite_and_move_lines([{0, "x"}], 0, 1, 3).should be_false
      ed.rewrite_and_move_lines([{0, "alpha"}], 1, 1, 1).should be_false
      ed.text.should eq("alpha\nbeta\ngamma")
      ed.can_undo?.should be_false
    end
  end

  describe "#move_lines_and_insert" do
    # Plan 1009, BOARD-HEADINGS-DRAG (REVIEW 1100 item 4): a card dropped on
    # a headings board's "+" target moves its lines and writes the new
    # lane's heading over them, as one gesture and so one undo entry.
    it "moves the block, writes the new line above it, and keeps every moved id, as one undo entry" do
      ed = ided("alpha\nbeta\n  sub\ngamma\ndelta")
      ed.move_lines_and_insert(1, 2, 3, "### New").should be_true
      ed.text.should eq("alpha\ngamma\ndelta\n### New\nbeta\n  sub")
      ed.line_ids.should eq(["id0", "id3", "id4", nil, "id1", "id2"])
      ed.cursor.should eq(Pos.new(4, 4))
      ed.undo
      ed.text.should eq("alpha\nbeta\n  sub\ngamma\ndelta")
      ed.line_ids.should eq(["id0", "id1", "id2", "id3", "id4"])
      ed.can_undo?.should be_false
    end

    it "writes the line when the block is already where it goes" do
      ed = ided("alpha\nbeta")
      ed.move_lines_and_insert(1, 1, 1, "### New").should be_true
      ed.text.should eq("alpha\n### New\nbeta")
      ed.line_ids.should eq(["id0", nil, "id1"])
    end

    it "refuses a bad block or a line with a newline, writing and pushing nothing" do
      ed = RaylibWidgets::TextEditor.new("alpha\nbeta\ngamma")
      ed.move_lines_and_insert(2, 2, 0, "x").should be_false
      ed.move_lines_and_insert(0, 1, 3, "x").should be_false
      ed.move_lines_and_insert(0, 1, 1, "a\nb").should be_false
      ed.text.should eq("alpha\nbeta\ngamma")
      ed.can_undo?.should be_false
    end
  end

  describe "#add_line" do
    # Plan 1009: a table's `[ + row ]` is one line and one undo entry.
    it "inserts one line as one undo entry, and one undo takes it away" do
      ed = RaylibWidgets::TextEditor.new("| a |\n| --- |\n| 1 |\nafter")
      ed.add_line(3, "|  |").should be_true
      ed.text.should eq("| a |\n| --- |\n| 1 |\n|  |\nafter")
      ed.cursor.should eq(Pos.new(3, 4))
      ed.undo
      ed.text.should eq("| a |\n| --- |\n| 1 |\nafter")
      ed.can_undo?.should be_false
    end

    it "keeps every other line's identity, and gives the new one none" do
      ed = ided("alpha\nbeta")
      ed.add_line(1, "new")
      ed.line_ids.should eq(["id0", nil, "id1"])
    end

    it "appends at the line count" do
      ed = RaylibWidgets::TextEditor.new("alpha")
      ed.add_line(1, "beta").should be_true
      ed.text.should eq("alpha\nbeta")
    end

    it "refuses a row out of range or a newline, and pushes nothing" do
      ed = RaylibWidgets::TextEditor.new("alpha")
      ed.add_line(2, "x").should be_false
      ed.add_line(-1, "x").should be_false
      ed.add_line(0, "two\nlines").should be_false
      ed.text.should eq("alpha")
      ed.can_undo?.should be_false
    end
  end

  describe "#reshape_lines" do
    # Burl plan 430, RL8: a recipe fix rewrites one line and adds a
    # clause after another, and one undo takes the whole fix back.
    it "rewrites and adds lines as one undo entry, and one undo takes it back" do
      ed = ided("Verb: File\n   File task\n  File others\nVerb: Log")
      ed.reshape_lines([{0, "Verb: File"}, {1, "  File task"}, {2, "  File others"}, {nil, ""}, {nil, "Verb: Empty"}, {3, "Verb: Log"}] of {Int32?, String}).should be_true
      ed.text.should eq("Verb: File\n  File task\n  File others\n\nVerb: Empty\nVerb: Log")
      ed.line_ids.should eq(["id0", "id1", "id2", nil, nil, "id3"])
      ed.cursor.should eq(Pos.new(4, 11))
      ed.undo
      ed.text.should eq("Verb: File\n   File task\n  File others\nVerb: Log")
      ed.line_ids.should eq(["id0", "id1", "id2", "id3"])
      ed.can_undo?.should be_false
    end

    it "removes a row no line names, keeping the others' ids" do
      ed = ided("alpha\nnew\nbeta")
      ed.reshape_lines([{0, "alpha"}, {2, "beta"}] of {Int32?, String}).should be_true
      ed.text.should eq("alpha\nbeta")
      ed.line_ids.should eq(["id0", "id2"])
    end

    it "refuses rows out of order or range, a newline, no lines, or no change, and pushes nothing" do
      ed = RaylibWidgets::TextEditor.new("alpha\nbeta")
      ed.reshape_lines([{1, "beta"}, {0, "alpha"}] of {Int32?, String}).should be_false
      ed.reshape_lines([{0, "alpha"}, {2, "x"}] of {Int32?, String}).should be_false
      ed.reshape_lines([{0, "two\nlines"}] of {Int32?, String}).should be_false
      ed.reshape_lines([] of {Int32?, String}).should be_false
      ed.reshape_lines([{0, "alpha"}, {1, "beta"}] of {Int32?, String}).should be_false
      ed.text.should eq("alpha\nbeta")
      ed.can_undo?.should be_false
    end
  end

  describe "#remove_line" do
    # Plan 1009, TABLE-TOTALS: the last total turned off removes the
    # table's totals comment, one line and one undo entry.
    it "removes one line as one undo entry, and one undo puts it back" do
      ed = RaylibWidgets::TextEditor.new("| a |\n| --- |\n| 1 |\n<!-- totals: a sum -->\nafter")
      ed.remove_line(3).should be_true
      ed.text.should eq("| a |\n| --- |\n| 1 |\nafter")
      ed.cursor.should eq(Pos.new(3, 0))
      ed.undo
      ed.text.should eq("| a |\n| --- |\n| 1 |\n<!-- totals: a sum -->\nafter")
      ed.can_undo?.should be_false
    end

    it "keeps every other line's identity" do
      ed = ided("alpha\nbeta\ngamma")
      ed.remove_line(1)
      ed.line_ids.should eq(["id0", "id2"])
    end

    it "removes the last line, leaving the caret at the end of the one above" do
      ed = RaylibWidgets::TextEditor.new("alpha\nbeta")
      ed.remove_line(1).should be_true
      ed.text.should eq("alpha")
      ed.cursor.should eq(Pos.new(0, 5))
    end

    it "refuses a row out of range or the only line, and pushes nothing" do
      ed = RaylibWidgets::TextEditor.new("alpha")
      ed.remove_line(1).should be_false
      ed.remove_line(-1).should be_false
      ed.remove_line(0).should be_false
      ed.text.should eq("alpha")
      ed.can_undo?.should be_false
    end

    it "rewrites rows numbered before the removal in the same undo entry" do
      ed = ided("| Hours |\n| --- |\n| 3 |\n<!-- totals: Hours sum -->\nafter")
      ed.remove_line(3, [{0, "| Hrs; spent |"}]).should be_true
      ed.text.should eq("| Hrs; spent |\n| --- |\n| 3 |\nafter")
      ed.line_ids.should eq(["id0", "id1", "id2", "id4"])
      ed.undo
      ed.text.should eq("| Hours |\n| --- |\n| 3 |\n<!-- totals: Hours sum -->\nafter")
      ed.can_undo?.should be_false
    end

    it "refuses a rewrite of the removed row, out of range, or with a newline, and writes nothing" do
      ed = RaylibWidgets::TextEditor.new("alpha\nbeta\ngamma")
      ed.remove_line(1, [{1, "x"}]).should be_false
      ed.remove_line(1, [{3, "x"}]).should be_false
      ed.remove_line(1, [{0, "two\nlines"}]).should be_false
      ed.text.should eq("alpha\nbeta\ngamma")
      ed.can_undo?.should be_false
    end
  end

  describe "#rewrite_line" do
    # Plan 430, RL9a: a rewrite the person did not make -- burl pinning a
    # recipe's table name to its heading as the body is saved, hidden as a
    # link's id is -- is no undo step, so their next undo undoes what they
    # typed, and the redo stack is kept.
    it "rewrites a row with no undo step of its own, so one undo undoes the typing before it" do
      ed = RaylibWidgets::TextEditor.new("alpha\nbeta")
      ed.move_to(RaylibWidgets::TextEditor::Pos.new(1, 4))
      ed.insert_text("!")
      ed.rewrite_line(1, "beta!::pinned").should be_true
      ed.text.should eq "alpha\nbeta!::pinned"
      ed.undo
      ed.text.should eq "alpha\nbeta"
      ed.can_undo?.should be_false
    end

    it "leaves a row as it is, and says so, for the same text or a newline" do
      ed = RaylibWidgets::TextEditor.new("alpha")
      ed.rewrite_line(0, "alpha").should be_false
      ed.rewrite_line(0, "a\nb").should be_false
      ed.rewrite_line(3, "x").should be_false
      ed.text.should eq "alpha"
    end
  end

  describe "#replace_line" do
    # Ticket #79. The loop this replaces -- `move_to`, N `delete_backward`,
    # `insert_text` -- is TWO undo entries, and the first undo lands on the
    # row with its whole line gone. These examples are the depth, not the
    # text: asserting only that one undo restores the line passes on a
    # build that coalesces for an unrelated reason, which is what the
    # acceptance criterion asks to rule out.
    #
    # `#can_undo?` is the depth instrument and it is already public, so
    # nothing here widens the API in order to measure it. From a fresh
    # editor: true after the replace, and FALSE after one undo, is "the
    # stack held exactly one entry".
    it "79: replaces a row in exactly one undo entry, and one undo restores it" do
      ed = RaylibWidgets::TextEditor.new("alpha\nbeta\ngamma")
      ed.can_undo?.should be_false

      ed.replace_line(1, "beta rewritten").should be_true
      ed.text.should eq("alpha\nbeta rewritten\ngamma")
      ed.can_undo?.should be_true

      ed.undo
      ed.text.should eq("alpha\nbeta\ngamma")
      # The depth assertion. On the old loop this is `true` -- a second
      # entry is still there and a second undo would land on "alpha\n\ngamma".
      ed.can_undo?.should be_false
    end

    # Both grammars, per the criterion, by the two line SHAPES they
    # produce rather than by driving the app: `#replace_body_row!` is the
    # single funnel and both `app_todotxt.cr` and `app_markdown_tasks.cr`
    # reach this through it. A todo.txt tick makes the line LONGER (an
    # `x ` and a completion date go on the front); a markdown tick is the
    # SAME length (one character in the checkbox cell). Length is the axis
    # that could plausibly separate them here, so it is the axis varied.
    it "79: one entry whether the replacement is longer or the same length" do
      todo = RaylibWidgets::TextEditor.new("(A) Pay rent +Home")
      todo.replace_line(0, "x 2026-09-13 (A) Pay rent +Home").should be_true
      todo.can_undo?.should be_true
      todo.undo
      todo.text.should eq("(A) Pay rent +Home")
      todo.can_undo?.should be_false

      markdown = RaylibWidgets::TextEditor.new("- [ ] Ship the drawer")
      markdown.replace_line(0, "- [x] Ship the drawer").should be_true
      markdown.undo
      markdown.text.should eq("- [ ] Ship the drawer")
      markdown.can_undo?.should be_false
    end

    # The row is rewritten in place and never destroyed, which is what
    # keeps `BodyBlocks`' per-block flush pointed at the block it knew --
    # the property that makes this safe to use from a task toggle at all.
    it "79: keeps the line's identity, because the row is written rather than remade" do
      ed = ided("alpha\nbeta\ngamma")
      ed.replace_line(1, "beta rewritten")
      ed.line_ids.should eq(["id0", "id1", "id2"])
    end

    # Nothing pushed when nothing changed: a caller can tell, and an undo
    # stack does not grow an entry that would undo to the state it is
    # already in. `#indent_lines` answers the same way for the same reason.
    it "79: refuses a row that is out of range or already says this, pushing nothing" do
      ed = RaylibWidgets::TextEditor.new("alpha\nbeta")
      ed.replace_line(1, "beta").should be_false
      ed.replace_line(7, "nowhere").should be_false
      ed.replace_line(-1, "nowhere").should be_false
      ed.can_undo?.should be_false
      ed.text.should eq("alpha\nbeta")
    end

    # A deletion on either side of a replace keeps its own entry, so
    # three gestures are three entries.
    #
    # **This example is named for what it measures, after two goes at
    # naming it for something else.** It was first "does not coalesce
    # into an unrelated preceding deletion", with the delete only
    # *before* the replace -- which cannot see coalescing at all, since
    # that is observable from the next `#delete_backward`. Adding a
    # delete after fixed the shape and not the name: mutating
    # `@last_action = nil` out of `#replace_line` left this green,
    # because `#move_to` clears it first through `#set_cursor`. The
    # clear was never this method's, and the claimed second path never
    # existed.
    #
    # What is left is true and worth pinning: the entries either side
    # survive, which is what makes an undo after a task toggle land on
    # the toggle rather than on somebody's earlier typing. It reds under
    # the loop mutation, for the push.
    it "79: a deletion either side of a replace keeps its own entry" do
      ed = RaylibWidgets::TextEditor.new("alpha\nbeta")
      ed.move_to(Pos.new(0, 5))
      ed.delete_backward
      ed.text.should eq("alph\nbeta")

      ed.replace_line(1, "beta rewritten").should be_true

      ed.move_to(Pos.new(0, 4))
      ed.delete_backward
      ed.text.should eq("alp\nbeta rewritten")

      # Three gestures, three entries. The first undo is the one that
      # separates them: without the clear it lands on "alph\nbeta",
      # because the second delete joined the first and took the replace's
      # entry with it.
      ed.undo
      ed.text.should eq("alph\nbeta rewritten")
      ed.undo
      ed.text.should eq("alph\nbeta")
      ed.undo
      ed.text.should eq("alpha\nbeta")
      ed.can_undo?.should be_false
    end

    # The omission rather than the reads (#79's cold read): `#write_line`
    # assigns the slot and does not split on newlines, where
    # `#insert_text` does. A replacement carrying one would leave `#text`
    # reporting a line `@lines` does not have.
    it "79: refuses a replacement carrying a newline rather than corrupting the slot" do
      ed = RaylibWidgets::TextEditor.new("alpha\nbeta")
      ed.replace_line(0, "one\ntwo").should be_false
      ed.text.should eq("alpha\nbeta")
      ed.text.split('\n').size.should eq(2)
      ed.can_undo?.should be_false
    end

    # `#move_to` collapses every cursor to one and clears the selection.
    # That is what the loop did too -- but it was visible at the call
    # site and is now behind a primitive, and behaviour that moves into a
    # primitive stops being obvious without changing.
    it "79: collapses multiple cursors and clears a selection, as the loop did" do
      ed = RaylibWidgets::TextEditor.new("alpha\nbeta\ngamma")
      ed.move_to(Pos.new(0, 0))
      ed.add_cursor_at(Pos.new(2, 0))
      ed.cursors.size.should eq(2)

      ed.replace_line(1, "beta rewritten").should be_true
      ed.cursors.size.should eq(1)
      ed.cursor.should eq(Pos.new(1, "beta rewritten".size))
      ed.cursors.first.anchor.should be_nil
    end
  end
end
