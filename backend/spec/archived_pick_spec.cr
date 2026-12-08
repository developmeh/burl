require "./spec_helper"

# Plan 280, slice 2's pick (lane-archivedpick). A conflict row can ask
# `archived` without `parent`: the copy archived a folder, so the notes
# under it are archived there by ancestry and never moved, and home's
# move of the folder queued the folder's own row. Taking Theirs on such
# a note used to set the flag alone, leaving it archived under a live
# folder outside the Archive (#562's split). Paul ruled that no writer
# sets one half alone (#562, 2026-09-16), and "The place wins" (D3,
# 2026-10-31). burl-coordinator applied both here: the pick takes the
# row's other fields, the note's flag follows its place, and the
# folder's own row carries the archive.

private def ap_by_sid(notes : Burl::Notes, stable_id : String) : Burl::Note
  notes.find(notes.resolve_stable_id(stable_id).not_nil!).not_nil!
end

# Home: Folder > Child, and an empty root A, published as a copy. The
# copy renames Child and archives Folder; home renames Child and moves
# Folder under A. After the drain, Folder's row asks `parent` and
# `archived`, and Child's asks `title` and `archived`.
private def ap_split_rows(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      folder = notes.create(nil, "Folder", body: "f")
      child = notes.create(folder.id, "Child", body: "c")
      a = notes.create(nil, "A")
      home.save
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        c = Burl::Notes.new(copy.db)
        c.rename(ap_by_sid(c, child.stable_id).id, "Child theirs")
        Burl::Archive.archive!(c, ap_by_sid(c, folder.stable_id).id)
        # The fixture fired: in the copy Child is archived by ancestry
        # and never moved.
        copied = ap_by_sid(c, child.stable_id)
        copied.archived?.should be_true
        copied.parent_id.should eq(ap_by_sid(c, folder.stable_id).id)
      ensure
        copy.save
        copy.close
      end
      notes.rename(child.id, "Child mine")
      notes.move(folder.id, a.id, notes.next_sort_key(a.id))
      home.import_from!(copy_path).conflict_count.should eq(2)
      rows = home.pending_conflicts
      folder_row = rows.find! { |r| r.note_stable_id == folder.stable_id }
      child_row = rows.find! { |r| r.note_stable_id == child.stable_id }
      # Child's row is about the flag without the place, and the flag is
      # not offered: taking theirs would leave it where the place puts it.
      child_row.asked_fields.should eq(["title"])
      folder_row.asked_fields.should contain("parent")
      folder_row.asked_fields.should contain("archived")
      notes.find(child.id).not_nil!.archived?.should be_false
      yield home, notes, folder, child, a, folder_row, child_row
    end
  end
end

private def ap_theirs!(home : Burl::Database, row : Burl::Conflicts::Pending) : Nil
  Burl::Conflicts.resolve!(home, row.id, Burl::Conflicts::Resolution::Theirs)
end

private def ap_inside?(home : Burl::Database, note : Burl::Note) : Bool
  parent_id = note.parent_id
  parent_id ? Burl::ReadOnly.inside_archive?(home.db, parent_id) : false
end

describe "plan 280 slice 2: a Theirs pick on `archived` without `parent`" do
  it "takes the title and leaves the flag following the note's place" do
    ap_split_rows do |home, notes, folder, child, a, _folder_row, child_row|
      ap_theirs!(home, child_row)
      taken = notes.find(child.id).not_nil!
      taken.title.should eq("Child theirs")
      taken.parent_id.should eq(folder.id)
      taken.archived?.should be_false
      ap_inside?(home, taken).should be_false
      notes.find(folder.id).not_nil!.parent_id.should eq(a.id)
      # Folder's row still carries the archive.
      home.pending_conflicts.map(&.note_stable_id).should eq([folder.stable_id])
    end
  end

  it "is flagged with its folder when the folder's row is then taken Theirs" do
    ap_split_rows do |home, notes, folder, child, _a, folder_row, child_row|
      ap_theirs!(home, child_row)
      ap_theirs!(home, folder_row)
      archived_folder = notes.find(folder.id).not_nil!
      archived_folder.archived?.should be_true
      ap_inside?(home, archived_folder).should be_true
      taken = notes.find(child.id).not_nil!
      taken.parent_id.should eq(folder.id)
      taken.archived?.should be_true
      taken.title.should eq("Child theirs")
    end
  end

  it "stays flagged with its folder when the folder's row was taken Theirs first" do
    ap_split_rows do |home, notes, folder, child, _a, folder_row, child_row|
      ap_theirs!(home, folder_row)
      notes.find(child.id).not_nil!.archived?.should be_true
      ap_theirs!(home, child_row)
      taken = notes.find(child.id).not_nil!
      taken.title.should eq("Child theirs")
      taken.parent_id.should eq(folder.id)
      taken.archived?.should be_true
    end
  end

  # With nothing else contested on Child, the drain applies theirs' flag
  # uncontested and settles it back to Child's place, so no row is ever
  # left asking the flag alone.
  it "queues no row for a child whose only difference is the flag" do
    with_test_db do |home|
      with_scratch_path do |copy_path|
        notes = Burl::Notes.new(home.db)
        folder = notes.create(nil, "Folder", body: "f")
        child = notes.create(folder.id, "Child", body: "c")
        a = notes.create(nil, "A")
        home.save
        home.publish_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        begin
          c = Burl::Notes.new(copy.db)
          Burl::Archive.archive!(c, ap_by_sid(c, folder.stable_id).id)
          ap_by_sid(c, child.stable_id).archived?.should be_true
        ensure
          copy.save
          copy.close
        end
        notes.move(folder.id, a.id, notes.next_sort_key(a.id))
        home.import_from!(copy_path).conflict_count.should eq(1)
        home.pending_conflicts.map(&.note_stable_id).should eq([folder.stable_id])
        notes.find(child.id).not_nil!.archived?.should be_false
      end
    end
  end

  it "stays live under its folder when the folder's row is taken Mine" do
    ap_split_rows do |home, notes, folder, child, a, folder_row, child_row|
      Burl::Conflicts.resolve!(home, folder_row.id, Burl::Conflicts::Resolution::Mine)
      ap_theirs!(home, child_row)
      notes.find(folder.id).not_nil!.parent_id.should eq(a.id)
      taken = notes.find(child.id).not_nil!
      taken.archived?.should be_false
      ap_inside?(home, taken).should be_false
    end
  end

  # Plan 280 backlog, archivedpick (ruled 2026-12-08 by burl-coordinator):
  # with no base (both sides added the note under one stable id), `archived`
  # can be the only field that differs, because the copy archived the
  # folder it sits in. The row then asked nothing, and the resolver and
  # the CLI said "the note already holds theirs", which was false: the
  # note holds the flag its place gives it. Settled at the drain, as the
  # with-base example above is: no row, and the flag follows the place.
  it "queues no row for a child both sides added whose only difference is the flag" do
    with_test_db do |home|
      with_scratch_path do |copy_path|
        notes = Burl::Notes.new(home.db)
        folder = notes.create(nil, "Folder", body: "f")
        a = notes.create(nil, "A")
        home.save
        File.copy(home.path, copy_path)
        child = notes.create(folder.id, "Child")
        copy = Burl::Database.open(copy_path)
        begin
          c = Burl::Notes.new(copy.db)
          copied_folder = c.resolve_stable_id(folder.stable_id).not_nil!
          # The same note added on the copy, under the same stable id and
          # place, with no base entry for it on either side.
          added = c.create(copied_folder, "Child")
          copy.db.exec "UPDATE notes SET stable_id = ?, sort_key = ? WHERE id = ?",
            child.stable_id, child.sort_key, added.id
          copy.merkle.rebuild!
          Burl::Archive.archive!(c, copied_folder)
          ap_by_sid(c, child.stable_id).archived?.should be_true
        ensure
          copy.save
          copy.close
        end
        notes.move(folder.id, a.id, notes.next_sort_key(a.id))
        home.save
        home.import_from!(copy_path)
        home.pending_conflicts.map(&.note_stable_id).should eq([folder.stable_id])
        home.pending_conflicts.none?(&.nothing_to_decide?).should be_true
        after = notes.find(child.id).not_nil!
        after.parent_id.should eq(folder.id)
        after.archived?.should eq(ap_inside?(home, after))
      end
    end
  end

  # The other half of the same rule: when the two sides put the note in
  # different places, the place is the question, and the flag goes with it.
  # The row asks both, and the preview names both.
  it "still names the flag in a row both sides added in different places" do
    with_test_db do |home|
      with_scratch_path do |copy_path|
        notes = Burl::Notes.new(home.db)
        folder = notes.create(nil, "Folder", body: "f")
        a = notes.create(nil, "A")
        home.save
        File.copy(home.path, copy_path)
        child = notes.create(a.id, "Child")
        copy = Burl::Database.open(copy_path)
        begin
          c = Burl::Notes.new(copy.db)
          copied_folder = c.resolve_stable_id(folder.stable_id).not_nil!
          added = c.create(copied_folder, "Child")
          copy.db.exec "UPDATE notes SET stable_id = ? WHERE id = ?", child.stable_id, added.id
          copy.merkle.rebuild!
          Burl::Archive.archive!(c, copied_folder)
        ensure
          copy.save
          copy.close
        end
        report = home.import_report(copy_path)
        row = report.blocks.find! { |b| b.kind == "conflict" && b.note_stable_id == child.stable_id }
        row.preview.should contain("parent")
        row.preview.should contain("archived")
      end
    end
  end
end
