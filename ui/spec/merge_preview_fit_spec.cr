require "./spec_helper"
require "../src/burl_ui/*"

# The import window's row order, its count line's wrap and its row count
# (plan 280, PREVIEWGAPS). Paul on DESIGN 2625: "Outside rows first under
# their heading, and the count line wraps to a second line"; the box does
# not grow. `MergePreviewFit` draws nothing, so these hold it with no
# window and a measure of ten pixels a character.

private MPF = Burl::UI::MergePreviewFit

private def mpf_note(title : String, kind : String, outside : Bool = false) : Burl::Import::NoteChange
  Burl::Import::NoteChange.new("n-#{title}", title, kind, outside)
end

private def mpf_line(note : String, text : String, outside : Bool = false) : Burl::Import::BlockChange
  Burl::Import::BlockChange.new("n-#{note}", note, "b-#{text}", "added", text, outside: outside)
end

private def mpf_report(notes : Array(Burl::Import::NoteChange),
                       blocks : Array(Burl::Import::BlockChange)) : Burl::Import::Report
  Burl::Import::Report.new(nil, "b", "t", false, nil, notes, blocks, 0)
end

private def mpf_rows(report : Burl::Import::Report) : Array(MPF::Row)
  MPF.rows(report) { |change| "#{change.note_title}: #{change.preview}" }
end

private def mpf_ten(text : String) : Int32
  text.size * 10
end

describe Burl::UI::MergePreviewFit do
  describe ".rows" do
    it "puts a fork's rows outside it first, under their heading, then a blank row, then the rows inside" do
      report = mpf_report(
        [mpf_note("Inside", "renamed"), mpf_note("Made", "created", outside: true)],
        [mpf_line("Inside", "one"), mpf_line("Welcome", "two", outside: true)])
      mpf_rows(report).should eq([
        MPF::Mark::Heading,
        {"created", "Made"},
        {"added", "Welcome: two"},
        MPF::Mark::Gap,
        {"renamed", "Inside"},
        {"added", "Inside: one"},
      ] of MPF::Row)
    end

    it "has no heading and no blank row when nothing is outside" do
      report = mpf_report([mpf_note("Inside", "renamed")], [mpf_line("Inside", "one")])
      mpf_rows(report).should eq([{"renamed", "Inside"}, {"added", "Inside: one"}] of MPF::Row)
    end

    it "has no blank row when nothing is inside" do
      report = mpf_report([mpf_note("Made", "created", outside: true)], [] of Burl::Import::BlockChange)
      mpf_rows(report).should eq([MPF::Mark::Heading, {"created", "Made"}] of MPF::Row)
    end
  end

  describe ".shown" do
    rows = [
      MPF::Mark::Heading, {"created", "A"}, {"moved", "B"}, MPF::Mark::Gap, {"renamed", "C"}, {"added", "D"},
    ] of MPF::Row

    it "draws every row, the blank one too, when they all fit" do
      MPF.shown(rows, 6).should eq({rows, 0})
      MPF.shown(rows, 9).should eq({rows, 0})
    end

    it "leaves the last line for the rows hidden, and counts the changes among them" do
      MPF.shown(rows, 5).should eq({rows.first(3), 2})
      MPF.shown(rows, 3).should eq({rows.first(2), 3})
    end

    it "draws no blank row directly over the line for the rows hidden" do
      shown, hidden = MPF.shown(rows + ([{"added", "E"}] of MPF::Row), 5)
      shown.should eq(rows.first(3))
      hidden.should eq(3)
    end

    it "counts a mark as no change" do
      MPF.shown(rows, 1).should eq({[] of MPF::Row, 4})
      MPF.shown(rows, 0).should eq({[] of MPF::Row, 4})
    end
  end

  describe ".count_lines" do
    line = "outside the fork: 1 note created, 1 note moved, 3 lines added, 1 conflict"

    it "keeps a line that fits whole, on one line" do
      MPF.count_lines(line, line.size * 10) { |s| mpf_ten(s) }.should eq([line])
    end

    it "wraps a line that does not fit at a space, onto a second line, and loses none of it" do
      lines = MPF.count_lines(line, 630) { |s| mpf_ten(s) }
      lines.should eq(["outside the fork: 1 note created, 1 note moved, 3 lines added,", "1 conflict"])
      lines.join(' ').should eq(line)
    end

    it "takes two lines at most, and cuts the second when two cannot hold it" do
      lines = MPF.count_lines(line, 300) { |s| mpf_ten(s) }
      lines.size.should eq(2)
      lines[1].should end_with("..")
      lines.all? { |each| mpf_ten(each) <= 300 }.should be_true
    end
  end

  describe ".fit" do
    # 18 pixels a line: half a line over the tail, then the tail.
    it "leaves room for the base line alone when the copy is no fork" do
      MPF.fit(9 + 18 + 4 * 18, 18, 0, false).should eq(4)
    end

    it "gives a count line that wraps its second line out of the rows' space" do
      space = 9 + 2 * 18 + 5 * 18
      MPF.fit(space, 18, 1, false).should eq(5)
      MPF.fit(space, 18, 2, false).should eq(4)
    end

    it "gives the linked line one more" do
      space = 9 + 2 * 18 + 5 * 18
      MPF.fit(space, 18, 1, true).should eq(4)
    end
  end
end
