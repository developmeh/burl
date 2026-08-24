require "./spec_helper"
require "../src/burl_ui/table_cell"

# #213, asserted where the ticket says it has to be: **on the source
# text**. "Click a cell, type, and the note's markdown is correct
# afterwards" is `TableCell.apply` returning a string, so nothing here
# looks at a render -- a render that is wrong in the same direction as
# the code that produced it agrees with itself perfectly.
#
# `App` is the other half and has raylib in it, so it has no spec of its
# own; every file under `ui/spec/` targets a raylib-free module and this
# one is no exception. What `app_table_cell.cr` adds on top is focus
# state, key polling and the flush, and the xdotool pass in #213's
# commit message is what covers those.
private alias TC = Burl::UI::TableCell

# Two tables, so the "nth table in the body" half of a cell's identity
# is exercised rather than assumed, with a paragraph between them so the
# second table's rows are nowhere near the first's line numbers.
#
# Table 0 rows: header (line 0), `Apple` (2), `Pear` (3).
# Table 1 rows: header (7), the ragged one (9), the marked-up one (10).
private FIXTURE = <<-MD
| Fruit | Colour |
| --- | --- |
| Apple | red |
| Pear | green |

Some prose between them.

| A | B | C |
| --- | --- | --- |
| 1 |
| **bold** | [[Getting started]] | x \\| y |
MD

