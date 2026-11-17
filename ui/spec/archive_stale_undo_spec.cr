require "./spec_helper"
require "../src/burl_ui/edit_controller"

# Plan 1303, slice 2b: archiving a note closes its unanswered questions as
# stale, and Ctrl+Z on the archive brings them back open (coordinator,
# 2026-11-16, *Slice 2b readings ruled*). The answered question beside it
# is the control: the archive never marks it, and the undo never touches it.

private ASU_BODY = "## Open one? {single}\n\n- [ ] Yes\n- [ ] No\n\n## Answered one? {single}\n\n- [x] Yes\n- [ ] No"

private def asu_controller(db : Burl::Database) : Burl::UI::EditController
  notes = Burl::Notes.new(db.db)
  Burl::UI::EditController.new(notes, RaylibWidgets::TreeView(Burl::Note).new(notes.all))
end

private def asu_states(db : Burl::Database, id : Int64) : Array(BurlMd::State)
  BurlMd.questions(Burl::Notes.new(db.db).find(id).not_nil!.body).map(&.state)
end

describe "undoing an archive that closed questions (plan 1303, slice 2b)" do
  it "brings the note back with its question open, and redo closes it again" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Asks", format: "markdown", body: ASU_BODY)
      ctl = asu_controller(db)
      ctl.tree.select_item(note.id)

      ctl.archive_selected.should_not be_nil
      asu_states(db, note.id).should eq([BurlMd::State::Stale, BurlMd::State::Answered])

      ctl.undo
      Burl::Notes.new(db.db).find(note.id).not_nil!.archived?.should be_false
      Burl::Notes.new(db.db).find(note.id).not_nil!.body.should eq(ASU_BODY)

      ctl.redo
      Burl::Notes.new(db.db).find(note.id).not_nil!.archived?.should be_true
      asu_states(db, note.id).should eq([BurlMd::State::Stale, BurlMd::State::Answered])

      # The redo's marks are the ones the next undo puts back.
      ctl.undo
      asu_states(db, note.id).should eq([BurlMd::State::Unanswered, BurlMd::State::Answered])
    end
  end
end
