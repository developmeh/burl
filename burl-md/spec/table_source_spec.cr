require "./spec_helper"
require "../src/burl-md/table_source"

# The splitter #213 stands on, on its own.
#
# `TableSource` has to agree with cmark-gfm about where a table row's
# cells begin and end, and it does that with a plain character scan and
# no parser at all -- so the risk is entirely that the scan and the
# parser disagree. Every rule below was read off the real parser first
# (`cmark_node_get_start_line` plus the cell literals, on the fixtures
# the examples name) rather than off the specification, and the cases
# that surprised are the ones this file is mostly about: a pipe inside a
# code span *does* split, and `\\|` at the end of a row *is* a
# delimiter.
private alias TS = BurlMd::TableSource

private def cells_of(line)
  TS.cells(line).map { |(a, b)| line[a...b] }
end

describe BurlMd::TableSource do
  describe ".cells" do
    it "treats a leading and trailing pipe as delimiters, not empty cells" do
      cells_of("| a | b |").should eq [" a ", " b "]
      cells_of("a | b").should eq ["a ", " b"]
    end

    it "keeps an escaped pipe inside its cell" do
      # The obvious first bug, named as such in #213. `x \| y` is one
      # cell whose source is four tokens long and which cmark renders as
      # `x | y`.
      cells_of(%q(| x \| y | z |)).should eq [%q( x \| y ), " z "]
    end

    it "reads a doubled backslash as an escaped backslash, not an escaped pipe" do
      # `\\` is a literal backslash and the `|` after it is live. Get
      # this wrong -- test `line[i - 1] != '\\'` rather than counting --
      # and the last cell of the row disappears.
      cells_of(%q(| a\\ | b |)).should eq [%q( a\\ ), " b "]
    end

    it "splits on a pipe inside a code span, because GFM does" do
      # Checked against cmark-gfm: `| `a|b` |` really does come back as
      # two cells reading "`a" and "b`". It is the rule that makes this
      # module able to be a character scan, so it is asserted rather
      # than left as a comment.
      cells_of("| `a|b` |").should eq [" `a", "b` "]
    end

    it "ignores the whitespace around the row" do
      cells_of("   | a | b |   ").should eq [" a ", " b "]
    end

    it "reports an empty cell as an empty range rather than dropping it" do
      cells_of("| a || c |").should eq [" a ", "", " c "]
    end

    it "has no cells at all for a line with no pipe" do
      # Not one cell covering the whole line: a paragraph is not a table
      # row, and answering "column 0 is all of it" would let a rewriter
      # aimed at a stale ordinal overwrite an unrelated sentence.
      TS.cells("just a sentence").should be_empty
      TS.cells("").should be_empty
    end
  end

  describe ".cell" do
    it "hands back the source text, stripped" do
      TS.cell("| Apple | red |", 0).should eq "Apple"
      TS.cell("|  spaced  |", 0).should eq "spaced"
    end

    it "hands back the markup, not what it renders as" do
      # #213's central decision, at the level it is actually
      # implemented: the caret edits `**bold**`, not "bold".
      line = "| **bold** | [[Getting started]] |"
      TS.cell(line, 0).should eq "**bold**"
      TS.cell(line, 1).should eq "[[Getting started]]"
    end

    it "is nil for a column the row does not have" do
      TS.cell("| 1 |", 1).should be_nil
      TS.cell("| 1 |", -1).should be_nil
    end
  end

  describe ".replace" do
    it "rewrites one field and leaves the rest of the line alone" do
      TS.replace("| Apple | red |", 1, "green").should eq "| Apple | green |"
    end

    it "leaves a ragged row's extra source cells untouched" do
      # cmark truncates a row with more cells than the header declared,
      # so the fourth field here is invisible on screen. Editing the
      # third must not disturb it -- the file is what it is, and this
      # ticket does not do structural edits.
      TS.replace("| 1 | 2 | 3 | 4 |", 2, "x").should eq "| 1 | 2 | x | 4 |"
    end

    it "refuses a column the row does not have" do
      # The ragged-row rule, from the other side: a short body row is
      # padded *for rendering* and writing into the padding would mean
      # appending a pipe.
      TS.replace("| 1 |", 1, "x").should be_nil
    end

    it "normalises the field to one space either side" do
      # A deliberate loss, and #214's ticket rather than this one's.
      TS.replace("|Apple|red|", 0, "Pear").should eq "| Pear |red|"
      TS.replace("| a |  |", 1, "b").should eq "| a | b |"
    end

    it "writes an empty cell without collapsing the row" do
      TS.replace("| a | b |", 1, "").should eq "| a |  |"
    end
  end

  describe ".reorder" do
    it "moves each cell with its own spacing and leaves the pipes and the line's ends alone" do
      TS.reorder("  |a| b  |c |\r", [2, 0, 1]).should eq("  |c |a| b  |\r")
    end

    it "reorders a row with no leading or trailing pipe" do
      TS.reorder("a | b | c", [1, 0, 2]).should eq(" b |a | c")
    end

    it "keeps an escaped pipe inside the cell it moves with" do
      line = TS.reorder(%q(| a\|b | c |), [1, 0]).not_nil!
      line.should eq(%q(| c | a\|b |))
      cells_of(line).size.should eq 2
    end

    it "refuses an order that does not name every cell exactly once" do
      TS.reorder("| a | b | c |", [1, 0]).should be_nil
      TS.reorder("| a | b |", [0, 0]).should be_nil
      TS.reorder("| a | b |", [0, 2]).should be_nil
    end

    it "refuses to move an open last cell ending in a backslash, which would escape the next pipe" do
      TS.reorder(%q(| a | b\), [1, 0]).should be_nil
      # Left last, it still has no pipe after it.
      TS.reorder(%q(| a | b | c\), [1, 0, 2]).should eq(%q(| b | a | c\))
    end
  end

  describe ".layout" do
    it "adds a new cell where a string is picked, spelled with one space either side" do
      TS.layout("| a |b|", [1, "x", 0]).should eq("|b| x | a |")
      TS.layout("| a | b |", [0, 1, ""]).should eq("| a | b |  |")
    end

    it "refuses picks that drop or repeat a cell" do
      TS.layout("| a | b |", [0, "x"]).should be_nil
      TS.layout("| a | b |", [0, 0, 1] of Int32 | String).should be_nil
    end

    it "refuses to add a cell to a line with no closing pipe" do
      TS.layout("a | b", [0, 1, "x"]).should be_nil
      TS.layout("a | b", [1, 0] of Int32 | String).should eq(" b|a ")
    end

    it "has nothing to lay out on a line with no pipe" do
      TS.layout("plain", ["x"] of Int32 | String).should be_nil
    end
  end

  describe ".escape" do
    it "escapes a bare pipe so a typed one cannot end the cell" do
      TS.escape("a | b").should eq %q(a \| b)
    end

    it "is idempotent, so a round trip through the editor changes nothing" do
      once = TS.escape(%q(x \| y))
      once.should eq %q(x \| y)
      TS.escape(once).should eq once
    end

    it "folds a newline to a space rather than ending the row" do
      TS.escape("one\ntwo").should eq "one two"
      TS.escape("one\r\ntwo").should eq "one  two"
    end

    it "leaves other markup completely alone" do
      TS.escape("**bold** and [[Getting started]]").should eq "**bold** and [[Getting started]]"
    end
  end

  describe "a full round trip" do
    it "survives a cell whose text ends in a backslash" do
      # With no trailing space the backslash would sit against the
      # closing `|` and escape it, merging two cells. `.replace`'s one
      # space either side is what stops that, and this is the assertion
      # that says so.
      line = TS.replace("| a | b |", 0, TS.escape("path\\")).not_nil!
      line.should eq %q(| path\ | b |)
      cells_of(line).size.should eq 2
    end

    it "survives a cell the user typed a pipe into" do
      line = TS.replace("| a | b |", 0, TS.escape("a | b")).not_nil!
      cells_of(line).size.should eq 2
      TS.cell(line, 0).should eq %q(a \| b)
    end
  end
end
