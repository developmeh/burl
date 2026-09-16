require "./spec_helper"
require "../src/burl_ui/edit_controller"
require "../src/burl_ui/footer"

private def controller_over(db : Burl::Database) : Burl::UI::EditController
  notes = Burl::Notes.new(db.db)
  tree = RaylibWidgets::TreeView(Burl::Note).new(notes.all)
  Burl::UI::EditController.new(notes, tree)
end

# #538's archive gesture, from the two sides a render scenario cannot
# reach: what `EditController#archive_selected` does to the undo stack,
# and what `Footer` says about a count.
#
# The gesture's *third* side -- the armed row, and that one press asks
# rather than acts -- is asserted by scenario rather than here, because
# it is a claim about what reached the framebuffer. This file is the
# model half.
describe "the archive gesture" do
  describe Burl::UI::EditController do
    it "archives the selected note and reports how many objects went" do
      with_test_db do |db|
        ctl = controller_over(db)
        note = ctl.create_sibling_after_selected("Q3 notes").not_nil!
        ctl.tree.select_item(note.id)

        dropped = ctl.archive_selected
        dropped.should_not be_nil

        notes = Burl::Notes.new(db.db)
        notes.find(note.id).not_nil!.archived?.should be_true
      end
    end

    # The half that would otherwise be invisible. An undo puts the note
    # back exactly where it was, so the tree after the undo is identical
    # to the tree before the archive -- which is why nothing about the
    # tree can tell you the versions did not come back with it. The
    # reporter is the only channel that carries that, so the assertion is
    # that it fired and what it was handed.
    it "restores the note on undo and reports what the undo could not restore" do
      with_test_db do |db|
        ctl = controller_over(db)
        parent = ctl.create_sibling_after_selected("Parent").not_nil!
        ctl.tree.select_item(parent.id)
        note = ctl.create_child_of_selected("Q3 notes").not_nil!
        ctl.tree.select_item(note.id)

        reported = [] of String
        ctl.on_archive_undone = ->(title : String) do
          reported << title
          nil
        end

        ctl.archive_selected.should_not be_nil
        notes = Burl::Notes.new(db.db)
        notes.find(note.id).not_nil!.archived?.should be_true

        ctl.undo

        # The place and the flag both come back.
        restored = Burl::Notes.new(db.db).find(note.id).not_nil!
        restored.archived?.should be_false
        restored.parent_id.should eq(parent.id)

        # And the undo said so, with the count it could not reverse.
        reported.size.should eq(1)
        reported.first.should eq("Q3 notes")
      end
    end

    it "refuses a note that is already archived, and the Archive section itself" do
      with_test_db do |db|
        ctl = controller_over(db)
        note = ctl.create_sibling_after_selected("Q3 notes").not_nil!
        ctl.tree.select_item(note.id)
        ctl.archive_selected.should_not be_nil

        # Already archived: a second archive is a no-op rather than a
        # second archive. `nil` and not `0` -- those mean different
        # things, and `Footer.archived_note` prints a sentence for one
        # of them.
        ctl.tree.select_item(note.id)
        ctl.archive_selected.should be_nil

        # And the section. `Burl::Archive.archive!` raises on it; a
        # gesture a person performs with the wrong row selected must
        # not reach a raise.
        section = Burl::Notes.new(db.db).all.find { |n| Burl::Archive.section?(n) }
        section.should_not be_nil
        ctl.tree.select_item(section.not_nil!.id)
        ctl.archive_selected.should be_nil
      end
    end
  end

  describe Burl::UI::Footer do
    # **These examples used to assert a count**, in both the non-zero and
    # the affirmative-zero form, and were mutation-verified. The premise
    # was false: the archive's squash is a strict subset of the
    # collection `Database#compact!` performs unasked, so no version is
    # lost to the gesture and a count shown at that moment attributed a
    # price to it that it does not have.
    #
    # What replaces them is smaller and asserts the correction rather
    # than only the new text: the messages must **not** mention versions.
    # An acknowledgement that grew a warning again would pass an
    # equality check written against today's string only if somebody
    # remembered to change it, and would fail this.
    it "acknowledges the archive without claiming anything about versions" do
      said = Burl::UI::Footer.archived_note("Q3 notes")
      said.should eq(%(archived "Q3 notes"))
      said.should_not contain("version")
      said.should_not contain("drop")
    end

    it "acknowledges an undo without claiming anything was lost" do
      said = Burl::UI::Footer.un_archived_note("Q3 notes")
      said.should eq(%(un-archived "Q3 notes"))
      said.should_not contain("version")
      said.should_not contain("drop")
      said.should_not contain("stay")
    end

    # The house style still applies to the title, and this is the one
    # assertion that survives from the count era unchanged in spirit:
    # assert against the CONSTANT, never against " - ", because a test
    # hardcoding the literal cannot notice the day the constant changes.
    # Neither message takes a separator today -- both are a single
    # field -- so the assertion is that they contain no qualifier mark.
    it "uses no qualifier dash, having no qualifier to attach" do
      Burl::UI::Footer.archived_note("Q3 notes")
        .should_not contain(Burl::UI::Footer::DASH)
      Burl::UI::Footer.un_archived_note("Q3 notes")
        .should_not contain(Burl::UI::Footer::DASH)
    end
  end
end
