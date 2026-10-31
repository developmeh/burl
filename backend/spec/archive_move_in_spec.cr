require "./spec_helper"
require "../src/burl/mcp"

# A live note moved or restored into the Archive is refused, as creating
# one there is (Paul, plan 280, 2026-10-31: "Refuse it"). Archiving a
# folder makes everything under it read-only (#564), so a live note that
# arrived afterwards would be the one editable note in it.
#
# Each refusal is asserted on what the write would have changed -- the
# note's parent and hash, or whether the row exists -- with a control
# showing the same call lands when the destination is outside.

# Folder (archived, in the section) and Loose, a live root note.
private def move_in_fixture(db : Burl::Database) : {Burl::Notes, Burl::Note, Burl::Note}
  notes = Burl::Notes.new(db.db)
  folder = notes.create(nil, "Folder")
  loose = notes.create(nil, "Loose", body: "loose")
  Burl::Archive.archive!(notes, folder.id)
  # Setup control: the folder is archived, the note is live.
  notes.find(folder.id).not_nil!.archived?.should be_true
  notes.find(loose.id).not_nil!.archived?.should be_false
  {notes, notes.find(folder.id).not_nil!, loose}
end

# The state a file archived before #564 holds: an archived folder in the
# section with a live child. Made through a drain's handle, the way such
# a row arrives now.
private def legacy_folder(db : Burl::Database, notes : Burl::Notes) : {Burl::Note, Burl::Note}
  raw = Burl::Notes.new(db.db, bypass: Burl::ReadOnly::Bypass::Drain)
  folder = notes.create(nil, "Old folder")
  child = notes.create(folder.id, "Old child", body: "old")
  section = notes.archive_section!
  raw.move(folder.id, section.id, notes.next_sort_key(section.id))
  raw.set_archived(folder.id, true)
  {notes.find(folder.id).not_nil!, notes.find(child.id).not_nil!}
end

private def place(notes : Burl::Notes, id : Int64) : {Int64?, String?}
  {notes.find(id).try(&.parent_id), notes.find_with_hash(id).try(&.[1])}
end

