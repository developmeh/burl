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

        reported = [] of Tuple(String, Int64)
        ctl.on_archive_undone = ->(title : String, dropped : Int64) do
          reported << {title, dropped}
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
        reported.first[0].should eq("Q3 notes")
      end
    end

    it "refuses a note that is already archived, and the Archive section itself" do
      with_test_db do |db|
        ctl = controller_over(db)
        note = ctl.create_sibling_after_selected("Q3 notes").not_nil!
        ctl.tree.select_item(note.id)
        ctl.archive_selected.should_not be_nil

        # Already archived: a second archive is a no-op rather than a
        # second squash. `nil` and not `0` -- those mean different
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
    # The branch the coordinator ruled and the reason it exists: a bare
    # `0` reads as the feature failing, so zero gets an affirmative
    # sentence of its own rather than a number.
    it "states a zero count affirmatively rather than printing it" do
      said = Burl::UI::Footer.archived_note("Q3 notes", 0_i64)
      said.should eq(%(archived "Q3 notes" - no older versions to drop))
      said.should_not contain("0")
    end

    it "prints a real count, and agrees with itself about the plural" do
      Burl::UI::Footer.archived_note("Q3 notes", 12_i64)
        .should eq(%(archived "Q3 notes" - dropped 12 older versions))
      Burl::UI::Footer.archived_note("Q3 notes", 1_i64)
        .should eq(%(archived "Q3 notes" - dropped 1 older version))
    end

    # The undo sentence takes the opposite rule, deliberately: there,
    # zero means the undo was complete, and a sentence enumerating what
    # was not lost would invent a doubt rather than answer one.
    it "says nothing about versions when an undo lost none" do
      Burl::UI::Footer.un_archived_note("Q3 notes", 0_i64)
        .should eq(%(un-archived "Q3 notes"))
    end

    it "names what an undo could not bring back" do
      Burl::UI::Footer.un_archived_note("Q3 notes", 12_i64)
        .should eq(%(un-archived "Q3 notes" - 12 older versions stay dropped))
      Burl::UI::Footer.un_archived_note("Q3 notes", 1_i64)
        .should eq(%(un-archived "Q3 notes" - 1 older version stays dropped))
    end

    # `.attachment_absent`'s distinction, arrived at the same way and
    # worth asserting for its reason rather than for symmetry: the
    # count is a second **field** of the message, not a qualifier on the
    # state, so it takes `SEPARATOR` and not `DASH`. `archived "Foo"`
    # and `dropped 12 older versions` are two independent facts --
    # neither re-describes the other, which is what `DASH` is for
    # (`unsaved -- never written`).
    #
    # The assertion is against the CONSTANTS rather than against " - ",
    # which is the whole point of having them: this lane first wrote the
    # mark as a literal inside the file that defines it, and a literal
    # is exactly what stops a change to the house style from reaching
    # every message that should follow it.
    it "separates the count as a field rather than as a qualifier" do
      said = Burl::UI::Footer.archived_note("Q3 notes", 12_i64)
      said.should contain(Burl::UI::Footer::SEPARATOR)
      said.should_not contain(Burl::UI::Footer::DASH)

      # The zero sentence too -- it is a different branch and could
      # drift on its own.
      none = Burl::UI::Footer.archived_note("Q3 notes", 0_i64)
      none.should contain(Burl::UI::Footer::SEPARATOR)
      none.should_not contain(Burl::UI::Footer::DASH)

      Burl::UI::Footer.un_archived_note("Q3 notes", 12_i64)
        .should contain(Burl::UI::Footer::SEPARATOR)
    end
  end
end
