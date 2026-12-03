require "./spec_helper"

# The Deleted section (plan 285 DELETEGUARD D1; REVIEW 2060 Q2 and Q3):
# a delete moves the note into Deleted whole, flagged and read-only, and
# only a delete from inside Deleted, or emptying it, removes anything.

# "Parent" with a child and an attachment, and "Other", in a fresh
# notebook. Yields the notes and the two ids.
private def dl_world(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    parent = notes.create(nil, "Parent", "body")
    child = notes.create(parent.id, "Child", "body")
    notes.attachments.add(parent.id, "a.txt", "hi".to_slice)
    notes.create(nil, "Other", "body")
    yield db, notes, parent.id, child.id
  end
end

private def dl_history_reasons(db : Burl::Database) : Array(String)
  db.db.query_all("SELECT reason FROM merkle_roots WHERE kind = 'history' AND reason IS NOT NULL", as: String)
end

private def dl_titled(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find { |n| n.title == title }.not_nil!
end

describe Burl::Deleted do
  it "moves a note and its subtree into Deleted, flagged, with its attachment" do
    dl_world do |_db, notes, parent, child|
      Burl::Deleted.trash!(notes, parent)

      section = notes.find(notes.resolve_stable_id(Burl::Deleted::SECTION_STABLE_ID).not_nil!).not_nil!
      section.title.should eq("Deleted")
      section.parent_id.should be_nil
      section.archived?.should be_false
      notes.find(parent).not_nil!.parent_id.should eq(section.id)
      notes.find(parent).not_nil!.archived?.should be_true
      notes.find(child).not_nil!.archived?.should be_true
      notes.attachments.list(parent).map(&.filename).should eq(["a.txt"])

      Burl::Deleted.deleted?(notes, parent).should be_true
      Burl::Deleted.deleted?(notes, child).should be_true
      Burl::Deleted.deleted?(notes, section.id).should be_false
      # The parent and the child under it: every note, not every delete.
      Burl::Deleted.count(notes).should eq(2)
    end
  end

  it "names a history point for the tree as it was, as a delete does" do
    dl_world do |db, notes, parent, _child|
      stable_id = notes.find(parent).not_nil!.stable_id
      Burl::Deleted.trash!(notes, parent)
      dl_history_reasons(db).should contain("delete #{stable_id}")
    end
  end

  it "refuses an edit to a deleted note, as to an archived one" do
    dl_world do |_db, notes, parent, child|
      Burl::Deleted.trash!(notes, parent)
      expect_raises(Burl::ReadOnly::Refused) { notes.set_body(child, "edited") }
    end
  end

  it "refuses a new note under Deleted" do
    dl_world do |_db, notes, parent, _child|
      Burl::Deleted.trash!(notes, parent)
      section = notes.resolve_stable_id(Burl::Deleted::SECTION_STABLE_ID).not_nil!
      expect_raises(Burl::ReadOnly::Refused) { notes.create(section, "Sneaked in") }
    end
  end

  it "puts a trashed note back where it was, editable, on untrash" do
    dl_world do |_db, notes, parent, child|
      before = notes.find(parent).not_nil!
      trashed = Burl::Deleted.trash!(notes, parent)
      Burl::Deleted.untrash!(notes, trashed)

      after = notes.find(parent).not_nil!
      after.parent_id.should eq(before.parent_id)
      after.sort_key.should eq(before.sort_key)
      after.archived?.should be_false
      notes.find(child).not_nil!.archived?.should be_false
      Burl::Deleted.deleted?(notes, parent).should be_false
      notes.set_body(child, "editable again")
    end
  end

  it "trashes an archived note and puts it back into the Archive, still archived" do
    dl_world do |_db, notes, parent, child|
      Burl::Archive.archive!(notes, parent)
      archive_id = notes.archive_section!.id
      trashed = Burl::Deleted.trash!(notes, parent)
      Burl::Deleted.deleted?(notes, parent).should be_true
      trashed.flagged.should be_empty

      Burl::Deleted.untrash!(notes, trashed)
      notes.find(parent).not_nil!.parent_id.should eq(archive_id)
      notes.find(parent).not_nil!.archived?.should be_true
      notes.find(child).not_nil!.archived?.should be_true
    end
  end

  it "refuses to trash a note already in Deleted, and purges only one that is" do
    dl_world do |_db, notes, parent, child|
      other = notes.all.find { |n| n.title == "Other" }.not_nil!.id
      expect_raises(Burl::Deleted::Error) { Burl::Deleted.purge!(notes, other) }
      notes.find(other).should_not be_nil

      Burl::Deleted.trash!(notes, parent)
      expect_raises(Burl::Deleted::Error) { Burl::Deleted.trash!(notes, child) }
      Burl::Deleted.purge!(notes, child)
      notes.find(child).should be_nil
      notes.find(parent).should_not be_nil
    end
  end

  it "empties Deleted for good, counting every note, and keeps the section" do
    dl_world do |_db, notes, parent, child|
      other = notes.all.find { |n| n.title == "Other" }.not_nil!.id
      Burl::Deleted.trash!(notes, parent)
      Burl::Deleted.trash!(notes, other)
      Burl::Deleted.count(notes).should eq(3)

      Burl::Deleted.empty!(notes).should eq(3)
      notes.find(parent).should be_nil
      notes.find(child).should be_nil
      notes.find(other).should be_nil
      notes.resolve_stable_id(Burl::Deleted::SECTION_STABLE_ID).should_not be_nil
      Burl::Deleted.count(notes).should eq(0)
    end
  end
end

# Restore, in a later session than the delete: the old place is read from
# the `delete <stable_id>` history point, not from anything the trash
# returned.
describe "Burl::Deleted.restore!" do
  it "puts a note back under its old parent, at its old sort key, editable" do
    dl_world do |_db, notes, parent, child|
      before = notes.find(child).not_nil!
      Burl::Deleted.trash!(notes, child)
      restored = Burl::Deleted.restore!(notes, child)

      restored.parent_id.should eq(parent)
      restored.parent_title.should eq("Parent")
      after = notes.find(child).not_nil!
      after.parent_id.should eq(parent)
      after.sort_key.should eq(before.sort_key)
      after.archived?.should be_false
      notes.set_body(child, "editable again")
    end
  end

  it "puts a note at the top when its old parent was deleted for good" do
    dl_world do |_db, notes, parent, child|
      Burl::Deleted.trash!(notes, child)
      Burl::Deleted.trash!(notes, parent)
      Burl::Deleted.purge!(notes, parent)
      restored = Burl::Deleted.restore!(notes, child)
      restored.parent_id.should be_nil
      notes.find(child).not_nil!.parent_id.should be_nil
      notes.find(child).not_nil!.archived?.should be_false
    end
  end

  it "puts a note at the top when its old parent is itself in Deleted" do
    dl_world do |_db, notes, parent, child|
      Burl::Deleted.trash!(notes, child)
      Burl::Deleted.trash!(notes, parent)
      Burl::Deleted.restore!(notes, child).parent_id.should be_nil
    end
  end

  it "puts a note that was archived back into the Archive, still archived" do
    dl_world do |_db, notes, parent, child|
      Burl::Archive.archive!(notes, parent)
      archive_id = notes.archive_section!.id
      Burl::Deleted.trash!(notes, parent)
      Burl::Deleted.restore!(notes, parent).parent_id.should eq(archive_id)
      notes.find(parent).not_nil!.archived?.should be_true
      notes.find(child).not_nil!.archived?.should be_true
    end
  end

  it "refuses a note below the top of Deleted" do
    dl_world do |_db, notes, parent, child|
      Burl::Deleted.trash!(notes, parent)
      expect_raises(Burl::Deleted::Error) { Burl::Deleted.restore!(notes, child) }
    end
  end
end

# A saved view is no note anywhere but at the top of Deleted, where it
# must be one so Restore and a for-good Delete can reach it.
describe "a view in Deleted" do
  it "is a note in the tree and its section's children, and is not a view, until restored" do
    dl_world do |_db, notes, _parent, _child|
      view = notes.create(nil, "View", "burl", format: Burl::Note::VIEW_FORMAT)
      notes.views.map(&.id).should contain(view.id)
      notes.all.map(&.id).should_not contain(view.id)

      Burl::Deleted.trash!(notes, view.id)
      section = notes.resolve_stable_id(Burl::Deleted::SECTION_STABLE_ID).not_nil!
      notes.views.map(&.id).should_not contain(view.id)
      notes.all.map(&.id).should contain(view.id)
      notes.children(section).map(&.id).should eq([view.id])

      Burl::Deleted.restore!(notes, view.id)
      notes.views.map(&.id).should contain(view.id)
      notes.all.map(&.id).should_not contain(view.id)
      notes.children(nil).map(&.id).should_not contain(view.id)
    end
  end
end

# A drain sets each note's archived flag from where it sits
# (`Archive.misplaced`). A deleted note must arrive flagged, and stay
# flagged when the section itself is what the drain touched.
describe "Burl::Deleted across a drain" do
  it "carries a trash home: under Deleted, flagged" do
    with_test_db do |home|
      with_scratch_path do |copy_path|
        notes = Burl::Notes.new(home.db)
        notes.create(nil, "Alpha", "one")
        home.save
        home.publish_copy_to(copy_path)

        copy = Burl::Database.open(copy_path)
        begin
          cnotes = Burl::Notes.new(copy.db)
          Burl::Deleted.trash!(cnotes, dl_titled(copy, "Alpha").id)
        ensure
          copy.save
          copy.close
        end

        home.import_from!(copy_path).conflict_count.should eq(0)
        alpha = dl_titled(home, "Alpha")
        Burl::Deleted.deleted?(notes, alpha.id).should be_true
        alpha.archived?.should be_true
      end
    end
  end

  # A drain settles the flag only for the notes it created or reparented,
  # so the copy moves the section itself and nothing in it: only the
  # section is settled, and it must answer nothing for its notes.
  it "keeps a deleted note flagged when a drain moves only the section" do
    with_test_db do |home|
      with_scratch_path do |copy_path|
        notes = Burl::Notes.new(home.db)
        notes.create(nil, "Alpha", "one")
        notes.create(nil, "Holder", "two")
        Burl::Deleted.trash!(notes, dl_titled(home, "Alpha").id)
        home.save
        home.publish_copy_to(copy_path)

        copy = Burl::Database.open(copy_path)
        begin
          cnotes = Burl::Notes.new(copy.db)
          section = cnotes.resolve_stable_id(Burl::Deleted::SECTION_STABLE_ID).not_nil!
          holder = dl_titled(copy, "Holder").id
          cnotes.move(section, holder, cnotes.next_sort_key(holder))
        ensure
          copy.save
          copy.close
        end

        home.import_from!(copy_path).conflict_count.should eq(0)
        section = notes.resolve_stable_id(Burl::Deleted::SECTION_STABLE_ID).not_nil!
        notes.find(section).not_nil!.parent_id.should eq(dl_titled(home, "Holder").id)
        dl_titled(home, "Alpha").archived?.should be_true
      end
    end
  end
end
