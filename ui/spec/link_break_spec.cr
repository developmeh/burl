require "./spec_helper"
require "../src/burl_ui/link_break"

# A stand-in font, ten pixels a character, so each expected row can be
# read off by counting. The real font is the render corpus's to hold
# (`url-wrap-nav`, `burl-link-md-nav`, `burl-link-in-body`).
private def rows(token : String, max_width : Int32) : Array(String)
  Burl::UI::LinkBreak.rows(token, max_width) { |text| text.size * 10 }
    .map { |(from, count)| token[from, count] }
end

# Note 200, option B (Paul, 2026-09-26): a link wider than the row breaks
# after / ? # = - . and by character only inside a segment wider than
# the row.
describe Burl::UI::LinkBreak do
  it "breaks just after URL punctuation, filling each row greedily" do
    rows("https://github.com/ninjapanzer/burl/blob/master/", 200)
      .should eq ["https://github.com/", "ninjapanzer/burl/", "blob/master/"]
  end

  it "breaks after each of / ? # = - . and after nothing else" do
    rows("aaaa?bbbb#cccc=dddd-eeee.ffff:gggg", 90)
      .should eq ["aaaa?", "bbbb#", "cccc=", "dddd-", "eeee.", "ffff:gggg"]
  end

  # The hex id of a `burl://note/` address is the one segment wider than
  # the column. It moves to a fresh row before it is broken, so
  # `burl://note/` keeps a row of its own rather than being filled out
  # with the id's first characters.
  it "moves a segment wider than the row to a fresh row, then breaks it by character" do
    rows("burl://note/0de00000000000000000000000000002", 160)
      .should eq ["burl://note/", "0de0000000000000", "0000000000000002"]
  end

  it "resumes punctuation breaks after a character-broken segment" do
    rows("x/aaaaaaaaaaaa/b/c", 50)
      .should eq ["x/", "aaaaa", "aaaaa", "aa/b/", "c"]
  end

  # Narrower than one character: every row is still one character, so
  # the loop ends and nothing is dropped.
  it "gives each character a row when not even one fits" do
    rows("ab/c", 5).should eq ["a", "b", "/", "c"]
  end

  it "covers the token exactly, in order, with no empty row" do
    token = "https://example.com/a-b.c?d=e#f/0123456789abcdef0123456789abcdef"
    [1, 7, 30, 55, 90, 160, 1000].each do |width|
      got = rows(token, width)
      got.join.should eq token
      got.none?(&.empty?).should be_true
    end
  end

  it "keeps a token that fits on one row" do
    rows("a/b/", 100).should eq ["a/b/"]
  end
end
