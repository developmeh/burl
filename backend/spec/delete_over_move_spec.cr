require "./spec_helper"

# BUG DELETEOVERMOVE (plan 280; SPEC note 1023, I1). When one side deleted
# a note and the other only moved it or reordered it among its siblings,
# the note is deleted, both ways round (Paul, 2026-10-31, on REVIEW 1024:
# "Deletion wins"). Only a change to what the note says keeps it: its
# text, title, guidance, remarks, format, icon or archive flag. Lines
# already work this way, and the whole-folder rule follows the same test.
#
# Every fixture is Folder > Child1, Child2, beside Other, published as a
# copy. "Home" is the notebook that drains; "the copy" is the file coming
# home. Each example checks its own setup before it drains, so a fixture
# that never built its shape cannot pass.

private DM_DEVICE = "delete-over-move-device"

private def dm_family(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      folder = notes.create(nil, "Folder", body: "f")
      notes.create(folder.id, "Child1", body: "c1")
      notes.create(folder.id, "Child2", body: "c2\nsecond\nthird")
      notes.create(nil, "Other", body: "o")
      home.save
      home.publish_copy_to(copy_path)
      yield home, notes, copy_path
    end
  end
end

private def dm_in_copy(copy_path : String, &)
  copy = Burl::Database.open(copy_path)
  begin
    yield copy, Burl::Notes.new(copy.db)
  ensure
    copy.save
    copy.close
  end
end

private def dm_titled?(notes : Burl::Notes, title : String) : Burl::Note?
  notes.all.find { |n| n.title == title }
end

private def dm_titled(notes : Burl::Notes, title : String) : Burl::Note
  dm_titled?(notes, title) || raise "no note titled #{title.inspect}"
end

# Titles of `parent`'s children, in their order.
private def dm_children(notes : Burl::Notes, parent : Burl::Note) : Array(String)
  notes.all.select { |n| n.parent_id == parent.id }.sort_by(&.sort_key).map(&.title)
end

# Moves `title` under Other, and checks it went.
private def dm_move_to_other(notes : Burl::Notes, title : String) : Nil
  other = dm_titled(notes, "Other")
  notes.move(dm_titled(notes, title).id, other.id, notes.next_sort_key(other.id))
  dm_titled(notes, title).parent_id.should eq(other.id)
end

# Puts Child2 above Child1 in Folder, and checks the order changed.
private def dm_reorder(notes : Burl::Notes) : Nil
  first = dm_titled(notes, "Child1")
  child2 = dm_titled(notes, "Child2")
  notes.move(child2.id, child2.parent_id, Burl::SortKey.key_between(nil, first.sort_key, DM_DEVICE))
  dm_children(notes, dm_titled(notes, "Folder")).should eq(["Child2", "Child1"])
end

private def dm_kinds(home : Burl::Database, copy_path : String) : Array({String, String})
  home.import_report(copy_path).notes.map { |c| {c.kind, c.title} }.sort
end

describe "DELETEOVERMOVE: the copy deleted a note home only moved or reordered" do
  it "deletes a note home only moved" do
    dm_family do |home, notes, copy_path|
      dm_move_to_other(notes, "Child1")
      home.save
      dm_in_copy(copy_path) { |_, cn| cn.delete(dm_titled(cn, "Child1").id) }

      dm_kinds(home, copy_path).should eq([{"deleted", "Child1"}])
      home.import_from!(copy_path).conflict_count.should eq(0)
      dm_titled?(notes, "Child1").should be_nil
      dm_children(notes, dm_titled(notes, "Folder")).should eq(["Child2"])
    end
  end

  it "deletes a note home only reordered among its siblings" do
    dm_family do |home, notes, copy_path|
      dm_reorder(notes)
      home.save
      dm_in_copy(copy_path) { |_, cn| cn.delete(dm_titled(cn, "Child2").id) }

      dm_kinds(home, copy_path).should eq([{"deleted", "Child2"}])
      home.import_from!(copy_path).conflict_count.should eq(0)
      dm_titled?(notes, "Child2").should be_nil
    end
  end

  # The positive control: the same move, plus a change to what the note
  # says, still keeps it.
  it "keeps a note home moved and also edited" do
    dm_family do |home, notes, copy_path|
      dm_move_to_other(notes, "Child1")
      notes.rename(dm_titled(notes, "Child1").id, "Child1 renamed")
      home.save
      dm_in_copy(copy_path) { |_, cn| cn.delete(dm_titled(cn, "Child1").id) }

      dm_kinds(home, copy_path).should eq([] of {String, String})
      home.import_from!(copy_path).conflict_count.should eq(0)
      dm_titled(notes, "Child1 renamed").parent_id.should eq(dm_titled(notes, "Other").id)
    end
  end

  it "deletes the folder with everything under it when home only reordered a note in it" do
    dm_family do |home, notes, copy_path|
      dm_reorder(notes)
      home.save
      dm_in_copy(copy_path) do |_, cn|
        cn.delete(dm_titled(cn, "Folder").id)
        dm_titled?(cn, "Child2").should be_nil
      end

      dm_kinds(home, copy_path).should eq([{"deleted", "Child1"}, {"deleted", "Child2"}, {"deleted", "Folder"}])
      home.import_from!(copy_path).conflict_count.should eq(0)
      %w[Folder Child1 Child2].each { |t| dm_titled?(notes, t).should be_nil }
    end
  end

  it "deletes the folder with everything under it when home only moved the folder" do
    dm_family do |home, notes, copy_path|
      dm_move_to_other(notes, "Folder")
      home.save
      dm_in_copy(copy_path) { |_, cn| cn.delete(dm_titled(cn, "Folder").id) }

      dm_kinds(home, copy_path).should eq([{"deleted", "Child1"}, {"deleted", "Child2"}, {"deleted", "Folder"}])
      home.import_from!(copy_path).conflict_count.should eq(0)
      %w[Folder Child1 Child2].each { |t| dm_titled?(notes, t).should be_nil }
    end
  end
end

describe "DELETEOVERMOVE: home deleted a note the copy only moved or reordered" do
  it "leaves deleted a note the copy only moved" do
    dm_family do |home, notes, copy_path|
      notes.delete(dm_titled(notes, "Child1").id)
      home.save
      dm_in_copy(copy_path) { |_, cn| dm_move_to_other(cn, "Child1") }

      dm_kinds(home, copy_path).should eq([] of {String, String})
      home.import_from!(copy_path).conflict_count.should eq(0)
      dm_titled?(notes, "Child1").should be_nil
    end
  end

  it "leaves deleted a note the copy only reordered among its siblings" do
    dm_family do |home, notes, copy_path|
      notes.delete(dm_titled(notes, "Child2").id)
      home.save
      dm_in_copy(copy_path) { |_, cn| dm_reorder(cn) }

      dm_kinds(home, copy_path).should eq([] of {String, String})
      home.import_from!(copy_path).conflict_count.should eq(0)
      dm_titled?(notes, "Child2").should be_nil
    end
  end

  it "leaves the folder deleted when the copy only reordered a note in it" do
    dm_family do |home, notes, copy_path|
      notes.delete(dm_titled(notes, "Folder").id)
      dm_titled?(notes, "Child1").should be_nil
      home.save
      dm_in_copy(copy_path) { |_, cn| dm_reorder(cn) }

      dm_kinds(home, copy_path).should eq([] of {String, String})
      home.import_from!(copy_path).conflict_count.should eq(0)
      %w[Folder Child1 Child2].each { |t| dm_titled?(notes, t).should be_nil }
    end
  end

  # The positive control, this way round.
  it "brings the note back when the copy moved it and also edited it" do
    dm_family do |home, notes, copy_path|
      notes.delete(dm_titled(notes, "Child1").id)
      home.save
      dm_in_copy(copy_path) do |_, cn|
        dm_move_to_other(cn, "Child1")
        cn.rename(dm_titled(cn, "Child1").id, "Child1 renamed")
      end

      dm_kinds(home, copy_path).should eq([{"created", "Child1 renamed"}])
      home.import_from!(copy_path).conflict_count.should eq(0)
      dm_titled(notes, "Child1 renamed").parent_id.should eq(dm_titled(notes, "Other").id)
    end
  end
end

# The lines' mirror of `import_spec`'s "357: a block deleted at home and
# reordered on the copy still stays deleted", which no example named.
describe "DELETEOVERMOVE: lines" do
  it "removes a line the copy deleted and home only reordered" do
    dm_family do |home, notes, copy_path|
      sids = Burl::Blocks.new(home.db).of(dm_titled(notes, "Child2").id).map(&.stable_id)
      dm_in_copy(copy_path) { |copy, _| Burl::Blocks.new(copy.db).delete(sids[2]) }
      blocks = Burl::Blocks.new(home.db)
      rows = blocks.of(dm_titled(notes, "Child2").id)
      blocks.reorder(sids[2], after: nil, before: rows[0].ordinal)
      dm_titled(notes, "Child2").body.should eq("third\nc2\nsecond")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(0)
      dm_titled(notes, "Child2").body.should eq("c2\nsecond")
    end
  end
end
