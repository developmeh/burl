require "./spec_helper"
require "../src/burl_ui/note_ref"

# Plan 187: burl-mcp now hands out `burl://note` links, minted by the
# backend's `Burl::NoteLink`, and burl follows them through
# `NoteRef.parse`. Two spellings of one grammar can drift apart with
# every spec still green on each side, so this reads what the backend
# mints back through the parser burl uses.

private NOTE = "0de00000000000000000000000000006"
private LINE = "01a1f7b1867d7bc38fcd45965936953b"

describe "Burl::NoteLink, read back by burl (plan 187)" do
  it "mints a note link that NoteRef.parse reads as that note and no line" do
    target = Burl::UI::NoteRef.parse(Burl::NoteLink.for(NOTE)).not_nil!
    target.note_stable_id.should eq(NOTE)
    target.line_stable_id.should be_nil
    target.line_number.should be_nil
  end

  it "mints a line link that NoteRef.parse reads as that note and that line" do
    target = Burl::UI::NoteRef.parse(Burl::NoteLink.for(NOTE, LINE)).not_nil!
    target.note_stable_id.should eq(NOTE)
    target.line_stable_id.should eq(LINE)
  end

  it "is the spelling NoteRef.link gives, so Copy reference and the MCP agree" do
    Burl::UI::NoteRef.link(NOTE).should eq(Burl::NoteLink.for(NOTE))
  end
end

# The form that also names the notebook: the note's 32 hex, then the first
# 8 of its notebook's id. Both forms are read.
describe "a link that names its notebook" do
  it "reads the 40 characters as the note and the notebook's 8" do
    target = Burl::UI::NoteRef.parse("burl://note/#{NOTE}a1b2c3d4").not_nil!
    target.note_stable_id.should eq(NOTE)
    target.notebook_hint.should eq("a1b2c3d4")
    target.line?.should be_false
  end

  it "keeps the line after it, by id and by number" do
    Burl::UI::NoteRef.parse("burl://note/#{NOTE}a1b2c3d4##{LINE}").not_nil!.line_stable_id.should eq(LINE)
    Burl::UI::NoteRef.parse("burl://note/#{NOTE}a1b2c3d4#L40").not_nil!.line_number.should eq(40)
  end

  it "names no notebook in today's form" do
    Burl::UI::NoteRef.parse("burl://note/#{NOTE}").not_nil!.notebook_hint.should be_nil
  end

  it "reads no other length" do
    Burl::UI::NoteRef.parse("burl://note/#{NOTE}a1b2c3d").should be_nil
    Burl::UI::NoteRef.parse("burl://note/#{NOTE}a1b2c3d4e").should be_nil
    Burl::UI::NoteRef.parse("burl://note/#{NOTE}A1B2C3D4").should be_nil
  end
end
