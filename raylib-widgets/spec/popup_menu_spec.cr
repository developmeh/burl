require "./spec_helper"
require "../src/raylib-widgets/popup_menu"

private alias Entry = RaylibWidgets::PopupMenu::Entry

describe RaylibWidgets::PopupMenu do
  it "starts closed with no entries" do
    m = RaylibWidgets::PopupMenu.new
    m.open?.should be_false
    m.entries.should be_empty
  end

  it "carries an optional chord and leaves it nil when none is given" do
    Entry.new("Save", "save").chord.should be_nil
    Entry.new("Save", "save", chord: "Ctrl+S").chord.should eq("Ctrl+S")
    # A chord changes nothing about hit testing: the row is still the row.
    m = RaylibWidgets::PopupMenu.new(row_height: 20, width: 100)
    m.open_at(0, 0, [Entry.new("Save", "save", chord: "Ctrl+S")])
    m.click(5, 5).should eq("save")
  end

  it "opens at a position with the given entries" do
    m = RaylibWidgets::PopupMenu.new(row_height: 20, width: 100)
    entries = [Entry.new("Rename", "rename"), Entry.new("Delete", "delete")]
    m.open_at(50, 60, entries)
    m.open?.should be_true
    m.entries.should eq(entries)
    m.menu_bounds.should eq(RaylibWidgets::PopupMenu::Bounds.new(50, 60, 100, 40))
  end

  it "stacks entry bounds vertically by row_height" do
    m = RaylibWidgets::PopupMenu.new(row_height: 20, width: 100)
    m.open_at(50, 60, [Entry.new("A", "a"), Entry.new("B", "b"), Entry.new("C", "c")])
    m.bounds_for(0).should eq(RaylibWidgets::PopupMenu::Bounds.new(50, 60, 100, 20))
    m.bounds_for(1).should eq(RaylibWidgets::PopupMenu::Bounds.new(50, 80, 100, 20))
    m.bounds_for(2).should eq(RaylibWidgets::PopupMenu::Bounds.new(50, 100, 100, 20))
  end

  it "index_at finds which entry a point falls in" do
    m = RaylibWidgets::PopupMenu.new(row_height: 20, width: 100)
    m.open_at(50, 60, [Entry.new("A", "a"), Entry.new("B", "b")])
    m.index_at(75, 65).should eq(0)   # inside row 0 (y 60..80)
    m.index_at(75, 85).should eq(1)   # inside row 1 (y 80..100)
    m.index_at(75, 200).should be_nil # below every entry
    m.index_at(10, 65).should be_nil  # left of the menu entirely
  end

  it "index_at is always nil while closed" do
    m = RaylibWidgets::PopupMenu.new
    m.index_at(0, 0).should be_nil
  end

  it "click resolves to the clicked entry's action and closes the menu" do
    m = RaylibWidgets::PopupMenu.new(row_height: 20, width: 100)
    m.open_at(50, 60, [Entry.new("Rename", "rename"), Entry.new("Delete", "delete")])
    action = m.click(75, 85) # row 1
    action.should eq("delete")
    m.open?.should be_false
  end

  it "click-away returns nil and still closes the menu (dismiss)" do
    m = RaylibWidgets::PopupMenu.new(row_height: 20, width: 100)
    m.open_at(50, 60, [Entry.new("Rename", "rename")])
    action = m.click(500, 500)
    action.should be_nil
    m.open?.should be_false
  end

  it "heading entries are not clickable and carry no action" do
    heading = Entry.heading("Format:")
    heading.label.should eq("Format:")
    heading.clickable.should be_false
    heading.action.should eq("")
    # Every other entry is clickable without saying so, which is what
    # keeps existing call sites unchanged.
    Entry.new("Rename", "rename").clickable.should be_true
  end

  it "a heading still occupies a row, so the entries under it stay in place" do
    m = RaylibWidgets::PopupMenu.new(row_height: 20, width: 100)
    m.open_at(50, 60, [Entry.new("Delete", "delete"), Entry.heading("Format:"), Entry.new("plain", "plain")])
    m.bounds_for(1).should eq(RaylibWidgets::PopupMenu::Bounds.new(50, 80, 100, 20))
    m.bounds_for(2).should eq(RaylibWidgets::PopupMenu::Bounds.new(50, 100, 100, 20))
    # Sized to every row, clickable or not -- a menu whose box stopped
    # short of its header would clip the rows below it.
    m.menu_bounds.should eq(RaylibWidgets::PopupMenu::Bounds.new(50, 60, 100, 60))
  end

  it "index_at skips a heading rather than reporting its index" do
    m = RaylibWidgets::PopupMenu.new(row_height: 20, width: 100)
    m.open_at(50, 60, [Entry.new("Delete", "delete"), Entry.heading("Format:"), Entry.new("plain", "plain")])
    m.index_at(75, 65).should eq(0)  # the verb above it
    m.index_at(75, 85).should be_nil # the header's own row
    m.index_at(75, 105).should eq(2) # the entry below it, still index 2
  end

  it "clicking a heading dismisses without producing an action" do
    m = RaylibWidgets::PopupMenu.new(row_height: 20, width: 100)
    m.open_at(50, 60, [Entry.new("Delete", "delete"), Entry.heading("Format:")])
    m.click(75, 85).should be_nil
    m.open?.should be_false
  end

  it "close clears entries so a stale menu can't be hit-tested by accident" do
    m = RaylibWidgets::PopupMenu.new(row_height: 20, width: 100)
    m.open_at(50, 60, [Entry.new("Rename", "rename")])
    m.close
    m.entries.should be_empty
    m.index_at(55, 65).should be_nil
  end

  it "reports its row height, so a consumer can size the menu before opening it" do
    # burl's settings panel slides itself up to fit the window and has to
    # count this menu in the height it slides by -- which it cannot ask
    # `menu_bounds` for, because the menu is not open yet at the position
    # it is trying to compute. Multiplying its own entry count by this is
    # what keeps "a row is 22px" from being written down on both sides.
    RaylibWidgets::PopupMenu.new.row_height.should eq(22)
    m = RaylibWidgets::PopupMenu.new(row_height: 20, width: 100)
    m.row_height.should eq(20)
    m.open_at(50, 60, [Entry.new("Rename", "rename"), Entry.new("Delete", "delete")])
    m.menu_bounds.h.should eq(2 * m.row_height)
  end

  # The keyboard highlight (plan 285 backlog, lane-menukeys): F10 opens
  # the File menu from the keyboard, and Down, Up and Return are how the
  # same keyboard picks a row.
  describe "the keyboard highlight" do
    it "opens with no row highlighted" do
      m = RaylibWidgets::PopupMenu.new
      m.open_at(0, 0, [Entry.new("A", "a"), Entry.new("B", "b")])
      m.highlighted.should be_nil
      m.highlighted_action.should be_nil
    end

    it "the first Down highlights the first row, and each Down the next" do
      m = RaylibWidgets::PopupMenu.new
      m.open_at(0, 0, [Entry.new("A", "a"), Entry.new("B", "b"), Entry.new("C", "c")])
      m.move_highlight(1)
      m.highlighted.should eq(0)
      m.move_highlight(1)
      m.highlighted.should eq(1)
      m.highlighted_action.should eq("b")
    end

    it "the first Up highlights the last row" do
      m = RaylibWidgets::PopupMenu.new
      m.open_at(0, 0, [Entry.new("A", "a"), Entry.new("B", "b"), Entry.new("C", "c")])
      m.move_highlight(-1)
      m.highlighted.should eq(2)
    end

    it "wraps at both ends" do
      m = RaylibWidgets::PopupMenu.new
      m.open_at(0, 0, [Entry.new("A", "a"), Entry.new("B", "b")])
      m.move_highlight(1)
      m.move_highlight(1)
      m.move_highlight(1) # past the last row
      m.highlighted.should eq(0)
      m.move_highlight(-1) # above the first row
      m.highlighted.should eq(1)
    end

    it "skips a heading in both directions, including across the wrap" do
      m = RaylibWidgets::PopupMenu.new
      m.open_at(0, 0, [Entry.heading("Format:"), Entry.new("plain", "plain"),
                       Entry.heading("Other:"), Entry.new("rich", "rich")])
      m.move_highlight(1)
      m.highlighted.should eq(1) # not the heading at 0
      m.move_highlight(1)
      m.highlighted.should eq(3) # not the heading at 2
      m.move_highlight(1)
      m.highlighted.should eq(1) # wrapped, and skipped 0 on the way
      m.move_highlight(-1)
      m.highlighted.should eq(3) # wrapped up, past the heading at 0
    end

    it "does nothing in a menu with no clickable row, or a closed one" do
      m = RaylibWidgets::PopupMenu.new
      m.open_at(0, 0, [Entry.heading("(no suggestions)")])
      m.move_highlight(1)
      m.highlighted.should be_nil
      m.close
      m.move_highlight(1)
      m.highlighted.should be_nil
    end

    it "clear_highlight drops the highlight and leaves the menu open" do
      m = RaylibWidgets::PopupMenu.new
      m.open_at(0, 0, [Entry.new("A", "a"), Entry.new("B", "b")])
      m.move_highlight(1)
      m.move_highlight(1)
      m.clear_highlight
      m.highlighted.should be_nil
      m.open?.should be_true
      m.move_highlight(1)
      m.highlighted_action.should eq("a")
    end

    it "re-opening, or closing, clears the highlight" do
      m = RaylibWidgets::PopupMenu.new
      m.open_at(0, 0, [Entry.new("A", "a"), Entry.new("B", "b")])
      m.move_highlight(1)
      m.open_at(0, 0, [Entry.new("C", "c")])
      m.highlighted.should be_nil
      m.move_highlight(1)
      m.close
      m.highlighted.should be_nil
    end

    it "a click after a highlight resolves to the CLICKED row" do
      m = RaylibWidgets::PopupMenu.new(row_height: 20, width: 100)
      m.open_at(50, 60, [Entry.new("A", "a"), Entry.new("B", "b"), Entry.new("C", "c")])
      m.move_highlight(1) # A
      m.index_at(75, 105).should eq(2)
      m.click(75, 105).should eq("c")
    end
  end

  describe "a row with a note" do
    it "carries an optional note and leaves it nil when none is given" do
      Entry.new("Save", "save").note.should be_nil
      Entry.new("Read", "read", note: "Two waits").note.should eq("Two waits")
      Entry.heading("Recent").note.should be_nil
    end

    it "keeps every bound and every row under the pointer of a menu without notes, at each row height" do
      [18, 20, 22, 40].each do |rh|
        [1, 2, 5, 17].each do |count|
          entries = Array.new(count) { |i| i == 1 ? Entry.heading("H") : Entry.new("R#{i}", "r#{i}") }
          m = RaylibWidgets::PopupMenu.new(row_height: rh, width: 100)
          m.open_at(50, 60, entries)
          m.menu_bounds.should eq(RaylibWidgets::PopupMenu::Bounds.new(50, 60, 100, count * rh))
          m.height_for(entries).should eq(count * rh)
          count.times do |i|
            m.bounds_for(i).should eq(RaylibWidgets::PopupMenu::Bounds.new(50, 60 + i * rh, 100, rh))
          end
          (57..(63 + count * rh)).each do |py|
            row = py < 60 || py >= 60 + count * rh ? nil : (py - 60) // rh
            row = nil if row == 1 # the heading
            m.index_at(75, py).should eq(row)
          end
        end
      end
    end

    it "is taller by the note's height, and the rows under it start where it ends" do
      m = RaylibWidgets::PopupMenu.new(row_height: 22, width: 100, note_height: 18)
      m.note_height.should eq(18)
      entries = [Entry.new("A", "a"), Entry.new("Read", "read", note: "Two wait"), Entry.new("C", "c"), Entry.new("D", "d")]
      m.open_at(50, 60, entries)
      m.bounds_for(0).should eq(RaylibWidgets::PopupMenu::Bounds.new(50, 60, 100, 22))
      m.bounds_for(1).should eq(RaylibWidgets::PopupMenu::Bounds.new(50, 82, 100, 40))
      m.bounds_for(2).should eq(RaylibWidgets::PopupMenu::Bounds.new(50, 122, 100, 22))
      m.bounds_for(3).should eq(RaylibWidgets::PopupMenu::Bounds.new(50, 144, 100, 22))
      m.menu_bounds.should eq(RaylibWidgets::PopupMenu::Bounds.new(50, 60, 100, 106))
      m.height_for(entries).should eq(106)
    end

    it "is picked by a press on either of its lines, and the rows around it are hit to the pixel" do
      m = RaylibWidgets::PopupMenu.new(row_height: 22, width: 100, note_height: 18)
      entries = [Entry.new("A", "a"), Entry.new("Read", "read", note: "Two wait"), Entry.new("C", "c")]
      m.open_at(50, 60, entries)
      m.index_at(75, 81).should eq(0)                         # the last pixel of the row above
      (82..121).each { |py| m.index_at(75, py).should eq(1) } # the label's line and the note's
      m.index_at(75, 122).should eq(2)                        # the first pixel of the row below
      m.index_at(75, 143).should eq(2)                        # and its last
      m.index_at(75, 144).should be_nil
      m.open_at(50, 60, entries)
      m.click(75, 90).should eq("read") # the label's line
      m.open_at(50, 60, entries)
      m.click(75, 115).should eq("read") # the note's line
      m.open_at(50, 60, entries)
      m.click(75, 125).should eq("c")
    end

    it "moves the highlight over a row with a note as over any other" do
      m = RaylibWidgets::PopupMenu.new(row_height: 22, width: 100)
      m.open_at(0, 0, [Entry.new("A", "a"), Entry.new("Read", "read", note: "Two wait"), Entry.new("C", "c")])
      m.move_highlight(1)
      m.move_highlight(1)
      m.highlighted_action.should eq("read")
      m.move_highlight(1)
      m.highlighted_action.should eq("c")
    end
  end
end