describe Burl::UI::TableCell do
  describe ".ref" do
    it "numbers cells row-major within a table, header row first" do
      TC.ref(FIXTURE, 0).should eq TC::Ref.new(table: 0, row: 0, column: 0, line: 0)
      TC.ref(FIXTURE, 1).should eq TC::Ref.new(table: 0, row: 0, column: 1, line: 0)
      TC.ref(FIXTURE, 2).should eq TC::Ref.new(table: 0, row: 1, column: 0, line: 2)
      TC.ref(FIXTURE, 5).should eq TC::Ref.new(table: 0, row: 2, column: 1, line: 3)
    end

    it "carries on into the next table in document order" do
      # Six cells in table 0 (three rows of two), so ordinal 6 is the
      # first cell of table 1 -- and its line is 7, not 6: the delimiter
      # row is not in cmark's tree at all, which is the whole reason
      # `Markdown::Node#table_row_line` had to exist.
      TC.count(FIXTURE).should eq 6 + 9
      TC.ref(FIXTURE, 6).should eq TC::Ref.new(table: 1, row: 0, column: 0, line: 7)
      TC.ref(FIXTURE, 9).should eq TC::Ref.new(table: 1, row: 1, column: 0, line: 9)
      TC.ref(FIXTURE, 12).should eq TC::Ref.new(table: 1, row: 2, column: 0, line: 10)
    end

    it "is nil past the last cell and for a negative ordinal" do
      TC.ref(FIXTURE, 15).should be_nil
      TC.ref(FIXTURE, -1).should be_nil
    end

    it "counts a table nested in a list item, because one is drawn" do
      # `App#append_block` recurses, so a table inside a list item is a
      # real table on screen and has to be a real table to the ordinal
      # scheme -- otherwise every cell after it is numbered wrongly.
      nested = <<-MD
      - a list item

        | K | V |
        | --- | --- |
        | one | 1 |
      MD
      TC.count(nested).should eq 4
      TC.source(nested, 3).should eq "1"
    end
  end

  describe ".source" do
    it "hands back the markup and not what it renders as" do
      # The decision the ticket calls out: a focused cell shows its raw
      # source, so the caret is editing `**bold**` rather than the word
      # `bold` that is drawn in its place.
      TC.source(FIXTURE, 12).should eq "**bold**"
      TC.source(FIXTURE, 13).should eq "[[Getting started]]"
    end

    it "keeps an escaped pipe as the author wrote it" do
      TC.source(FIXTURE, 14).should eq %q(x \| y)
    end

    it "refuses a cell the render pads but the source does not have" do
      # `| 1 |` under a three-column header: cmark hands back three
      # cells and the file has one. Ordinals 10 and 11 exist on the grid
      # -- they are drawn, and the grid is what the ordinals count -- and
      # are not editable, because writing into one would mean appending
      # pipes, which is a structural edit and out of scope.
      TC.source(FIXTURE, 9).should eq "1"
      TC.source(FIXTURE, 10).should be_nil
      TC.source(FIXTURE, 11).should be_nil
    end
  end

  describe ".apply" do
    it "puts the typed text in the cell and leaves the note alone otherwise" do
      after = TC.apply(FIXTURE, 3, "yellow").not_nil!
      after.lines[2].should eq "| Apple | yellow |"
      # Every other line untouched, which is the half a render cannot
      # show: a rewrite that also disturbed the delimiter row would
      # still photograph as a table.
      after.lines.reject_at(2).should eq FIXTURE.lines.reject_at(2)
    end

    it "edits a header cell, which is a source row like any other" do
      TC.apply(FIXTURE, 1, "Shade").not_nil!.lines[0].should eq "| Fruit | Shade |"
    end

    it "escapes a pipe the person typed rather than breaking the row" do
      after = TC.apply(FIXTURE, 3, "red | green").not_nil!
      after.lines[2].should eq %q(| Apple | red \| green |)
      # ...and the row still has exactly two cells afterwards, which is
      # the thing the escape exists for.
      Burl::UI::TableSource.cell_count(after.lines[2]).should eq 2
      TC.source(after, 3).should eq %q(red \| green)
    end

    it "keeps a wikilink a wikilink" do
      after = TC.apply(FIXTURE, 13, "[[Second root note]]").not_nil!
      after.lines[10].should contain "| [[Second root note]] |"
      TC.source(after, 13).should eq "[[Second root note]]"
    end

    it "writes into a ragged row's one real cell without inventing the others" do
      after = TC.apply(FIXTURE, 9, "one").not_nil!
      after.lines[9].should eq "| one |"
      TC.apply(FIXTURE, 10, "two").should be_nil
    end

    it "does not disturb a source cell the render truncated away" do
      # A row with more cells than the header declared: cmark drops the
      # excess, so `4` is not on screen and is still in the file. It
      # stays there.
      over = "| A | B | C |\n| --- | --- | --- |\n| 1 | 2 | 3 | 4 |"
      TC.apply(over, 5, "x").not_nil!.lines[2].should eq "| 1 | 2 | x | 4 |"
    end

    it "is nil for an ordinal the body has no cell for" do
      TC.apply(FIXTURE, 99, "x").should be_nil
    end

    it "empties a cell rather than removing it" do
      after = TC.apply(FIXTURE, 3, "").not_nil!
      after.lines[2].should eq "| Apple |  |"
      Burl::UI::TableSource.cell_count(after.lines[2]).should eq 2
    end
  end

  describe ".step" do
    it "walks forward across a row end without leaving the table" do
      # The wrap the ticket asks for, and it is free: the numbering is
      # row-major, so the cell after the last of a row is the first of
      # the next.
      TC.step(FIXTURE, 1, 1, 512).should eq 2
      TC.step(FIXTURE, 2, -1, 512).should eq 1
    end

    it "stops at the two ends of a table rather than wrapping or crossing" do
      # Ordinal 5 is table 0's last cell. Tab there commits and stops;
      # it does not jump into table 1 (nobody was looking there) and it
      # does not make a new row (that is a structural edit).
      TC.step(FIXTURE, 5, 1, 512).should be_nil
      TC.step(FIXTURE, 0, -1, 512).should be_nil
    end

    it "steps over a padded cell the source does not have" do
      # Row `| 1 |` is ordinals 9, 10, 11 and only 9 is real. Tab out of
      # it lands on 12, the first cell of the next row, rather than
      # dead-ending on a phantom.
      TC.step(FIXTURE, 9, 1, 512).should eq 12
      TC.step(FIXTURE, 12, -1, 512).should eq 9
    end

    it "honours the caller's cap" do
      # `App::MAX_TABLE_CELLS` is what stops a name being put on a cell
      # that has no registered action; a step must not walk past it into
      # one either.
      TC.step(FIXTURE, 1, 1, 2).should be_nil
    end
  end

  describe ".tab_owner" do
    # #213's answer to #187, and the ticket is explicit that it has to
    # be decided and asserted rather than left to whichever handler is
    # polled first. All four combinations, because the two that return
    # `Surface` are the ones that say this feature costs the existing
    # keyboard model nothing.
    it "gives Tab to a focused cell" do
      TC.tab_owner(cell_focused: true, editing_body: false)
        .should eq TC::TabOwner::Cell
    end

    it "leaves Tab alone when no cell has the caret" do
      # `Mode::Tree`'s Tab -- indent/outdent the selected note -- still
      # works exactly as it did, which is why this feature needed no
      # change to the tree's bindings at all.
      TC.tab_owner(cell_focused: false, editing_body: false)
        .should eq TC::TabOwner::Surface
    end

    it "leaves Tab to the body while the body has the caret" do
      # #187's half. A cell cannot be focused while the body is being
      # edited (the structural view is not even rendered then), so this
      # is belt and braces -- but "those two states are disjoint" is a
      # fact about three other methods, and this is the one place it has
      # to be true.
      TC.tab_owner(cell_focused: false, editing_body: true)
        .should eq TC::TabOwner::Surface
      TC.tab_owner(cell_focused: true, editing_body: true)
        .should eq TC::TabOwner::Surface
    end
  end
end

# `Array#reject_at`, for the "every other line is untouched" assertions
# above. A spec-local helper rather than a monkey patch anybody else
# could reach: it exists to say one thing, twice.
class Array(T)
  def reject_at(index : Int32) : Array(T)
    dup.tap { |copy| copy.delete_at(index) }
  end
end
