require "./spec_helper"
require "../src/burl_ui/author_card"
require "burl-backend/burl/identity_link"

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

# ALIAS-2 (note 1106; frame j4-changes-view-authors, and the four states the
# frame does not draw, ruled by burl-coordinator 2026-11-24).
private def alias_author(proven : Bool, mine : Bool, root_name : String? = "lenovo", broken : Bool = false) : Burl::Attribution::LineAuthor
  Burl::Attribution::LineAuthor.new(Burl::Attribution::Kind::Agent, "burl-44", "lenovo", proven, nil,
    "2026-11-06T10:00:00.000Z", mine, root_name: root_name,
    root_fingerprint: "SHA256:Qm9uAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA7Hk", broken_chain: broken)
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

  it "keeps another machine's signed write amber when nothing here trusts its key" do
    signed = Burl::Attribution::LineAuthor.new(Burl::Attribution::Kind::OtherHost, "pauls-mbp", "pauls-mbp", true, nil, "2026-11-06T10:00:00.000Z")
    card(signed).should eq({Burl::UI::AuthorCard::Tone::Amber, ["pauls-mbp ?"]})
  end

  # REVIEW 2187, trust-t1 marks 4 and 5: a trusted or verified person's
  # writes show as theirs, in green, under the name you gave their key.
  it "reads a trusted person's signed write in green, under the name you gave their key" do
    trusted = Burl::Attribution::LineAuthor.new(Burl::Attribution::Kind::OtherHost, "dana-laptop", "dana-laptop", true, nil,
      "2026-11-06T10:00:00.000Z", root_name: "dana-mbp", root_fingerprint: "SHA256:Rk2vAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAp0Q", trust: "trusted")
    c = Burl::UI::AuthorCard.card(trusted)
    {c.tone, c.detail_tone, c.lines}.should eq({Burl::UI::AuthorCard::Tone::Green, Burl::UI::AuthorCard::Tone::Grey,
                                                ["dana-mbp", "a person you trust", "SHA256:Rk2v...p0Q"]})
    Burl::UI::AuthorCard.card(trusted.copy_with(trust: "verified")).lines[1].should eq("a person you verified")
    # Unsigned, the level proves nothing: the reader never sets one, and the
    # card does not believe one.
    card(trusted.copy_with(signed: false)).should eq({Burl::UI::AuthorCard::Tone::Amber, ["dana-laptop ?"]})
  end

  it "reads a proven alias of a person you trust in green, saying how far" do
    trusted = alias_author(true, false, root_name: "dana-mbp").copy_with(trust: "trusted")
    Burl::UI::AuthorCard.card(trusted).tone.should eq(Burl::UI::AuthorCard::Tone::Green)
    Burl::UI::AuthorCard.card(trusted).lines[1].should eq("agent alias, certified by dana-mbp; you trust dana-mbp")
    Burl::UI::AuthorCard.card(trusted.copy_with(trust: "verified")).lines[1].should eq(
      "agent alias, certified by dana-mbp; you verified dana-mbp")
  end

  it "reads an agent's name in amber with a ?" do
    card(author(Burl::Attribution::Kind::Agent, "burl-44")).should eq({Burl::UI::AuthorCard::Tone::Amber, ["burl-44 ?"]})
  end

  it "reads a proven alias of your root in green, with its root and fingerprint under it in grey" do
    c = Burl::UI::AuthorCard.card(alias_author(true, true))
    c.tone.should eq(Burl::UI::AuthorCard::Tone::Green)
    c.detail_tone.should eq(Burl::UI::AuthorCard::Tone::Grey)
    c.lines.should eq(["burl-44 . lenovo", "agent alias, certified by lenovo; you trust lenovo", "SHA256:Qm9u...7Hk"])
  end

  it "names the machine when the file holds no name for the certifying root" do
    Burl::UI::AuthorCard.card(alias_author(true, true, root_name: nil)).lines.first.should eq("burl-44 . lenovo")
  end

  it "keeps a proven alias of someone else's root amber with a ?" do
    card(alias_author(true, false)).should eq({Burl::UI::AuthorCard::Tone::Amber, ["burl-44 ?"]})
  end

  it "says in one sentence, in amber, that an alias's certificate does not verify" do
    card(alias_author(false, false, root_name: nil, broken: true)).should eq({Burl::UI::AuthorCard::Tone::Amber,
                                                                              ["burl-44 ?", "this alias's certificate does not verify"]})
  end

  it "shortens a fingerprint as the frames draw it, and leaves a short one alone" do
    Burl::UI::AuthorCard.short_fingerprint("SHA256:Qm9uAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA7Hk").should eq("SHA256:Qm9u...7Hk")
    Burl::UI::AuthorCard.short_fingerprint("SHA256:abc").should eq("SHA256:abc")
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

  # N1 (REVIEW 2026 item 3, Paul: "Yes, as drawn"). A drained write row's
  # host, or an agent's author, arrives unverified, so the card draws it
  # the way every machine name is drawn: through `display_name`.
  describe "a name drained in from elsewhere" do
    raw = "pauls-mbp\nverified by your root" + "x" * 80
    shown = Burl::Identity::Link.display_name(raw)

    it "is cut and cleaned to one line on every card that names it" do
      shown.should_not eq(raw)
      card(author(Burl::Attribution::Kind::OtherHost, raw)).should eq({Burl::UI::AuthorCard::Tone::Amber, ["#{shown} ?"]})
      card(author(Burl::Attribution::Kind::Agent, raw)).should eq({Burl::UI::AuthorCard::Tone::Amber, ["#{shown} ?"]})
      card(author(Burl::Attribution::Kind::You, raw)).should eq({Burl::UI::AuthorCard::Tone::Ink, ["you . #{shown}"]})
      merged = Burl::UI::AuthorCard.card(author(Burl::Attribution::Kind::Merged, raw, raw, "3f9a2c1b"))
      merged.lines.should eq(["merged from #{shown}", "this import joined both sides' edits to this line", "on #{shown} . copy 3f9a2c1b"])
      merged.import.should eq({shown, "3f9a2c1b"})
      theirs = Burl::UI::AuthorCard.card(author(Burl::Attribution::Kind::Theirs, raw, raw))
      theirs.lines.first.should eq("theirs, from #{shown}")
      theirs.lines.last.should eq("on #{shown}")
    end

    it "is cleaned as a proven alias's certifying root too" do
      lines = Burl::UI::AuthorCard.card(alias_author(true, true, root_name: raw)).lines
      lines[0].should eq("burl-44 . #{shown}")
      lines[1].should eq("agent alias, certified by #{shown}; you trust #{shown}")
    end

    it "draws an honest name exactly as before" do
      card(author(Burl::Attribution::Kind::OtherHost, "pauls-mbp")).should eq({Burl::UI::AuthorCard::Tone::Amber, ["pauls-mbp ?"]})
    end

    # burl-coordinator's ruling, 2026-12-01: the copy id is drained data too.
    it "cleans an import's copy id, and leaves an honest one as it was" do
      merged = Burl::UI::AuthorCard.card(author(Burl::Attribution::Kind::Merged, "pauls-mbp", "pauls-mbp", raw))
      merged.lines.last.should eq("on pauls-mbp . copy #{shown}")
      merged.import.should eq({"pauls-mbp", shown})
      honest = Burl::UI::AuthorCard.card(author(Burl::Attribution::Kind::Theirs, "pauls-mbp", "pauls-mbp", "3f9a2c1b"))
      honest.lines.last.should eq("on pauls-mbp . copy 3f9a2c1b")
    end
  end

  # Plan 411 backlog (burl-support, on 3f9660ee): at 700x190 the
  # take-theirs card cut its last row to "copy...". burl-coordinator's
  # ruling, 2026-11-29: keep "copy <short id>" whole, cutting the host
  # first. A fixed 7 px per character stands in for the font.
  describe ".rows" do
    measure = ->(s : String, _bold : Bool) { s.size * 7 }
    theirs = Burl::UI::AuthorCard.card(author(Burl::Attribution::Kind::Theirs, "Mac copy", copy: "3f9a2c1b"))

    it "keeps the import line whole as the last row when the card cannot draw every row" do
      # 40 characters a row: the middle line takes two, so four rows want
      # three.
      rows = Burl::UI::AuthorCard.rows(theirs, 280, 3) { |s, b| measure.call(s, b) }
      rows.size.should eq(3)
      rows.first.should eq({"theirs, from Mac copy", true})
      rows.last.should eq({"on lenovo . copy 3f9a2c1b", false})
    end

    it "cuts the host before the copy id in a narrower card" do
      long = Burl::UI::AuthorCard.card(author(Burl::Attribution::Kind::Theirs, "Mac copy",
        host: "nixos-desktop-lab", copy: "3f9a2c1b"))
      # 25 characters a row: "on nixos-desktop-lab . copy 3f9a2c1b" is 36.
      rows = Burl::UI::AuthorCard.rows(long, 175, 3) { |s, b| measure.call(s, b) }
      rows.size.should eq(3)
      rows.last.should eq({"on nix... . copy 3f9a2c1b", false})
      # Narrower still, the host goes and the id stays.
      narrow = Burl::UI::AuthorCard.rows(long, 112, 3) { |s, b| measure.call(s, b) }
      narrow.last.should eq({"copy 3f9a2c1b", false})
      # As narrow as a 700-wide window's card, about 70 px: "copy" and the
      # id each take a row, and the id is whole.
      narrowest = Burl::UI::AuthorCard.rows(long, 63, 3) { |s, b| measure.call(s, b) }
      narrowest.size.should eq(3)
      narrowest.last(2).should eq([{"copy", false}, {"3f9a2c1b", false}])
      narrowest.first[1].should be_true
    end

    it "draws a card that fits exactly as it is written" do
      rows = Burl::UI::AuthorCard.rows(theirs, 280, 10) { |s, b| measure.call(s, b) }
      rows.map(&.[0]).should eq(["theirs, from Mac copy", "both sides changed this line; theirs was",
                                 "chosen", "on lenovo . copy 3f9a2c1b"])
    end

    # Control: a card with no copy keeps the tree tooltip's cut.
    it "cuts a card with no copy as the tree tooltip cuts a title" do
      plain = Burl::UI::AuthorCard.card(author(Burl::Attribution::Kind::Merged, "Mac copy"))
      rows = Burl::UI::AuthorCard.rows(plain, 280, 2) { |s, b| measure.call(s, b) }
      rows.size.should eq(2)
      rows.last[0].should end_with("...")
    end
  end
end
