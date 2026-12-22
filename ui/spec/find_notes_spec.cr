require "./spec_helper"

# Plan 430, slice NAMES (burl-coordinator, 2026-12-22): which gray notes on
# a Find still stand in a text that has changed since the pass read it, and
# on which line. Pure: the window's part is recipe_find_nothing_app_spec.cr's.
private FN_TEXT = ["Recipe: R", "  Notes of [[Work]] as pages", "  Find task like \"Call *\" in pages as calls", "  Count calls as n",
                   "  Find heading in [[Plan]] as all"]

private def fn_notes : Burl::UI::FindNotes
  nothing = [3, 5].map { |line| BurlRecipe::Find::Nothing.new(line, 7, FN_TEXT[line - 1].size, false) }
  place = ->(name : String, line : Int32, bound : Int32) { BurlRecipe::Names::Place.new(name: name, line: line, start: 0, stop: 1, kind: BurlRecipe::Kind::Notes, bound: bound, block: 1, binds: line == bound) }
  places = [place.call("pages", 2, 2), place.call("pages", 3, 2), place.call("calls", 3, 3), place.call("calls", 4, 3), place.call("n", 4, 4), place.call("all", 5, 5)]
  Burl::UI::FindNotes.new(FN_TEXT, nothing, places)
end

private def fn_lines(text : Array(String)) : Array(Int32)
  fn_notes.standing(text).map(&.line)
end

describe Burl::UI::FindNotes do
  it "keeps every note in the text the pass read, and below or between them" do
    fn_lines(FN_TEXT).should eq [3, 5]
    fn_lines(FN_TEXT + ["  Arch"]).should eq [3, 5]
    fn_lines(FN_TEXT.dup.tap { |t| t[3] = "  Count calls as many" }).should eq [3, 5]
  end

  it "moves a note with its line" do
    fn_lines(FN_TEXT.dup.insert(1, "  Doc: Counts.")).should eq [4, 6]
    fn_lines(FN_TEXT.dup.tap(&.delete_at(3))).should eq [3, 4]
  end

  it "drops the note of a Find that is edited, and no other" do
    fn_lines(FN_TEXT.dup.tap { |t| t[4] += "s" }).should eq [3]
  end

  # Line 3 looks in pages, which line 2 sets. Line 5 reads no name.
  it "drops a note when a line it reads a name from is edited" do
    fn_lines(FN_TEXT.dup.tap { |t| t[1] = "  Notes of [[Home]] as pages" }).should eq [5]
  end

  it "has none for an empty text" do
    fn_lines([""]).should be_empty
  end
end
