require "./spec_helper"
require "../src/burl_ui/author_card"

# What the changes view's author card reads, per state (plan 411,
# ID1-NAMES; 1104's "The hover card's reader and its states").

private def author(kind : Burl::Attribution::Kind, name : String, host : String = "lenovo",
                   copy : String? = nil) : Burl::Attribution::LineAuthor
  Burl::Attribution::LineAuthor.new(kind, name, host, false, copy, "2026-11-06T10:00:00.000Z")
end

private def card(a : Burl::Attribution::LineAuthor?) : {Burl::UI::AuthorCard::Tone, Array(String)}
  c = Burl::UI::AuthorCard.card(a)
  {c.tone, c.lines}
end

describe Burl::UI::AuthorCard do
  it "reads you . host for your own write on this machine" do
    card(author(Burl::Attribution::Kind::You, "lenovo")).should eq({Burl::UI::AuthorCard::Tone::Ink, ["you . lenovo"]})
  end

  # 1105's AC: "you . lenovo" in green once identity signs it.
  it "reads your own write in green when its signature verifies" do
    signed = Burl::Attribution::LineAuthor.new(Burl::Attribution::Kind::You, "lenovo", "lenovo", true, nil, "2026-11-06T10:00:00.000Z")
    card(signed).should eq({Burl::UI::AuthorCard::Tone::Green, ["you . lenovo"]})
  end

  it "keeps another machine's signed write amber, since nothing here trusts its key yet" do
    signed = Burl::Attribution::LineAuthor.new(Burl::Attribution::Kind::OtherHost, "pauls-mbp", "pauls-mbp", true, nil, "2026-11-06T10:00:00.000Z")
    card(signed).should eq({Burl::UI::AuthorCard::Tone::Amber, ["pauls-mbp ?"]})
  end

  it "reads an agent's name in amber with a ?" do
    card(author(Burl::Attribution::Kind::Agent, "burl-44")).should eq({Burl::UI::AuthorCard::Tone::Amber, ["burl-44 ?"]})
  end

  it "reads another machine's name in amber with a ?" do
    card(author(Burl::Attribution::Kind::OtherHost, "pauls-mbp", host: "pauls-mbp")).should eq({Burl::UI::AuthorCard::Tone::Amber, ["pauls-mbp ?"]})
  end

  # Alone: a rebound line has no row either, and nobody typed it, so the
  # drawn second line was false for it (Paul, 2026-11-06, "Drop the second
  # line").
  it "reads No author recorded alone, in grey, for a line with none" do
    card(nil).should eq({Burl::UI::AuthorCard::Tone::Grey, ["No author recorded"]})
  end

  it "reads the merged card as j4-merged-card draws it" do
    card(author(Burl::Attribution::Kind::Merged, "Mac copy", copy: "3f9a2c1b")).should eq({Burl::UI::AuthorCard::Tone::Grey, [
      "merged from Mac copy",
      "this import joined both sides' edits to this line",
      "on lenovo . copy 3f9a2c1b",
    ]})
  end

  it "reads the take-theirs card as j4-take-theirs-card draws it" do
    card(author(Burl::Attribution::Kind::Theirs, "Mac copy", copy: "3f9a2c1b")).should eq({Burl::UI::AuthorCard::Tone::Grey, [
      "theirs, from Mac copy",
      "both sides changed this line; theirs was chosen",
      "on lenovo . copy 3f9a2c1b",
    ]})
  end

  it "leaves the copy out of an import's last line when there is none" do
    card(author(Burl::Attribution::Kind::Merged, "copy abcdef01")).[1].last.should eq("on lenovo")
  end
end
