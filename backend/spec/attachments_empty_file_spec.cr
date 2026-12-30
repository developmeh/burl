require "./spec_helper"

# EMPTY-FILE (note 3219 E2): `Attachments#add` with `Bytes.empty` stopped
# with `NOT NULL constraint failed: sqlar.data`, because a slice with no
# pointer is bound as NULL. A file read from disk gives a slice that has
# one, so attaching an empty file by its path already worked.

private def empty : Bytes
  Bytes.empty
end

private def with_note(&)
  with_test_db do |db|
    note = Burl::Notes.new(db.db).create(nil, "Root")
    yield db, Burl::Attachments.new(db.db), note.id
  end
end

private def held(attachments : Burl::Attachments, note_id : Int64) : Array({String, Int64, Bool, Int32})
  attachments.list(note_id).map do |a|
    {a.filename, a.size || -1_i64, a.absent?, attachments.open_bytes(a).size}
  end
end

describe "a file of no bytes" do
  it "attaches from bytes and reads back as present and empty" do
    with_note do |_db, attachments, id|
      attachments.add(id, "empty.txt", empty, "text/plain")
      held(attachments, id).should eq([{"empty.txt", 0_i64, false, 0}])
    end
  end

  it "attaches from a path" do
    with_note do |_db, attachments, id|
      with_scratch_path do |path|
        File.write(path, "")
        attachments.add_file(id, path, link_threshold_mb: 1, filename: "empty.txt")
      end
      held(attachments, id).should eq([{"empty.txt", 0_i64, false, 0}])
    end
  end

  it "is put onto a second note" do
    with_note do |db, attachments, id|
      other = Burl::Notes.new(db.db).create(nil, "Other").id
      attachment = attachments.add(id, "empty.txt", empty)
      attachments.attach_copy(attachment, other)
      held(attachments, other).should eq([{"empty.txt", 0_i64, false, 0}])
    end
  end

  it "drains into home from a copy that attached it" do
    with_test_db do |home|
      note = Burl::Notes.new(home.db).create(nil, "Trip", body: "one")
      home.save
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        begin
          Burl::Attachments.new(copy.db).add(note.id, "empty.txt", empty)
          copy.save
        ensure
          copy.close
        end
        home.import_from!(copy_path)
        held(Burl::Attachments.new(home.db), note.id).should eq([{"empty.txt", 0_i64, false, 0}])
      end
    end
  end
end
