require "./spec_helper"
require "../src/burl/mcp"

# `burl_attachment_add` fills an entry left without its bytes, as the window
# does, when the file is the one the entry was made from. Its own check of
# the name refused every file under it.

private def contents(size : Int32) : Bytes
  Bytes.new(size) { |i| (i % 7).to_u8 }
end

# A notebook whose note holds 2 MiB as `report.txt`, stripped of them.
# Yields the tools, the note's id and a directory holding a file of that
# name with those bytes.
private def with_stripped_tools(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    note = Burl::Notes.new(db.db).create(nil, "Trip").id
    Burl::Attachments.new(db.db).add(note, "report.txt", contents(2 * 1024 * 1024))
    db.save
    db.close
    Burl::Strip.apply!(path)
    db = Burl::Database.open(path)
    dir = File.tempname("burl-spec-fill", "")
    Dir.mkdir_p(dir)
    begin
      file = File.join(dir, "report.txt")
      File.write(file, contents(2 * 1024 * 1024))
      yield Burl::MCP::Tools.new(Burl::Notes.new(db.db), db), Burl::Attachments.new(db.db), note, file
    ensure
      FileUtils.rm_rf(dir)
      db.close
    end
  end
end

private def add(tools : Burl::MCP::Tools, note : Int64, file : String) : Nil
  tools.call("burl_attachment_add", JSON.parse({note_id: note, path: file, link_threshold_mb: 1}.to_json))
end

private def entries(attachments : Burl::Attachments, note : Int64) : Array({String, Burl::Attachment::Kind, Bool})
  attachments.list(note).map { |a| {a.filename, a.kind, a.absent?} }
end

describe "burl_attachment_add on an entry without its bytes" do
  it "fills it when the contents are the entry's" do
    with_stripped_tools do |tools, attachments, note, file|
      add(tools, note, file)
      entries(attachments, note).should eq([{"report.txt", Burl::Attachment::Kind::Chunked, false}])
    end
  end

  {"of the same size" => contents(2 * 1024 * 1024).map { |b| b &+ 1 }, "of another size" => contents(100)}.each do |what, other|
    it "refuses other contents #{what} as before, and adds nothing" do
      with_stripped_tools do |tools, attachments, note, file|
        File.write(file, other)
        expect_raises(Burl::MCP::Tools::ToolFailure, /already has an attachment named "report.txt"/) do
          add(tools, note, file)
        end
        entries(attachments, note).should eq([{"report.txt", Burl::Attachment::Kind::Chunked, true}])
      end
    end
  end
end
