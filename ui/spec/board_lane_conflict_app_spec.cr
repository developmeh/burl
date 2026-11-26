require "./spec_helper"
require "../src/burl_ui/*"
require "./support/key_input_stub"

# Plan 1009 slice 17, BOARD-MOVE-MERGE, review 1846 (approved as drawn): the
# resolver's dialog for a card both copies moved to different lanes of a
# headings board. The three sides are lanes, both buttons name a lane, and
# there is no Edit...: a card is moved, not typed. Helpers are prefixed
# `blc_`, since every ui spec shares one binary.

class Burl::UI::App
  # The dialog open on one lane row, as an import queues it: the card's own
  # line on every side, and the three lanes beside it.
  def blc_open!(lane : Burl::Conflicts::LaneSides? = nil) : Burl::Conflicts::Pending
    lane ||= Burl::Conflicts::LaneSides.new("Todo", "Done", "Doing", "doing-id", "done-id")
    row = Burl::Conflicts::Pending.new(1_i64, "import", "note", "Release board", "card", false, false,
      "- [ ] cut the v1.69 notes", "- [ ] cut the v1.69 notes", "- [ ] cut the v1.69 notes",
      [] of String, [] of String, "2026-11-26", lane: lane)
    @conflicts = [row]
    @conflict_index = 0
    @mode = Mode::Conflicts
    row
  end

  # The same dialog on an ordinary block row, the control.
  def blc_open_block! : Burl::Conflicts::Pending
    row = Burl::Conflicts::Pending.new(2_i64, "import", "note", "Keys", "block", false, false,
      "base", "mine", "theirs", [] of String, [] of String, "2026-11-26")
    @conflicts = [row]
    @conflict_index = 0
    @mode = Mode::Conflicts
    row
  end

  # One frame of the resolver's own keys, returning the actions they fired.
  def blc_press(key : Keys::Key) : Array(String)
    @key_input = KmStubInput.new([key], Keys::Mods::None)
    trace = @key_trace = [] of String
    update_conflicts
    trace
  end

  def blc_refuse!(id : Int64, reason : String) : Nil
    @conflict_refusal = {id, reason}
  end
end

private def blc_app(&)
  with_test_db do |db|
    yield Burl::UI::App.new(Burl::Notes.new(db.db), db)
  end
end

describe "the resolver's dialog for a card in two lanes (plan 1009 slice 17)" do
  it "names the card's words and says it is in two lanes" do
    blc_app do |app|
      row = app.blc_open!
      app.conflict_subject(row).should eq "Release board - a card in two lanes: cut the v1.69 notes"
    end
  end

  it "shows base, mine and theirs as lanes, not as the card's line three times" do
    blc_app do |app|
      row = app.blc_open!
      {app.conflict_side_text(row, "base"), app.conflict_side_text(row, "mine"),
       app.conflict_side_text(row, "theirs")}.should eq({"Todo", "Done", "Doing"})
    end
  end

  it "names a lane on each button, home's first" do
    blc_app do |app|
      row = app.blc_open!
      app.conflict_button_labels(row).should eq({"Keep in Done", "Keep in Doing"})
    end
  end

  it "falls back to the plain label for a lane the import no longer holds" do
    blc_app do |app|
      row = app.blc_open!(Burl::Conflicts::LaneSides.new(nil, nil, "Doing", "doing-id", nil))
      app.conflict_button_labels(row).should eq({"Keep mine", "Keep in Doing"})
    end
  end

  it "says in one sentence what choosing does, under the lanes" do
    blc_app do |app|
      row = app.blc_open!
      app.conflict_cell_note_lines(row).join(" ").should eq(
        "Both moved this card. Choosing puts it at the end of that lane; nothing else on the board changes.")
    end
  end

  it "offers no Edit...: the E key does nothing on a lane row, and still opens the editor on a block row" do
    blc_app do |app|
      app.blc_open!
      app.blc_press(Burl::UI::Keys::Key.parse("E")).should be_empty
      app.blc_open_block!
      app.blc_press(Burl::UI::Keys::Key.parse("E")).should eq ["conflict-edit"]
    end
  end

  it "keeps the ordinary labels and sides on an ordinary row" do
    blc_app do |app|
      row = app.blc_open_block!
      app.conflict_button_labels(row).should eq({"Keep mine", "Take theirs"})
      app.conflict_side_text(row, "theirs").should eq "theirs"
      app.conflict_subject(row).should eq "Keys - one block"
    end
  end

  it "shows a refusal on the row it is about, in the drawn sentence" do
    blc_app do |app|
      row = app.blc_open!
      reason = "This card is now in Todo, not Done as the import left it: home has moved it since. " \
               "Move it by hand, then keep home's to retire this conflict."
      app.blc_refuse!(row.id, reason)
      app.conflict_refusal.should eq reason
    end
  end
end
