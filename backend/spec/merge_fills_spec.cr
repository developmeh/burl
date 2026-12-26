require "./spec_helper"
require "../src/burl/serve"
require "../src/burl/cli"

# A file merge takes the bytes that arrive for a record this notebook holds
# empty (`files` with no chunks, as a copy without attachments has them), so
# that deleting the copy afterwards loses nothing. Helpers are prefixed
# `mf_`, since every backend spec shares one binary.

private MF_BYTES = "bytes only the copy still has".to_slice

private def mf_empty(db : Burl::Database) : Nil
  db.db.exec "DELETE FROM file_chunks"
  db.db.exec "UPDATE files SET size_stored = 0"
end

private def mf_note(db : Burl::Database, title : String) : Int64
  db.db.query_one("SELECT id FROM notes WHERE title = ?", title, as: Int64)
end

# The bytes of note `title`'s first attachment, or nil while they are absent.
private def mf_read(db : Burl::Database, title : String = "Files") : Bytes?
  attachments = Burl::Attachments.new(db.db)
  attachment = attachments.list(mf_note(db, title)).first
  attachment.presence.absent? ? nil : attachments.open_bytes(attachment)
end

# A notebook whose note `Files` holds `a.txt` in the large format, and a
# note `Kept`; and a full copy of it. The notebook's record is then emptied.
private def mf_pair(&)
  saved = Burl::Attribution.process
  Burl::Attribution.process = Burl::Attribution::Writer.new("paul", "cli", "laptop")
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    files = notes.create(nil, "Files", body: "f")
    notes.create(nil, "Kept", body: "k")
    Burl::Attachments.new(home.db).add_chunked(files.id, "a.txt", MF_BYTES)
    home.save
    with_scratch_path do |copy|
      home.publish_snapshot_to(copy)
      mf_empty(home)
      yield home, copy
    end
  end
ensure
  Burl::Attribution.process = saved
end

private def mf_edit(copy : String, &) : Nil
  db = Burl::Database.open(copy)
  begin
    yield db
    db.save
  ensure
    db.close
  end
end

describe "a file merge and a record held empty" do
  it "takes the bytes of a copy that changes nothing else, and keeps them when the copy is gone" do
    mf_pair do |home, copy|
      report = home.import_report(copy)
      report.nothing_to_do.should be_false
      report.attachment_count.should eq(1)
      report.attachment_bytes.should eq(MF_BYTES.size)
      mf_read(home).should be_nil

      result = home.import_from!(copy)

      result.nothing_to_do.should be_false
      result.attachment_count.should eq(1)
      File.delete(copy)
      mf_read(home).should eq(MF_BYTES)
      home.db.scalar("SELECT size_raw FROM files").should eq(MF_BYTES.size)
    end
  end

  it "takes them with the copy's other changes" do
    mf_pair do |home, copy|
      mf_edit(copy) { |db| Burl::Notes.new(db.db).append_body(mf_note(db, "Kept"), "from the copy") }

      home.import_report(copy).attachment_count.should eq(1)
      home.import_from!(copy).attachment_count.should eq(1)

      mf_read(home).should eq(MF_BYTES)
    end
  end

  # The record is linked by `Files` and the copy attaches the same bytes to
  # `Kept`, in each format.
  it "fills the record when the copy adds a large file of the same bytes" do
    mf_pair do |home, copy|
      mf_edit(copy) { |db| Burl::Attachments.new(db.db).add_chunked(mf_note(db, "Kept"), "b.txt", MF_BYTES) }

      home.import_from!(copy)

      mf_read(home, "Kept").should eq(MF_BYTES)
      mf_read(home).should eq(MF_BYTES)
    end
  end

  # The copy was made before the large file was attached here, so the only
  # bytes it holds for the record are the embedded ones it added.
  it "fills the record when the copy holds the bytes only embedded" do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      files = notes.create(nil, "Files", body: "f")
      kept = notes.create(nil, "Kept", body: "k")
      home.save
      with_scratch_path do |copy|
        home.publish_snapshot_to(copy)
        Burl::Attachments.new(home.db).add_chunked(files.id, "a.txt", MF_BYTES)
        home.save
        mf_empty(home)
        mf_edit(copy) { |db| Burl::Attachments.new(db.db).add(kept.id, "b.txt", MF_BYTES) }

        home.import_from!(copy)

        mf_read(home, "Kept").should eq(MF_BYTES)
        mf_read(home).should eq(MF_BYTES)
      end
    end
  end

  it "leaves a record empty when the copy has no bytes for it" do
    mf_pair do |home, _|
      with_scratch_path do |light|
        home.publish_snapshot_to(light)

        home.import_report(light).nothing_to_do.should be_true
        home.import_from!(light).nothing_to_do.should be_true

        mf_read(home).should be_nil
        Burl::Attachments.new(home.db).absent_handles.map(&.name_hint).should eq(["a.txt"])
      end
    end
  end

  it "takes nothing from a copy whose bytes do not match their hash" do
    mf_pair do |home, copy|
      mf_edit(copy) do |db|
        db.db.exec "UPDATE file_chunks SET data = ?", "bytes that were never there!!".to_slice
        db.db.exec "UPDATE files SET codec = 'stored'"
      end

      expect_raises(Burl::Import::Refused) { home.import_from!(copy) }

      mf_read(home).should be_nil
    end
  end

  # Asked of the fill itself, on a row changed under its hash.
  it "takes no embedded bytes that do not match the record's hash" do
    mf_pair do |home, copy|
      theirs = Burl::Database.open(copy)
      begin
        mf_empty(theirs)
        digest = Burl::Attachments.content_digest(MF_BYTES)
        Burl::Attachments.new(theirs.db).add(mf_note(theirs, "Kept"), "stray", "other bytes".to_slice)
        theirs.db.exec "UPDATE sqlar SET content_hash = ?", digest
        file_id = home.db.query_one("SELECT id FROM files", as: Int64)

        home.db.using_connection do |conn|
          Burl::Attachments.fill_from!(theirs.db, conn, file_id, digest).should be_nil
        end

        home.db.scalar("SELECT COUNT(*) FROM file_chunks").should eq(0)
      ensure
        theirs.close
      end
    end
  end

  it "takes them by the command line" do
    mf_pair do |home, copy|
      stdout, stderr = IO::Memory.new, IO::Memory.new

      Burl::CLI.run(["merge", home.path, copy], stdout, stderr).should eq(Burl::CLI::OK)

      mf_read(home).should eq(MF_BYTES)
    end
  end

  it "takes them by the router's receive route" do
    mf_pair do |home, copy|
      bytes = File.open(copy, "rb", &.gets_to_end).to_slice
      gate = Burl::Serve::Gate.new
      host = Burl::Serve::Host.new(home, gate, log: nil, receive_enabled: true)
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      begin
        response = OnChannel.post("#{host.base_url}#{Burl::Serve::Host::RECEIVE_ROUTE}",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code}, body: bytes)
        response.status_code.should eq(200)
      ensure
        host.close
      end

      mf_read(home).should eq(MF_BYTES)
    end
  end
end
