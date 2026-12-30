require "./spec_helper"

# FILL-ON-DROP (note 3219 E2): in a copy without attachments, attaching the
# very file whose entry says its contents are not here puts them into that
# entry. It was refused: "This note already has a file named ...".

private def contents(size : Int32) : Bytes
  Bytes.new(size) { |i| (i % 7).to_u8 }
end

# A notebook whose note holds `bytes` as `report.txt`, stripped of them.
# Yields it with the note's id and a file holding `bytes`.
private def with_stripped(bytes : Bytes, &)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    note = Burl::Notes.new(db.db).create(nil, "Trip").id
    Burl::Attachments.new(db.db).add(note, "report.txt", bytes, "text/plain")
    db.save
    db.close
    Burl::Strip.apply!(path)
    db = Burl::Database.open(path)
    begin
      with_scratch_path do |file|
        File.write(file, bytes)
        yield db, note, file
      end
    ensure
      db.close
    end
  end
end

private def entries(attachments : Burl::Attachments, note_id : Int64) : Array({String, Burl::Attachment::Kind, Bool})
  attachments.list(note_id).map { |a| {a.filename, a.kind, a.absent?} }
end

private def filled : Array({String, Burl::Attachment::Kind, Bool})
  [{"report.txt", Burl::Attachment::Kind::Chunked, false}]
end

private def missing : Array({String, Burl::Attachment::Kind, Bool})
  [{"report.txt", Burl::Attachment::Kind::Chunked, true}]
end

describe "attaching the file an entry is missing" do
  it "fills the entry when the file is attached from a path" do
    with_stripped(contents(4000)) do |db, note, file|
      attachments = Burl::Attachments.new(db.db)
      entries(attachments, note).should eq(missing)

      attached = attachments.add_file(note, file, link_threshold_mb: 1, filename: "report.txt")

      entries(attachments, note).should eq(filled)
      attachments.open_bytes(attached).should eq(contents(4000))
    end
  end

  it "fills the entry when the bytes are in hand" do
    with_stripped(contents(4000)) do |db, note, _file|
      attachments = Burl::Attachments.new(db.db)
      attachments.add(note, "report.txt", contents(4000))
      entries(attachments, note).should eq(filled)
    end
  end

  it "fills the entry, not links it, for a file over the link threshold" do
    bytes = contents(2 * 1024 * 1024)
    with_stripped(bytes) do |db, note, file|
      attachments = Burl::Attachments.new(db.db)
      attachments.add_file(note, file, link_threshold_mb: 1, filename: "report.txt")
      entries(attachments, note).should eq(filled)
    end
  end

  it "still refuses other contents under that name, and the entry stays missing" do
    with_stripped(contents(4000)) do |db, note, file|
      File.write(file, contents(3999))
      attachments = Burl::Attachments.new(db.db)
      expect_raises(Burl::Attachments::Refused, /already has a file named report\.txt/) do
        attachments.add_file(note, file, link_threshold_mb: 1, filename: "report.txt")
      end
      entries(attachments, note).should eq(missing)
    end
  end

  it "does not fill on a note that is archived" do
    with_stripped(contents(4000)) do |db, note, file|
      Burl::Notes.new(db.db).set_archived(note, true)
      attachments = Burl::Attachments.new(db.db)
      expect_raises(Exception) do
        attachments.add_file(note, file, link_threshold_mb: 1, filename: "report.txt")
      end
      entries(attachments, note).should eq(missing)
    end
  end
end
