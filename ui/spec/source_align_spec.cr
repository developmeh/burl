require "spec"
require "../src/burl_ui/source_align"

# #476: every case is "the drawn text is the source minus some
# characters", and what is asserted is that each drawn character lands on
# the source character it was drawn from -- sliced back out and compared,
# so a wrong offset reads as a wrong character rather than a wrong number.
private def landed(drawn : String, source : String, from = 0, to = source.size) : String
  Burl::UI::SourceAlign.align(drawn, source, from, to).map { |i| source[i] }.join
end

describe Burl::UI::SourceAlign do
  it "is the identity on text drawn as written" do
    Burl::UI::SourceAlign.align("plain", "plain", 0, 5).should eq [0, 1, 2, 3, 4]
  end

  it "skips an entity's tail, an escape's backslash and a hidden link id" do
    Burl::UI::SourceAlign.align("a & b", "a &amp; b", 0, 9).should eq [0, 1, 2, 7, 8]
    Burl::UI::SourceAlign.align("*x", "\\*x", 0, 3).should eq [1, 2]
    landed("[[Title]]", "[[Title::01a0ffee]]").should eq "[[Title]]"
    Burl::UI::SourceAlign.align("[[Title]]", "[[Title::01a0ffee]]", 0, 19)[7].should eq 17
  end

  it "lands a soft break's space on the newline it replaced" do
    Burl::UI::SourceAlign.align("a b", "a\nb", 0, 3).should eq [0, 1, 2]
  end

  it "stays inside the range it was given" do
    Burl::UI::SourceAlign.align("bold", "**bold**", 2, 6).should eq [2, 3, 4, 5]
  end

  it "does not let one unmatched character drag the rest to the end" do
    # `&#42;` decodes to `*`, which its spelling does not contain.
    offsets = Burl::UI::SourceAlign.align("* x", "&#42; x", 0, 7)
    offsets[0].should eq 0
    offsets[1..].should eq [5, 6]
  end
end
