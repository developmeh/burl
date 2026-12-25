require "./spec_helper"
require "../src/burl_ui/*"

# The import window's row order, its count line's wrap and its row count
# (plan 280, PREVIEWGAPS). Paul on DESIGN 2625: "Outside rows first under
# their heading, and the count line wraps to a second line"; the box does
# not grow. `MergePreviewFit` draws nothing, so these hold it with no
# window and a measure of ten pixels a character.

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

private def mpf_trust(name : String, before : String? = nil, after : String? = "trusted") : Burl::Identity::TrustChanges::Change
  Burl::Identity::TrustChanges::Change.new(name, "1YRW...8LM", false, false, before, after, "studio-mac")
end

private def mpf_trust_report(notes : Array(Burl::Import::NoteChange), blocks : Array(Burl::Import::BlockChange),
                             trust : Array(Burl::Identity::TrustChanges::Change)) : Burl::Import::Report
  Burl::Import::Report.new(nil, "b", "t", false, nil, notes, blocks, 0, identity_trust: trust)
end

private def mpf_rows(report : Burl::Import::Report) : Array(Burl::UI::MergePreviewFit::Row)
  Burl::UI::MergePreviewFit.rows(report) { |change| "#{change.note_title}: #{change.preview}" }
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
        Burl::UI::MergePreviewFit::Mark::Heading,
        {"created", "Made"},
        {"added", "Welcome: two"},
        Burl::UI::MergePreviewFit::Mark::Gap,
        {"renamed", "Inside"},
        {"added", "Inside: one"},
      ] of Burl::UI::MergePreviewFit::Row)
    end

    it "has no heading and no blank row when nothing is outside" do
      report = mpf_report([mpf_note("Inside", "renamed")], [mpf_line("Inside", "one")])
      mpf_rows(report).should eq([{"renamed", "Inside"}, {"added", "Inside: one"}] of Burl::UI::MergePreviewFit::Row)
    end

    it "has no blank row when nothing is inside" do
      report = mpf_report([mpf_note("Made", "created", outside: true)], [] of Burl::Import::BlockChange)
      mpf_rows(report).should eq([Burl::UI::MergePreviewFit::Mark::Heading, {"created", "Made"}] of Burl::UI::MergePreviewFit::Row)
    end
  end

  describe ".shown" do
    rows = [
      Burl::UI::MergePreviewFit::Mark::Heading, {"created", "A"}, {"moved", "B"}, Burl::UI::MergePreviewFit::Mark::Gap, {"renamed", "C"}, {"added", "D"},
    ] of Burl::UI::MergePreviewFit::Row

    it "draws every row, the blank one too, when they all fit" do
      Burl::UI::MergePreviewFit.shown(rows, 6).should eq({rows, 0})
      Burl::UI::MergePreviewFit.shown(rows, 9).should eq({rows, 0})
    end

    it "leaves the last line for the rows hidden, and counts the changes among them" do
      Burl::UI::MergePreviewFit.shown(rows, 5).should eq({rows.first(3), 2})
      Burl::UI::MergePreviewFit.shown(rows, 3).should eq({rows.first(2), 3})
    end

    it "draws no blank row directly over the line for the rows hidden" do
      shown, hidden = Burl::UI::MergePreviewFit.shown(rows + ([{"added", "E"}] of Burl::UI::MergePreviewFit::Row), 5)
      shown.should eq(rows.first(3))
      hidden.should eq(3)
    end

    it "counts a mark as no change" do
      Burl::UI::MergePreviewFit.shown(rows, 1).should eq({[] of Burl::UI::MergePreviewFit::Row, 4})
      Burl::UI::MergePreviewFit.shown(rows, 0).should eq({[] of Burl::UI::MergePreviewFit::Row, 4})
    end
  end

  describe ".count_lines" do
    line = "outside the fork: 1 note created, 1 note moved, 3 lines added, 1 conflict"

    it "keeps a line that fits whole, on one line" do
      Burl::UI::MergePreviewFit.count_lines(line, line.size * 10) { |s| mpf_ten(s) }.should eq([line])
    end

    it "breaks after a comma, onto a second line, and loses none of it" do
      lines = Burl::UI::MergePreviewFit.count_lines(line, 630) { |s| mpf_ten(s) }
      lines.should eq(["outside the fork: 1 note created, 1 note moved, 3 lines added,", "1 conflict"])
      lines.join(' ').should eq(line)
    end

    it "never parts a number from its noun where the number alone would still fit" do
      # 640 holds "... 3 lines added, 1" and not "conflict".
      Burl::UI::MergePreviewFit.count_lines(line, 640) { |s| mpf_ten(s) }
        .should eq(["outside the fork: 1 note created, 1 note moved, 3 lines added,", "1 conflict"])
    end

    it "takes two lines at most, and cuts the second when two cannot hold it" do
      lines = Burl::UI::MergePreviewFit.count_lines(line, 340) { |s| mpf_ten(s) }
      lines[0].should eq("outside the fork: 1 note created,")
      lines.size.should eq(2)
      lines[1].should start_with("1 note moved, 3 lines added,")
      lines[1].should end_with("..")
      mpf_ten(lines[1]).should be <= 340
    end

    it "breaks at a space, cutting nothing, when one part between commas is wider than the line" do
      short = "outside the fork: 1 note created, 1 note moved"
      Burl::UI::MergePreviewFit.count_lines(short, 250) { |s| mpf_ten(s) }
        .should eq(["outside the fork: 1 note", "created, 1 note moved"])
    end
  end

  describe ".fit" do
    # 18 pixels a line: half a line over the tail, then the tail.
    it "leaves room for the base line alone when the copy is no fork" do
      Burl::UI::MergePreviewFit.fit(9 + 18 + 4 * 18, 18, 0, false).should eq(4)
    end

    it "gives a count line that wraps its second line out of the rows' space" do
      space = 9 + 2 * 18 + 5 * 18
      Burl::UI::MergePreviewFit.fit(space, 18, 1, false).should eq(5)
      Burl::UI::MergePreviewFit.fit(space, 18, 2, false).should eq(4)
    end

    it "gives the linked line one more" do
      space = 9 + 2 * 18 + 5 * 18
      Burl::UI::MergePreviewFit.fit(space, 18, 1, true).should eq(4)
    end

    it "gives the line of what trusted gives one more" do
      space = 9 + 2 * 18 + 5 * 18
      Burl::UI::MergePreviewFit.fit(space, 18, 1, false, true).should eq(4)
    end
  end

  # REVIEW 3054: a row for each person or agent whose trust level changes.
  describe "trust rows" do
    it "puts them first among the rows inside, under a fork's rows outside it" do
      report = mpf_trust_report(
        [mpf_note("Inside", "renamed"), mpf_note("Made", "created", outside: true)],
        [mpf_line("Inside", "one")], [mpf_trust("Dana"), mpf_trust("Eve")])
      mpf_rows(report).should eq([
        Burl::UI::MergePreviewFit::Mark::Heading,
        {"created", "Made"},
        Burl::UI::MergePreviewFit::Mark::Gap,
        {"trust", "Dana 1YRW...8LM: trusted by studio-mac"},
        {"trust", "Eve 1YRW...8LM: trusted by studio-mac"},
        {"renamed", "Inside"},
        {"added", "Inside: one"},
      ])
    end

    it "hides other rows before a trust row, and keeps the outside rows only with their heading and blank row" do
      report = mpf_trust_report(
        [mpf_note("Made", "created", outside: true), mpf_note("More", "created", outside: true), mpf_note("Inside", "renamed")],
        [mpf_line("Inside", "one")], [mpf_trust("Dana"), mpf_trust("Eve")])
      rows = mpf_rows(report)
      # Six lines: two trust rows, the line for the rows hidden, and three
      # for the heading, one row outside and the blank row.
      shown, hidden = Burl::UI::MergePreviewFit.shown(rows, 6)
      shown.should eq([
        Burl::UI::MergePreviewFit::Mark::Heading,
        {"created", "Made"},
        Burl::UI::MergePreviewFit::Mark::Gap,
        {"trust", "Dana 1YRW...8LM: trusted by studio-mac"},
        {"trust", "Eve 1YRW...8LM: trusted by studio-mac"},
      ])
      hidden.should eq(3)
      Burl::UI::MergePreviewFit.more_line(rows, shown, hidden).should eq("... and 3 more")
      # Five lines: no room for the three, so the rows inside take the two left.
      shown, hidden = Burl::UI::MergePreviewFit.shown(rows, 5)
      shown.should eq([
        {"trust", "Dana 1YRW...8LM: trusted by studio-mac"},
        {"trust", "Eve 1YRW...8LM: trusted by studio-mac"},
        {"renamed", "Inside"},
        {"added", "Inside: one"},
      ])
      hidden.should eq(2)
    end

    it "says how many of the rows hidden are trust changes when the box cannot hold them all" do
      report = mpf_trust_report([mpf_note("Inside", "renamed")], [] of Burl::Import::BlockChange,
        [mpf_trust("Ana"), mpf_trust("Ben"), mpf_trust("Cy"), mpf_trust("Dana")])
      rows = mpf_rows(report)
      shown, hidden = Burl::UI::MergePreviewFit.shown(rows, 3)
      shown.should eq([
        {"trust", "Ana 1YRW...8LM: trusted by studio-mac"},
        {"trust", "Ben 1YRW...8LM: trusted by studio-mac"},
      ])
      hidden.should eq(3)
      Burl::UI::MergePreviewFit.more_line(rows, shown, hidden).should eq("... and 3 more, 2 of them trust changes")
    end

    it "says what trusted gives only when a row adds or raises a person to it" do
      added = mpf_trust_report([] of Burl::Import::NoteChange, [] of Burl::Import::BlockChange, [mpf_trust("Dana")])
      Burl::UI::MergePreviewFit.trusted_line(added, true).should eq("trusted: their guidance counts, and their shaders run")
      Burl::UI::MergePreviewFit.trusted_line(added, false).should eq("trusted: their guidance counts")
      lowered = mpf_trust_report([] of Burl::Import::NoteChange, [] of Burl::Import::BlockChange,
        [mpf_trust("Dana", before: "trusted", after: "verified")])
      Burl::UI::MergePreviewFit.trusted_line(lowered, true).should be_nil
      Burl::UI::MergePreviewFit.trusted_line(mpf_report([] of Burl::Import::NoteChange, [] of Burl::Import::BlockChange), true).should be_nil
    end
  end
end
