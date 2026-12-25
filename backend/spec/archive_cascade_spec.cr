require "./spec_helper"

# Archiving a folder archives everything under it (#564, Paul's ruling
# 2026-09-16). `ReadOnly.check!` reads each row's own flag, so a child
# left at `archived = 0` under an archived folder accepts every write.
#
# Every assertion here is over the subtree, never over the folder: a
# cascade that flags only the folder still archives the folder, so an
# example that looks only at it passes on that defect.

# Folder > Child > Grandchild, plus a live sibling at the root that the
# cascade must leave alone.
private def with_folder(db : Burl::Database, &)
  notes = Burl::Notes.new(db.db)
  folder = notes.create(nil, "Folder", body: "folder")
  child = notes.create(folder.id, "Child", body: "child")
  grandchild = notes.create(child.id, "Grandchild", body: "grandchild")
  sibling = notes.create(nil, "Sibling", body: "sibling")
  yield notes, folder, child, grandchild, sibling
end

# A `Notes` whose first `archive_into!` adds a child under `late_parent`
# before moving, inside whatever window the move runs in.
private class LateChildNotes < Burl::Notes
  property late_parent : Int64? = nil

  def archive_into!(id : Int64, parent_id : Int64, sort_key : String) : Nil
    if parent = @late_parent
      @late_parent = nil
      create(parent, "Late")
    end
    super
  end
end

private def archived?(notes : Burl::Notes, id : Int64) : Bool
  notes.find(id).not_nil!.archived?
end

describe "#564: archiving a folder archives its subtree" do
  it "sets archived on every descendant and keeps the folder's shape" do
    with_test_db do |db|
      with_folder(db) do |notes, folder, child, grandchild, sibling|
        # Setup control: nothing is archived before the gesture.
        [folder, child, grandchild, sibling].map { |n| archived?(notes, n.id) }
          .should eq([false, false, false, false])

        Burl::Archive.archive!(notes, folder.id)

        {folder, child, grandchild}.map { |n| archived?(notes, n.id) }
          .should eq({true, true, true})
        # The structure a person archived in order to keep: only the
        # folder moved, its descendants are where they were under it.
        notes.find(folder.id).not_nil!.parent_id.should eq(notes.archive_section!.id)
        notes.find(child.id).not_nil!.parent_id.should eq(folder.id)
        notes.find(grandchild.id).not_nil!.parent_id.should eq(child.id)
        # The absence control: a note outside the subtree is untouched.
        archived?(notes, sibling.id).should be_false
      end
    end
  end

  # What the ticket names as the visible failure: a write to a
  # descendant was accepted. Asserted through a real writer, so the
  # example reads the refusal rather than the column.
  it "refuses a body write to a descendant, and accepts one to the sibling" do
    with_test_db do |db|
      with_folder(db) do |notes, folder, _, grandchild, sibling|
        Burl::Archive.archive!(notes, folder.id)

        expect_raises(Burl::ReadOnly::Refused) { notes.set_body(grandchild.id, "edited") }
        notes.find(grandchild.id).not_nil!.body.should eq("grandchild")
        notes.set_body(sibling.id, "edited")
        notes.find(sibling.id).not_nil!.body.should eq("edited")
      end
    end
  end

  it "flags the folder and its live descendants, and drops no object" do
    with_test_db do |db|
      with_folder(db) do |notes, folder, child, grandchild, sibling|
        blocks = Burl::Blocks.new(db.db)
        {folder, child, grandchild, sibling}.each do |n|
          line = blocks.of(n.id)[0].stable_id
          10.times { |i| blocks.set_text(line, "#{n.title}, take #{i} " + "x" * 200) }
        end
        db.merkle.prune_checkpoints!(0, 0, 0)
        release_note_log!(db)
        objects_before = db.db.query_all("SELECT hash FROM objects", as: Bytes)

        archived = Burl::Archive.archive!(notes, folder.id)
        # The folder first.
        archived.flagged.should eq([folder.id, child.id, grandchild.id])

        (objects_before - db.db.query_all("SELECT hash FROM objects", as: Bytes)).should be_empty
      end
    end
  end
end
