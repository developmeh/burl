require "./spec_helper"

# Plan 196 S3: the read-only second handle an export runs on, off
# burl-ui's frame, while the frame's own handle keeps writing.
describe "Burl::Database.open_reader" do
  it "cannot write the notebook it reads" do
    with_scratch_path do |path|
      writer = Burl::Database.create(path)
      reader = Burl::Database.open_reader(path)
      begin
        expect_raises(Exception, /readonly|query_only|attempt to write/i) do
          Burl::Notes.new(reader.db).create(nil, "from the reader")
        end
        # The control: the same create through the writer works.
        Burl::Notes.new(writer.db).create(nil, "from the writer")
        Burl::Notes.new(writer.db).count.should eq(1)
      ensure
        reader.close
        writer.close
      end
    end
  end

  # AC 3: an edit committed by the frame while an export is reading is
  # not in the export. Inside `#snapshot` the reader sees the body as it
  # stood at its first read; after it, the edit. The second half is the
  # control that the edit really landed.
  it "reads one snapshot inside #snapshot, whatever another handle commits meanwhile" do
    with_scratch_path do |path|
      writer = Burl::Database.create(path)
      notes = Burl::Notes.new(writer.db)
      id = notes.create(nil, "Kept").id
      notes.set_body(id, "before the edit")
      reader = Burl::Database.open_reader(path)
      body = -> { reader.db.scalar("SELECT body FROM notes WHERE id = ?", id).as(String) }
      begin
        seen = [] of String
        reader.snapshot do
          seen << body.call
          notes.set_body(id, "after the edit")
          seen << body.call
        end
        seen.should eq(["before the edit", "before the edit"])
        body.call.should eq("after the edit")
      ensure
        reader.close
        writer.close
      end
    end
  end
end
