require "./spec_helper"

private alias Pos = RaylibWidgets::TextEditor::Pos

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
      ed.move_end
      ed.cursor.should eq(Pos.new(0, 5))
      ed.move_home
      ed.cursor.should eq(Pos.new(0, 0))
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
      ed.move_end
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

  describe "clipboard" do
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
      ed.move_home
      ed.paste
      ed.text.should eq("worldhello ")
    end
  end
end
