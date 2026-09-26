require "./spec_helper"
require "../src/burl_ui/body_display"

# Ticket #42's arithmetic: which columns of a line are the hidden half of
# a `[[Text::id]]`, what the line looks like without them, and how a
# column on screen maps back to a column in the buffer.
#
# Specced directly rather than only through a golden render because the
# risk here is off-by-one and a golden answers "175 pixels differ".
# Everything below is a plain string function -- no raylib, no display,
# no `App`.
describe Burl::UI::BodyDisplay do
  # A real-shaped stable id: 32 lowercase hex characters, the one
  # rendering ADR-0016 part 1 allows anywhere.
  id = "0123456789abcdef0123456789abcdef"
  bound = "[[Storage engine::#{id}]]"

  describe ".runs" do
    it "finds the id suffix of a bound link" do
      line = "see #{bound} first"
      runs = Burl::UI::BodyDisplay.runs(line)
      runs.size.should eq 1
      at, size = runs[0]
      # The run starts at the `::` and covers it plus the 32 hex
      # characters -- exactly `Ref#id_at ... #id_end`.
      line[at, size].should eq "::#{id}"
    end

    it "finds nothing in an unbound link, which has nothing to hide" do
      Burl::UI::BodyDisplay.runs("see [[Storage engine]] first").should be_empty
    end

    it "finds nothing in a line with no link at all" do
      Burl::UI::BodyDisplay.runs("ordinary prose").should be_empty
    end

    it "keeps a labelled link's label, hiding only the id" do
      line = "see [[Storage engine::#{id}|the notes]]"
      runs = Burl::UI::BodyDisplay.runs(line)
      Burl::UI::BodyDisplay.visible(line, runs).should eq "see [[Storage engine|the notes]]"
    end

    # Plan note 188, slice 1 (frame T3): the embed form hides its line id
    # exactly as a bound link hides a note id, and keeps the `!`.
    it "hides an embed's line id and keeps the ! and the label" do
      line = "![[A nested note::#{id}|Depth 2, with a bold claim]]"
      runs = Burl::UI::BodyDisplay.runs(line)
      runs.size.should eq 1
      Burl::UI::BodyDisplay.visible(line, runs).should eq "![[A nested note|Depth 2, with a bold claim]]"
    end

    it "returns runs ascending, one per bound link" do
      line = "#{bound} and [[Ideas::#{id}]]"
      runs = Burl::UI::BodyDisplay.runs(line)
      runs.size.should eq 2
      runs[0][0].should be < runs[1][0]
    end

    # A title that ends in `::` plus 32 hex characters is ambiguous by
    # construction and `WikiLinks` resolves it as bound -- so this is
    # not a case to defend against here, it is the grammar. What this
    # pins is that a *near* miss (31 characters) hides nothing.
    it "hides nothing when the tail is not exactly an id" do
      Burl::UI::BodyDisplay.runs("[[C++::the basics]]").should be_empty
      Burl::UI::BodyDisplay.runs("[[Thing::#{id[0, 31]}]]").should be_empty
    end
  end

  describe ".visible" do
    it "drops the id and nothing else" do
      line = "see #{bound} first"
      runs = Burl::UI::BodyDisplay.runs(line)
      Burl::UI::BodyDisplay.visible(line, runs).should eq "see [[Storage engine]] first"
    end

    it "is the plain slice when nothing is hidden" do
      line = "see [[Storage engine]] first"
      runs = Burl::UI::BodyDisplay.runs(line)
      Burl::UI::BodyDisplay.visible(line, runs, 4, 22).should eq line[4, 18]
    end

    # The case a soft wrap produces: `TextEditor#wrapped_lines` cuts a
    # logical line wherever the width says, including inside a hidden
    # run, so a segment can hold any part of one.
    it "clips a hidden run that straddles the slice" do
      line = bound
      runs = Burl::UI::BodyDisplay.runs(line)
      at, size = runs[0]
      # A slice ending inside the run keeps only what precedes it.
      Burl::UI::BodyDisplay.visible(line, runs, 0, at + 5).should eq "[[Storage engine"
      # ...and one starting inside it keeps only what follows.
      Burl::UI::BodyDisplay.visible(line, runs, at + 5, line.size).should eq "]]"
      # Between them the two tile the line exactly, which is the
      # property the draw loop depends on: no character is drawn twice
      # and none is dropped.
      (Burl::UI::BodyDisplay.visible(line, runs, 0, at + 5) +
        Burl::UI::BodyDisplay.visible(line, runs, at + 5, line.size))
        .should eq "[[Storage engine]]"
    end
  end

  describe ".strip" do
    it "drops ids across several lines and keeps the newlines" do
      text = "one #{bound}\ntwo [[Ideas]]\n"
      Burl::UI::BodyDisplay.strip(text).should eq "one [[Storage engine]]\ntwo [[Ideas]]\n"
    end

    it "returns the same text when there is nothing to strip" do
      Burl::UI::BodyDisplay.strip("no links here").should eq "no links here"
    end
  end

  describe "the column mapping" do
    line = "see #{bound} first"
    runs = Burl::UI::BodyDisplay.runs(line)
    at, size = runs[0]

    it "leaves columns before the run alone" do
      Burl::UI::BodyDisplay.visible_col(runs, 0).should eq 0
      Burl::UI::BodyDisplay.visible_col(runs, at).should eq at
      Burl::UI::BodyDisplay.buffer_col(runs, 0).should eq 0
    end

    it "shifts columns after the run by the run's size" do
      Burl::UI::BodyDisplay.visible_col(runs, at + size).should eq at
      Burl::UI::BodyDisplay.visible_col(runs, line.size).should eq line.size - size
      Burl::UI::BodyDisplay.buffer_col(runs, at).should eq at + size
      Burl::UI::BodyDisplay.buffer_col(runs, line.size - size).should eq line.size
    end

    it "clamps a column inside the run to the run's start" do
      # No column on screen names those characters, so this answer is
      # the least-wrong one available -- and `App#atomic_pos` is what
      # keeps a *caret* from ever asking.
      Burl::UI::BodyDisplay.visible_col(runs, at + 10).should eq at
    end

    it "round-trips every column outside the hidden run" do
      # The property the click path rests on: measure the drawn text,
      # get a drawn column, map it back, and land on the character the
      # pointer was over.
      # `at` itself is excluded, and it is the one column that has to
      # be: the hidden run was collapsed away, so `at` and `at + size`
      # are the *same* drawn column, and the next assertion pins which
      # of the two it resolves to.
      (0..line.size).each do |col|
        next if col >= at && col < at + size
        d = Burl::UI::BodyDisplay.visible_col(runs, col)
        Burl::UI::BodyDisplay.buffer_col(runs, d).should eq col
      end
    end

    it "names the character after a collapsed run, not the colon that starts it" do
      # The one column with two buffer answers. It resolves to the
      # visible character drawn there -- the `]`, not the `:`.
      d = Burl::UI::BodyDisplay.visible_col(runs, at + size)
      line[Burl::UI::BodyDisplay.buffer_col(runs, d)].should eq ']'
    end

    it "maps across two hidden runs on one line" do
      two = "#{bound} then [[Ideas::#{id}]] end"
      two_runs = Burl::UI::BodyDisplay.runs(two)
      visible = Burl::UI::BodyDisplay.visible(two, two_runs)
      visible.should eq "[[Storage engine]] then [[Ideas]] end"
      (0...visible.size).each do |d|
        two[Burl::UI::BodyDisplay.buffer_col(two_runs, d)].should eq visible[d]
      end
    end
  end
end
