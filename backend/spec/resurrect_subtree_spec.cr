require "./spec_helper"

# BUG RESURRECTSUBTREE (plan 280; SPEC note 1023, I2). When one side
# deletes a folder and the other side edits the folder or anything under
# it, the whole folder comes back, every note under it, where it was
# (Paul, 2026-10-31, on REVIEW 1024 item 2: "Whole folder comes back").
# ADR-0016 section 6 keeps an edit over a deletion because "resurrecting
# a subtree is recoverable and the alternative is not"; bringing back only
# the edited note loses the notes beside it, with nothing said.
#
# Every fixture is Grand > Folder > Child1, Child2, published as a copy.
# "Home" is the notebook that drains; "the copy" is the file coming home.
# Each example checks its own setup on the side that changed before it
# drains, so a fixture that never built its shape cannot pass.

private def with_family(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      grand = notes.create(nil, "Grand")
      folder = notes.create(grand.id, "Folder", body: "f")
      notes.create(folder.id, "Child1", body: "c1")
      notes.create(folder.id, "Child2", body: "c2")
      notes.create(nil, "Elsewhere", body: "e")
      home.save
      home.publish_copy_to(copy_path)
      yield home, notes, copy_path
    end
  end
end

private def in_copy(copy_path : String, &)
  copy = Burl::Database.open(copy_path)
  begin
    yield copy, Burl::Notes.new(copy.db)
  ensure
    copy.save
    copy.close
  end
end

private def titled?(notes : Burl::Notes, title : String) : Burl::Note?
  notes.all.find { |n| n.title == title }
end

private def titled(notes : Burl::Notes, title : String) : Burl::Note
  titled?(notes, title) || raise "no note titled #{title.inspect}"
end

private def set_first_line(db : Burl::Database, note : Burl::Note, text : String) : Nil
  blocks = Burl::Blocks.new(db.db)
  blocks.set_text(blocks.of(note.id).first.stable_id, text)
end

# Titles of `parent`'s children, in their order.
private def children_of(notes : Burl::Notes, parent : Burl::Note) : Array(String)
  notes.all.select { |n| n.parent_id == parent.id }.sort_by(&.sort_key).map(&.title)
end

private def delete_folder(notes : Burl::Notes) : Nil
  notes.delete(titled(notes, "Folder").id)
  titled?(notes, "Child1").should be_nil
end

describe "RESURRECTSUBTREE: home deleted the folder, the copy edited inside it" do
  it "brings the whole folder back when the copy renamed the folder" do
    with_family do |home, notes, copy_path|
      delete_folder(notes)
      home.save
      in_copy(copy_path) do |_, cn|
        cn.rename(titled(cn, "Folder").id, "Folder renamed")
      end

      report = home.import_report(copy_path)
      created = report.notes.select(&.kind.==("created")).map(&.title).sort
      created.should eq(["Child1", "Child2", "Folder renamed"])

      home.import_from!(copy_path).conflict_count.should eq(0)
      folder = titled(notes, "Folder renamed")
      folder.parent_id.should eq(titled(notes, "Grand").id)
      children_of(notes, folder).should eq(["Child1", "Child2"])
      titled(notes, "Child1").body.should eq("c1")
      titled(notes, "Child2").body.should eq("c2")
    end
  end

  it "brings the whole folder back when the copy edited one child" do
    with_family do |home, notes, copy_path|
      delete_folder(notes)
      home.save
      in_copy(copy_path) do |copy, cn|
        set_first_line(copy, titled(cn, "Child1"), "c1 edited")
      end

      home.import_from!(copy_path).conflict_count.should eq(0)
      folder = titled(notes, "Folder")
      folder.parent_id.should eq(titled(notes, "Grand").id)
      children_of(notes, folder).should eq(["Child1", "Child2"])
      titled(notes, "Child1").body.should eq("c1 edited")
      titled(notes, "Child2").body.should eq("c2")
    end
  end

  it "brings the whole folder back when the copy added a note inside it" do
    with_family do |home, notes, copy_path|
      delete_folder(notes)
      home.save
      in_copy(copy_path) do |_, cn|
        cn.create(titled(cn, "Folder").id, "Added in the copy", body: "new")
      end

      home.import_from!(copy_path).conflict_count.should eq(0)
      children_of(notes, titled(notes, "Folder")).should eq(["Child1", "Child2", "Added in the copy"])
    end
  end

  it "brings back everything under the note home deleted, however deep the edit" do
    with_family do |home, notes, copy_path|
      notes.delete(titled(notes, "Grand").id)
      home.save
      titled?(notes, "Folder").should be_nil
      in_copy(copy_path) do |copy, cn|
        set_first_line(copy, titled(cn, "Child2"), "c2 edited")
      end

      home.import_from!(copy_path)
      grand = titled(notes, "Grand")
      grand.parent_id.should be_nil
      children_of(notes, grand).should eq(["Folder"])
      children_of(notes, titled(notes, "Folder")).should eq(["Child1", "Child2"])
    end
  end

  # A folder brought back into a folder home has archived since arrives
  # read-only with the rest of the archive: CASCADEDRAIN's settle covers
  # every note a drain creates, and a folder brought back whole is created.
  it "flags a folder it brings back inside a folder home archived" do
    with_family do |home, notes, copy_path|
      delete_folder(notes)
      notes.archive_section!
      Burl::Archive.archive!(notes, titled(notes, "Grand").id)
      home.save
      titled(notes, "Grand").archived?.should be_true
      in_copy(copy_path) do |copy, cn|
        set_first_line(copy, titled(cn, "Child1"), "c1 edited")
      end

      home.import_from!(copy_path)
      folder = titled(notes, "Folder")
      folder.parent_id.should eq(titled(notes, "Grand").id)
      children_of(notes, folder).should eq(["Child1", "Child2"])
      %w[Folder Child1 Child2].each { |t| titled(notes, t).archived?.should be_true }
    end
  end

  it "leaves deleted a note the copy deleted itself" do
    with_family do |home, notes, copy_path|
      delete_folder(notes)
      home.save
      in_copy(copy_path) do |_, cn|
        cn.delete(titled(cn, "Child2").id)
        cn.rename(titled(cn, "Folder").id, "Folder renamed")
      end

      home.import_from!(copy_path)
      children_of(notes, titled(notes, "Folder renamed")).should eq(["Child1"])
      titled?(notes, "Child2").should be_nil
    end
  end

  it "leaves the folder deleted when the copy changed nothing under it" do
    with_family do |home, notes, copy_path|
      delete_folder(notes)
      home.save
      in_copy(copy_path) do |copy, cn|
        set_first_line(copy, titled(cn, "Elsewhere"), "e edited")
      end

      home.import_from!(copy_path)
      titled(notes, "Elsewhere").body.should eq("e edited")
      %w[Folder Child1 Child2].each { |t| titled?(notes, t).should be_nil }
    end
  end
end

describe "RESURRECTSUBTREE: the copy deleted the folder, home edited inside it" do
  it "deletes nothing under the folder when home edited one child" do
    with_family do |home, notes, copy_path|
      set_first_line(home, titled(notes, "Child1"), "c1 edited")
      home.save
      in_copy(copy_path) do |_, cn|
        cn.delete(titled(cn, "Folder").id)
        titled?(cn, "Child2").should be_nil
      end

      report = home.import_report(copy_path)
      report.notes.select(&.kind.==("deleted")).should be_empty
      # The preview is the one place a person learns the copy's deletion
      # did not happen, so it says why, once, for the folder.
      report.notes.select(&.kind.==("kept")).map(&.title)
        .should eq(["Folder -- the copy deleted it; something under it changed here"])

      home.import_from!(copy_path).conflict_count.should eq(0)
      folder = titled(notes, "Folder")
      folder.parent_id.should eq(titled(notes, "Grand").id)
      children_of(notes, folder).should eq(["Child1", "Child2"])
      titled(notes, "Child1").body.should eq("c1 edited")
    end
  end

  it "deletes nothing under the folder when home renamed the folder" do
    with_family do |home, notes, copy_path|
      notes.rename(titled(notes, "Folder").id, "Folder renamed")
      home.save
      in_copy(copy_path) do |_, cn|
        cn.delete(titled(cn, "Folder").id)
      end

      home.import_from!(copy_path)
      children_of(notes, titled(notes, "Folder renamed")).should eq(["Child1", "Child2"])
    end
  end

  it "deletes nothing under the folder when home added a note inside it" do
    with_family do |home, notes, copy_path|
      notes.create(titled(notes, "Folder").id, "Added at home", body: "new")
      home.save
      in_copy(copy_path) do |_, cn|
        cn.delete(titled(cn, "Folder").id)
      end

      home.import_from!(copy_path)
      children_of(notes, titled(notes, "Folder")).should eq(["Child1", "Child2", "Added at home"])
    end
  end

  it "leaves deleted a note home deleted itself" do
    with_family do |home, notes, copy_path|
      notes.delete(titled(notes, "Child2").id)
      set_first_line(home, titled(notes, "Child1"), "c1 edited")
      home.save
      in_copy(copy_path) do |_, cn|
        cn.delete(titled(cn, "Folder").id)
      end

      home.import_from!(copy_path)
      children_of(notes, titled(notes, "Folder")).should eq(["Child1"])
    end
  end

  it "deletes the folder when home changed nothing under it" do
    with_family do |home, notes, copy_path|
      set_first_line(home, titled(notes, "Elsewhere"), "e edited")
      home.save
      in_copy(copy_path) do |_, cn|
        cn.delete(titled(cn, "Folder").id)
      end

      report = home.import_report(copy_path)
      report.notes.select(&.kind.==("deleted")).map(&.title).sort.should eq(["Child1", "Child2", "Folder"])
      report.notes.select(&.kind.==("kept")).should be_empty
      home.import_from!(copy_path)
      %w[Folder Child1 Child2].each { |t| titled?(notes, t).should be_nil }
    end
  end
end