describe "plan 280: a live note moved into the Archive" do
  it "is refused at the section's top level, under an archived note, and under a live note inside" do
    with_test_db do |db|
      notes, folder, loose = move_in_fixture(db)
      section = notes.archive_section!
      _, old_child = legacy_folder(db, notes)
      before = place(notes, loose.id)

      {section.id, folder.id, old_child.id}.each do |dest|
        ex = expect_raises(Burl::ReadOnly::Refused) do
          notes.move(loose.id, dest, notes.next_sort_key(dest))
        end
        ex.message.not_nil!.should contain("no live note can be moved inside the Archive")
        ex.write.should be_nil
        ex.entry.should eq(Burl::ReadOnly::Entry::Move)
        place(notes, loose.id).should eq(before)
      end
      notes.find(loose.id).not_nil!.archived?.should be_false
    end
  end

  it "still moves anywhere outside the Archive" do
    with_test_db do |db|
      notes, _, loose = move_in_fixture(db)
      other = notes.create(nil, "Other")
      notes.move(loose.id, other.id, notes.next_sort_key(other.id))
      notes.find(loose.id).not_nil!.parent_id.should eq(other.id)
    end
  end

  # The one way in: the move and the flag in one call.
  it "enters by archive_into!, which flags it" do
    with_test_db do |db|
      notes, folder, loose = move_in_fixture(db)
      notes.archive_into!(loose.id, folder.id, notes.next_sort_key(folder.id))
      moved = notes.find(loose.id).not_nil!
      moved.parent_id.should eq(folder.id)
      moved.archived?.should be_true
    end
  end

  it "is refused over the MCP, with the move left undone" do
    with_test_db do |db|
      notes, folder, loose = move_in_fixture(db)
      tools = Burl::MCP::Tools.new(notes, db)
      before = place(notes, loose.id)
      expect_raises(Exception, /moved inside the Archive/) do
        tools.call("burl_note_move", JSON.parse(%({"id":#{loose.id},"parent_id":#{folder.id}})))
      end
      place(notes, loose.id).should eq(before)
    end
  end
end

describe "plan 280: a live note restored into the Archive" do
  # Deleted while its folder was live; the folder was archived after.
  it "is refused by Notes#restore, and the row stays gone" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      # The section first: SQLite reuses the highest deleted id, and the
      # section made by the archive below would otherwise take the row's.
      notes.archive_section!
      folder = notes.create(nil, "Folder")
      gone = notes.create(folder.id, "Gone", body: "gone")
      blocks = Burl::Blocks.new(db.db).of(gone.id)
      notes.delete(gone.id)
      Burl::Archive.archive!(notes, folder.id)

      ex = expect_raises(Burl::ReadOnly::Refused) { notes.restore(gone, blocks: blocks) }
      ex.message.not_nil!.should contain("no live note can be restored inside the Archive")
      ex.entry.should eq(Burl::ReadOnly::Entry::Restore)
      notes.find(gone.id).should be_nil
    end
  end

  it "is put back by Notes#restore when the folder is live" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      folder = notes.create(nil, "Folder")
      gone = notes.create(folder.id, "Gone", body: "gone")
      blocks = Burl::Blocks.new(db.db).of(gone.id)
      notes.delete(gone.id)
      notes.restore(gone, blocks: blocks).parent_id.should eq(folder.id)
    end
  end

  # One window for the batch: a second top row refused leaves the first
  # one not put back either.
  it "puts back none of a batch whose second top row is refused" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      outside = notes.create(nil, "Outside")
      notes.archive_section!
      folder = notes.create(nil, "Folder")
      inside = notes.create(folder.id, "Inside")
      rows = [outside, inside]
      notes.delete(outside.id)
      notes.delete(inside.id)
      Burl::Archive.archive!(notes, folder.id)

      expect_raises(Burl::ReadOnly::Refused) { notes.restore_subtree(rows, {} of Int64 => Array(Burl::Blocks::Block)) }
      notes.find(outside.id).should be_nil
      notes.find(inside.id).should be_nil
    end
  end

  # A folder archived before #564 has live children. Undoing its delete
  # replays rows that were consistent a moment before, so only the top
  # row is asked, and it is archived.
  it "puts back an old archived folder with its live child" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      folder, child = legacy_folder(db, notes)
      rows = [folder] + notes.subtree(folder.id, Int32::MAX)
      blocks = notes.subtree_blocks(folder.id).group_by(&.note_id)
      rows.map(&.id).should eq([folder.id, child.id])
      notes.delete(folder.id)

      notes.restore_subtree(rows, blocks)
      back = notes.find(child.id).not_nil!
      back.parent_id.should eq(folder.id)
      back.archived?.should be_false
      notes.find(folder.id).not_nil!.archived?.should be_true
    end
  end

  it "is refused over the MCP, and the deleted note stays gone" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      tools = Burl::MCP::Tools.new(notes, db)
      notes.archive_section!
      folder = notes.create(nil, "Folder")
      gone = notes.create(folder.id, "Gone", body: "gone")
      payload = tools.call("burl_note_delete", JSON.parse(%({"id":#{gone.id}})))
      Burl::Archive.archive!(notes, folder.id)

      expect_raises(Exception, /restored inside the Archive/) do
        tools.call("burl_note_restore", JSON.parse(payload))
      end
      notes.find(gone.id).should be_nil
    end
  end

  # Two deletes' payloads as one restore: the second top row is refused,
  # and the window puts the first back no more than the second.
  it "puts back none of a payload whose second top row is refused over the MCP" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      tools = Burl::MCP::Tools.new(notes, db)
      notes.archive_section!
      outside = notes.create(nil, "Outside")
      folder = notes.create(nil, "Folder")
      inside = notes.create(folder.id, "Inside")
      first = JSON.parse(tools.call("burl_note_delete", JSON.parse(%({"id":#{outside.id}}))))
      second = JSON.parse(tools.call("burl_note_delete", JSON.parse(%({"id":#{inside.id}}))))
      Burl::Archive.archive!(notes, folder.id)
      payload = {
        "notes"  => first["notes"].as_a + second["notes"].as_a,
        "blocks" => first["blocks"].as_a + second["blocks"].as_a,
      }.to_json

      expect_raises(Exception, /restored inside the Archive/) do
        tools.call("burl_note_restore", JSON.parse(payload))
      end
      notes.find(outside.id).should be_nil
      notes.find(inside.id).should be_nil
    end
  end
end
