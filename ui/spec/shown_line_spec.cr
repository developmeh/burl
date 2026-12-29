require "./spec_helper"
require "../src/burl_ui/shown_line"

# REVIEW 3132: a line read before a press is drawn as written, and says
# so when it holds a character the window cannot draw.

private def shown(line : String) : {String, Bool}
  {Burl::UI::ShownLine.drawn(line), Burl::UI::ShownLine.marked?(line)}
end

describe Burl::UI::ShownLine do
  it "draws a plain line as it is, unmarked" do
    shown("Lanes never push.").should eq({"Lanes never push.", false})
    shown("<!-- a comment -->").should eq({"<!-- a comment -->", false})
    shown("[a]: https://example.invalid/x \"t\"").should eq({"[a]: https://example.invalid/x \"t\"", false})
    shown("").should eq({"", false})
  end

  it "leaves a tab, an accented letter and a real question mark unmarked" do
    shown("\tPush now").should eq({"\tPush now", false})
    shown("Push \u{00E9}t\u{00E9}").should eq({"Push \u{00E9}t\u{00E9}", false})
    shown("Push now?").should eq({"Push now?", false})
    shown("no\u{00A0}break").should eq({"no\u{00A0}break", false})
  end

  it "marks a zero-width space and draws it as a question mark" do
    shown("left\u{200B}right.").should eq({"left?right.", true})
  end

  it "marks a character that turns the direction of the text" do
    shown("abc\u{202E}def").should eq({"abc?def", true})
  end

  it "marks a soft hyphen, which the font holds, and draws a question mark for it" do
    drawn, marked = shown("co\u{00AD}operate")
    marked.should be_true
    drawn.should eq("co?operate")
  end

  it "marks a joiner, a variation selector and a tag character" do
    shown("a\u{200D}b").should eq({"a?b", true})
    shown("Push\u{FE0F} now").should eq({"Push? now", true})
    shown("Push\u{E0041} now").should eq({"Push? now", true})
  end

  it "marks a null character and draws the words after it" do
    shown("before\u{0000}after words").should eq({"before?after words", true})
  end

  it "marks another control character" do
    shown("ring\u{0007}bell").should eq({"ring?bell", true})
  end

  it "marks a word in an alphabet the font lacks, and an emoji" do
    shown("End with \u{0434}\u{0430}.").should eq({"End with ??.", true})
    shown("Push \u{1F600}").should eq({"Push ?", true})
  end

  it "marks a line that is not valid text" do
    line = String.new(Bytes[0x61, 0xff, 0x62])
    Burl::UI::ShownLine.marked?(line).should be_true
    Burl::UI::ShownLine.drawn(line).should eq("a?b")
  end

  it "holds no null character in anything it draws" do
    Burl::UI::ShownLine.drawn("a\u{0000}b\u{0000}").includes?('\u{0000}').should be_false
  end
end
