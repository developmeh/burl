require "./spec_helper"

# Plan 430, slice TRIGGER: what a person reads of a triggered recipe, with the
# recommended answers of REVIEW 2982 (footer apart, which waits for the
# own-recipe slice). Every `tw_` name is this file's own.

private def tw_change(kind : String, client : String? = nil, host : String = "studio-mac",
                      here : Bool = false, from : String? = nil) : Burl::Recipe::Trigger::Seen::Change
  writer = client && Burl::Recipe::Trigger::Seen::Writer.new(client, "someone", host, here, from)
  Burl::Recipe::Trigger::Seen::Change.new("n", kind, writer)
end

private def tw_line(change : Burl::Recipe::Trigger::Seen::Change, title : String? = "Roof", own : Bool = true) : String
  Burl::Recipe::Trigger::Words.change_line(title, change, own)
end

describe Burl::Recipe::Trigger::Words do
  it "says what changed and who holds the write" do
    tw_line(tw_change("added", "ui")).should eq %("Roof" added, from studio-mac)
    tw_line(tw_change("text", "ui", here: true)).should eq %("Roof" text changed, written here)
    tw_line(tw_change("added", "mcp")).should eq %("Roof" added, from an assistant on studio-mac)
    tw_line(tw_change("text", "import", from: "a1b2c3d4")).should eq %("Roof" text changed, from synced copy a1b2c3d4)
    tw_line(tw_change("name or place")).should eq %("Roof" renamed or moved, writer not recorded)
    tw_line(tw_change("removed"), title: nil).should eq "a deleted note removed, writer not recorded"
  end

  # What another computer's row calls "here" is that computer, not this one.
  it "does not say here for a row another computer made" do
    tw_line(tw_change("text", "ui", here: true), own: false).should eq %("Roof" text changed, from studio-mac)
  end

  it "cuts a long title, and a long computer name, after 40 characters" do
    tw_line(tw_change("removed"), title: "x" * 50).should eq %("#{"x" * 40}..." removed, writer not recorded)
    tw_line(tw_change("added", "ui", host: "h" * 50)).should eq %("Roof" added, from #{"h" * 40}...)
  end

  it "says why a held recipe is held, with the date once it is not today" do
    words = Burl::Recipe::Trigger::Words
    words.held("2026-12-23", 500, "2026-12-23").should eq "held: ran 500 times today"
    words.held("2026-12-23", 500, "2026-12-24").should eq "held: ran 500 times on Dec 23"
    words.runs("Trial").should eq "runs when notes under Trial change"
  end

  it "says at the accept who can set a recipe off" do
    said = "It will also run by itself when anyone who can write under Trial changes a note there, " \
           "a paired phone and an assistant included."
    Burl::Recipe::Trigger::Words.accept("Trial").should eq said
  end
end

describe "what is said when burl cannot tell, or will not run" do
  it "says it cannot tell whether a write under this computer's name was made here" do
    writer = Burl::Recipe::Trigger::Seen::Writer.new("ui", "me", "studio-mac", false, nil, unsure: true)
    change = Burl::Recipe::Trigger::Seen::Change.new("n", "text", writer)
    said = %("Roof" text changed, from studio-mac, not known if that is this computer)
    tw_line(change).should eq said
  end

  it "says a watched note that is put away starts nothing" do
    words = Burl::Recipe::Trigger::Words
    words.put_away("Trial", "in Deleted").should eq "Trial is in Deleted, so this does not run"
    words.put_away("Trial", "archived").should eq "Trial is archived, so this does not run"
  end
end
