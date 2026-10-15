require "./spec_helper"
require "../src/burl_ui/note_find"

# Ctrl+F in the open note (plan 410 slice 2): what each view searches, and
# where a match lands in the source. Both case rules are specced; which
# one burl uses is Paul's (plan 410, asked 2026-10-14).
private def drawn_all(source : String) : Set(Int32)
  (0...source.size).to_set
end

describe Burl::UI::NoteFind do
  describe ".matches" do
    it "finds every match left to right as source ranges, not overlapping" do
      text = Burl::UI::NoteFind.drawn_text("- first item\n- second item", drawn_all("- first item\n- second item"))
      Burl::UI::NoteFind.matches(text, "item", false).should eq([{8, 12}, {22, 26}])
      Burl::UI::NoteFind.matches(Burl::UI::NoteFind.drawn_text("aaaa", drawn_all("aaaa")), "aa", false).should eq([{0, 2}, {2, 4}])
    end

    it "finds nothing for an empty query, or one a line cannot hold" do
      text = Burl::UI::NoteFind.drawn_text("a\nb", drawn_all("a\nb"))
      Burl::UI::NoteFind.matches(text, "", false).should be_empty
      Burl::UI::NoteFind.matches(text, "a\nb", false).should be_empty
    end

    it "keeps the case rule in one switch" do
      text = Burl::UI::NoteFind.drawn_text("Item item", drawn_all("Item item"))
      Burl::UI::NoteFind.matches(text, "item", false).should eq([{0, 4}, {5, 9}])
      Burl::UI::NoteFind.matches(text, "item", true).should eq([{5, 9}])
      Burl::UI::NoteFind.matches(text, "ITEM", false).size.should eq(2)
    end
  end

  # The reading view searches what it draws (F9's ruling).
  describe ".drawn_text" do
    it "drops markup the renderer consumed, so bold is found as written" do
      source = "a **bold** claim"
      # The renderer drew `a `, `bold` and ` claim`; not the asterisks.
      drawn = [0, 1, 4, 5, 6, 7, 10, 11, 12, 13, 14, 15].to_set
      text = Burl::UI::NoteFind.drawn_text(source, drawn)
      text.chars.join.should eq("a bold claim")
      Burl::UI::NoteFind.matches(text, "bold claim", false).should eq([{4, 16}])
      Burl::UI::NoteFind.matches(text, "**", false).should be_empty
    end

    it "keeps an undrawn space, so a wrapped phrase is still found" do
      source = "one two"
      # A wrap at the space draws no glyph for it.
      text = Burl::UI::NoteFind.drawn_text(source, [0, 1, 2, 4, 5, 6].to_set)
      Burl::UI::NoteFind.matches(text, "one two", false).should eq([{0, 7}])
    end

    it "never matches across a source line" do
      source = "end\nstart"
      Burl::UI::NoteFind.matches(Burl::UI::NoteFind.drawn_text(source, drawn_all(source)), "end start", false).should be_empty
    end

    it "finds nothing in text that was not drawn (a bound link's id, F9)" do
      source = "See [[Getting started::0de00000000000000000000000000002]] first"
      id_at = source.index("::").not_nil!
      drawn = (0...source.size).reject { |i| i >= id_at && i < id_at + 34 }.to_set
      text = Burl::UI::NoteFind.drawn_text(source, drawn)
      Burl::UI::NoteFind.matches(text, "0de0", false).should be_empty
      Burl::UI::NoteFind.matches(text, "started]]", false).should eq([{id_at - 7, id_at + 36}])
    end
  end

  describe ".lines_text" do
    it "maps each shown character to its buffer offset, lines kept apart" do
      text = Burl::UI::NoteFind.lines_text([{"ab", [0, 1]}, {"cd", [10, 11]}])
      text.chars.join.should eq("ab\ncd")
      Burl::UI::NoteFind.matches(text, "cd", false).should eq([{10, 12}])
      Burl::UI::NoteFind.matches(text, "b\nc", false).should be_empty
    end
  end

  describe ".step and .label" do
    it "wraps at both ends, as F1 says" do
      Burl::UI::NoteFind.step(1, 2, 1).should eq(0)
      Burl::UI::NoteFind.step(0, 2, -1).should eq(1)
      Burl::UI::NoteFind.step(0, 0, 1).should eq(0)
    end

    it "labels the count as F1 and F3 draw it" do
      Burl::UI::NoteFind.label("item", 2, 0).should eq("1 of 2")
      Burl::UI::NoteFind.label("zzzz", 0, 0).should eq("no matches")
      Burl::UI::NoteFind.label("", 0, 0).should eq("")
    end

    it "starts at the first match at or after where the reader is" do
      Burl::UI::NoteFind.first_from([{2, 4}, {8, 10}], 5).should eq(1)
      Burl::UI::NoteFind.first_from([{2, 4}, {8, 10}], 9).should eq(0)
    end
  end
end
