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

  # **The squash runs per note, so a cascade is N squashes**, and the
  # expensive half is what this pins. Each of the three notes is given
  # history first: a subtree with nothing to lose returns the same
  # count from a cascade that squashes only the folder.
  it "squashes every note in the subtree, each down to the version the tree names" do
    with_test_db do |db|
      with_folder(db) do |notes, folder, child, grandchild, sibling|
        blocks = Burl::Blocks.new(db.db)
        {folder, child, grandchild, sibling}.each do |n|
          line = blocks.of(n.id)[0].stable_id
          10.times { |i| blocks.set_text(line, "#{n.title}, take #{i} " + "x" * 200) }
        end
        db.merkle.prune_checkpoints!(0, 0, 0)
        release_note_log!(db)

        before = {folder, child, grandchild, sibling}.map { |n| db.merkle.note_object_hashes(n.stable_id) }
        # The positive control, per note.
        before.each(&.size.should(be > 1))
        objects_before = db.db.query_all("SELECT hash FROM objects", as: Bytes)

        archived = Burl::Archive.archive!(notes, folder.id)
        dropped = archived.dropped
        # The ids it reports flagging are the folder and its two live
        # descendants, the folder first.
        archived.flagged.should eq([folder.id, child.id, grandchild.id])

        after = {folder, child, grandchild, sibling}.map { |n| db.merkle.note_object_hashes(n.stable_id) }
        # Exactly one pre-archive version survives in each subtree note.
        3.times { |i| (before[i] & after[i]).size.should eq(1) }
        # The sibling was not squashed: all its versions are still there.
        (before[3] - after[3]).should be_empty
        # The returned count is the sum of the three squashes, and it is
        # exactly the objects that left the table. A set difference, not
        # a net count: the archive mints a new version of every note it
        # flags, so the table's size falls by less than this.
        dropped.should eq((0..2).sum { |i| (before[i] - after[i]).size })
        (objects_before - db.db.query_all("SELECT hash FROM objects", as: Bytes)).size.should eq(dropped)
      end
    end
  end

  # The subtree is read inside the write window, so a write that lands
  # after the lock is taken and before the flags is seen. Modelled by an
  # `archive_into!` that first adds a child under the folder on the
  # window's own connection: a subtree read before the window misses that
  # child and leaves it live (burl-support's break pass, A1).
  it "flags a child that arrives inside the window, before the flags" do
    with_test_db do |db|
      notes = LateChildNotes.new(db.db)
      folder = notes.create(nil, "Folder")
      notes.create(folder.id, "Child")
      notes.late_parent = folder.id

      archived = Burl::Archive.archive!(notes, folder.id)

      late = notes.children(folder.id).find { |n| n.title == "Late" }.not_nil!
      # Setup control: the late child really was made, by the move.
      late.parent_id.should eq(folder.id)
      late.archived?.should be_true
      archived.flagged.should contain(late.id)
    end
  end

  # A drain: the copy archives the folder and comes home. The children
  # did not move, so only their flag and hash say they were archived,
  # and that has to travel or home gets a read-only folder of editable
  # notes again.
  it "carries the whole subtree's flag home when a copy that archived it is drained" do
    with_test_db do |home|
      with_scratch_path do |copy_path|
        with_folder(home) do |notes, folder, child, grandchild, sibling|
          home.save
          home.publish_copy_to(copy_path)

          copy = Burl::Database.open(copy_path)
          begin
            cnotes = Burl::Notes.new(copy.db)
            cfolder = cnotes.find(cnotes.resolve_stable_id(folder.stable_id).not_nil!).not_nil!
            Burl::Archive.archive!(cnotes, cfolder.id)
            # Setup control on the copy: the cascade happened there.
            cgrand = cnotes.resolve_stable_id(grandchild.stable_id).not_nil!
            cnotes.find(cgrand).not_nil!.archived?.should be_true
          ensure
            copy.save
            copy.close
          end

          # Setup control at home: nothing archived yet.
          archived?(notes, grandchild.id).should be_false

          home.import_from!(copy_path).conflict_count.should eq(0)

          {folder, child, grandchild}.map { |n| archived?(notes, n.id) }
            .should eq({true, true, true})
          notes.find(child.id).not_nil!.parent_id.should eq(folder.id)
          archived?(notes, sibling.id).should be_false
        end
      end
    end
  end
end
